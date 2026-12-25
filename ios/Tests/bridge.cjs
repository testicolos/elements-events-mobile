// npm install --no-save playwright && npx playwright install webkit
// No network requests leave the browser. Synthetic markup reproduces the
// production header, quantity preview and authenticated checkout controls.
const {webkit} = require('playwright');
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
(async () => {
  const browser = await webkit.launch();
  try {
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
    }
  } finally { await browser.close(); }
})().catch(e=>{console.error(e);process.exitCode=1});
