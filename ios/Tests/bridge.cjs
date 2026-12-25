// npm install --no-save playwright && npx playwright install webkit
// Requests use browser stubs or isolated loopback fixtures. Synthetic markup reproduces the
// production header, quantity preview and authenticated checkout controls.
const {webkit} = require('playwright');
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const http = require('node:http');

// WebKit cannot fulfill a 303 with Playwright's route.fulfill. Use two
// loopback origins so WebKit handles the real cross-origin redirect itself.
async function initialCheckout(browser, lang, bridge) {
  const requests = [];
  const servers = [];
  const page = await browser.newPage({isMobile:true, hasTouch:true, serviceWorkers:'block',
    viewport:{width:390,height:844}});
  async function fixture(handler) {
    const server = http.createServer(handler);
    await new Promise((resolve, reject) => {
      server.once('error', reject);
      server.listen(0, '127.0.0.1', resolve);
    });
    servers.push(server);
    return 'http://127.0.0.1:' + server.address().port;
  }
  try {
    const hostedPath = '/pay/00000000-0000-4000-8000-000000000001';
    const hosted = await fixture(async (req, res) => {
      let body = '';
      for await (const chunk of req) body += chunk;
      requests.push(['hosted', req.method, req.url, body, req.headers.cookie]);
      res.writeHead(200, {'Content-Type':'text/html'}).end('<main>Hosted fixture</main>');
    }) + hostedPath;
    const cartPath = '/events/cart/';
    const arabic = lang === 'ar';
    const html = `<!doctype html><html lang="${lang}" dir="${arabic?'rtl':'ltr'}">
      <meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><main class="ee-main">
      <form method="post" action="${cartPath}" data-ee-payment-submit data-ee-payment-hosted>
        <input type="hidden" name="intent" value="checkout">
        <input type="hidden" name="csrf" value="fixture">
        <input type="hidden" name="request_key" value="one">
        <input type="hidden" name="event_terms_versions[7]" value="2">
        <input type="checkbox" name="event_terms_accepted" value="1" hidden>
        <button name="confirm_order" value="1" data-ee-terms-pay>${arabic?'ادفع':'Pay'}</button>
        <dialog><button type="button" id="cancel">${arabic?'إلغاء':'Cancel'}</button>
          <button type="button" id="accept">${arabic?'أوافق':'Accept'}</button></dialog>
      </form></main></html>`;
    const origin = await fixture(async (req, res) => {
      if (req.url !== cartPath) return res.writeHead(404).end();
      if (req.method === 'GET') return res.writeHead(200, {'Content-Type':'text/html'}).end(html);
      let body = '';
      for await (const chunk of req) body += chunk;
      requests.push(['cart', req.method, req.url, Object.fromEntries(new URLSearchParams(body))]);
      res.writeHead(303, {Location:hosted}).end();
    });
    const cart = origin + cartPath;
    await page.route('**/*', route => [cart, hosted].includes(route.request().url())
      ? route.continue() : route.abort());
    await page.goto(cart);
    // Simulate the terms gate, including a second submit before WebKit
    // navigates. The window listener sees the bridge's final decision.
    await page.evaluate(() => {
      const form = document.querySelector('form');
      const dialog = document.querySelector('dialog');
      const accepted = form.elements.event_terms_accepted;
      form.addEventListener('submit', e => {
        if (!accepted.checked) {
          e.preventDefault();
          dialog.showModal();
        }
      }, true);
      document.querySelector('#cancel').onclick = () => dialog.close();
      document.querySelector('#accept').onclick = () => {
        dialog.close();
        accepted.checked = true;
        form.requestSubmit(form.elements.confirm_order);
        form.requestSubmit(form.elements.confirm_order);
      };
      window.prevented = [];
      window.addEventListener('submit', e => window.prevented.push(e.defaultPrevented));
    });
    await page.evaluate(bridge.replace("'https://elements.com.qa'", JSON.stringify(origin)));
    await page.locator('[data-ee-terms-pay]').click({timeout:3000});
    await page.locator('#cancel').click({timeout:3000});
    assert.deepEqual(requests, []);
    await page.locator('[data-ee-terms-pay]').click({timeout:3000});
    assert.equal(await page.locator('dialog').isVisible(), true);
    assert.deepEqual(requests, []);
    const redirect = page.waitForResponse(r => r.url() === cart && r.status() === 303, {timeout:5000});
    const decisions = await page.evaluate(() => {
      document.querySelector('#accept').click();
      return window.prevented;
    });
    assert.deepEqual(decisions, [true,true,false,true]);
    assert.equal((await redirect).headers().location, hosted);
    await page.waitForURL(hosted, {timeout:5000});
    assert.deepEqual(requests, [
      ['cart','POST',cartPath,{intent:'checkout', csrf:'fixture', request_key:'one',
        'event_terms_versions[7]':'2', event_terms_accepted:'1', confirm_order:'1'}],
      ['hosted','GET',hostedPath,'',undefined]
    ]);
    console.log('PASS',lang,'terms cancelled then accepted, one confirmed cart POST, duplicate blocked, 303 to one hosted GET');
  } finally {
    await page.close();
    for (const server of servers) server.close();
  }
}
(async () => {
  const browser = await webkit.launch();
  try {
    // A slow asset must not delay the native event control or a verified
    // final result. Never pass document data to native in the ready notice.
    const slow = await browser.newPage();
    const script = fs.readFileSync(path.resolve(__dirname,'../ElementsCustomer/CustomerBridge.js'),'utf8');
    await slow.addInitScript(bridge => {
      window.signals=[];
      window.webkit={messageHandlers:{elementsReady:{postMessage: value=>window.signals.push(value)}}};
      document.addEventListener('DOMContentLoaded', () => (0,eval)(bridge), {once:true});
    }, script);
    for (const [url,body,signals] of [
      ['https://elements.com.qa/events/concert/', '<article class="ee-event-detail"><dl class="ee-event-detail__meta"><time datetime="2026-12-26"></time></dl></article>', ['event']],
      ['https://elements.com.qa/events/payment-return/?id=example', '<section data-payment-result="paid"></section>', ['result']],
      ['https://elements.com.qa/events/sign-in/', '<section data-payment-result="paid"></section>', []],
      ['https://elsewhere.invalid/events/payment-return/', '<section data-payment-result="paid"></section>', []]
    ]) {
      let release;
      const gate = new Promise(resolve=>{release=resolve});
      await slow.route('**/*', async route=>{
        if (route.request().resourceType()==='image') {
          await gate;
          return route.abort();
        }
        return route.fulfill({body:'<main class="ee-main">'+body+'<img src="/slow.png"></main>',contentType:'text/html'});
      });
      try {
        await slow.goto(url,{waitUntil:'domcontentloaded'});
        assert.deepEqual(await slow.evaluate(()=>[document.readyState,window.signals]), ['interactive',signals]);
      } finally { release(); }
      await slow.waitForLoadState('load');
      await slow.unroute('**/*');
    }
    await slow.close();
    console.log('PASS readiness before slow media, no payment data and no signal from other origins');
    const account = await browser.newPage();
    await account.route('**/*', route => route.fulfill({ body: '<html lang="ar" dir="rtl"><main class="ee-main"><input value="draft"></main></html>', contentType: 'text/html' }));
    await account.goto('https://elements.com.qa/events/sign-in/');
    const localize = fs.readFileSync(path.resolve(__dirname,'../ElementsCustomer/CustomerLanguage.js'),'utf8');
    for (const lang of ['en','ar','en']) {
      await account.evaluate('(function(arabic){\n'+localize+'\n})('+(lang==='ar')+')');
      assert.deepEqual(await account.evaluate(()=>[document.documentElement.lang,document.documentElement.dir,document.querySelector('input').value]),[lang,lang==='ar'?'rtl':'ltr','draft']);
    }
    await account.close();
    console.log('PASS English / Arabic / English, document direction restored and draft retained');
    for (const lang of ['en', 'ar']) {
      const page = await browser.newPage({viewport: {width:390, height:844}, isMobile:true, hasTouch:true});
      const html = '<html class="ee-page-loading" lang="' + lang + '"><header class="ee-site-header"><a data-ee-cart-count="0"><span class="ee-site-cart__count" hidden></span></a></header>' +
        '<main class="ee-main"><form action="/events/sign-in/google/" method="post"></form><form data-ee-payment-submit><button>Pay</button></form><button data-ee-ticket-submit disabled>Continue</button></main></html>';
      await page.route('**/*', route => route.fulfill({ body:html, contentType:'text/html' }));
      const bridge = fs.readFileSync(path.resolve(__dirname, '../ElementsCustomer/CustomerBridge.js'), 'utf8');
      for (const domain of ['elsewhere.invalid','elements.com.qa']) {
        await page.goto('https://' + domain + '/events/sample/tickets');
        await page.evaluate(() => {
          window.events = [];
          window.webkit = {messageHandlers:{elementsCart:{postMessage(n){window.events.push(n)}}}};
        });
        await page.evaluate(bridge);
        if (domain !== 'elements.com.qa') {
          assert.deepEqual(await page.evaluate(()=>window.events), []);
          continue;
        }
        assert.equal(await page.locator('header').isVisible(), false);
        assert.equal(await page.locator('.ee-page-loading').count(),0);
        await page.evaluate(()=>{document.documentElement.classList.add('ee-page-ready');window.dispatchEvent(new Event('pageshow'));});
        assert.equal(await page.locator('.ee-page-ready').count(),0);
        assert.equal(await page.locator('form[action*="/sign-in/google"]').count(),0);
        for (const n of [1, 3, 2, 0, 105]) {
          await page.evaluate(n => {
            const a=document.querySelector('[data-ee-cart-count]');
            a.dataset.eeCartCount=n;
            a.firstElementChild.textContent=n>99?'99+':String(n);
            a.firstElementChild.hidden=n===0;
          },n);
        }
        assert.deepEqual(await page.evaluate(()=>window.events), [0,1,3,2,0,105]);
        assert.deepEqual(await page.evaluate(() => {
          const form=document.querySelector('form[data-ee-payment-submit]');
          const attempt=()=>form.dispatchEvent(new Event('submit',{bubbles:true,cancelable:true}));
          return [attempt(), attempt()];
        }), [true, false]);
      }
      console.log('PASS',lang,'trusted origin, hidden live header, embedded OAuth removed, add, change, remove, empty, >99, repeated submit blocked');
      await page.close();
      await initialCheckout(browser, lang, bridge);
    }
  } finally { await browser.close(); }
})().catch(e=>{console.error(e);process.exitCode=1});
