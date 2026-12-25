// Injected in WKContentWorld.defaultClient in the top frame only. The page
// supplies a count and readiness signals, never credentials, payment URLs or authorization decisions.
(() => {
  'use strict';
  if (location.origin !== 'https://elements.com.qa' || !location.pathname.startsWith('/events/')) return;
  const main = document.querySelector('main.ee-main');
  if (!main) return;
  // The first-party web shell fades the entire body from zero opacity.
  // An application switch can freeze that animation on the transparent
  // frame even when the live DOM and all user inputs are still intact.
  const reveal = () => {
    if (document.visibilityState === 'hidden') return;
    document.documentElement.classList.remove('ee-page-loading','ee-page-ready');
    document.body.getBoundingClientRect();
  };
  document.addEventListener('visibilitychange', reveal);
  window.addEventListener('pageshow', reveal);
  reveal();
  // Images and videos can finish long after the server-rendered HTML.
  // Notify native code only that the document can be inspected. Never
  // pass payment status, identifiers or event text through the bridge.
  const ready = window.webkit?.messageHandlers?.elementsReady;
  if (/^\/events\/payment-return\/?$/.test(location.pathname)) {
    if (main.querySelector('[data-payment-result]')) ready?.postMessage('result');
  } else if (main.querySelector('article.ee-event-detail .ee-event-detail__meta time[datetime]')) {
    ready?.postMessage('event');
  }
  const header = document.querySelector('header.ee-site-header');
  const cart = header?.querySelector('[data-ee-cart-count]');
  const badge = cart?.querySelector('.ee-site-cart__count');
  let last = -1;
  const report = () => {
    const value = cart?.dataset.eeCartCount;
    if (!/^[0-9]{1,7}$/.test(value ?? '')) return;
    let count = Number(value);
    // Match the picker preview including a quantity changed to zero. The
    // committed count is fetched again on navigation, close or app resume.
    if (badge && main.querySelector('[data-ee-ticket-submit]')) {
      const text = badge.textContent.trim();
      if (badge.hidden) count = 0;
      else if (/^\d{1,7}$/.test(text)) count = Number(text);
      else if (text === '99+') count = Math.max(100, count);
    }
    if (count > 1000000 || last === count) return;
    last = count;
    window.webkit?.messageHandlers?.elementsCart?.postMessage(count);
  };
  if (cart) {
    report();
    new MutationObserver(report).observe(cart, {subtree: true, childList: true,
      characterData: true, attributes: true, attributeFilter: ['hidden','data-ee-cart-count']});
    window.addEventListener('pageshow', report);
  }
  const trim = () => {
    // The website's picker needs the header node to update the live count.
    if (header) {
      header.hidden = true;
      header.inert = true;
      header.style.setProperty('display','none','important');
    }
    document.querySelectorAll('footer#colophon, nav.ee-nav, .ee-google-sign-in, form[action*="/sign-in/google"], form[action*="/sign-in/apple"], .ee-site-menu-toggle, .hc-nav-trigger, .hc-offcanvas-nav').forEach(n => n.remove());
    document.documentElement.style.setProperty('--ee-site-header-height','0px');
  };
  trim();
  window.addEventListener('load', trim, {once:true});
  const submit = main.querySelector('[data-ee-ticket-submit]');
  if (submit) {
    const place = () => {
      if (submit.disabled) submit.style.setProperty('position','static','important');
      else submit.style.removeProperty('position');
    };
    place();
    new MutationObserver(place).observe(submit,{attributes:true,attributeFilter:['disabled']});
  }
  // A POST can submit once while waiting for a response. Never intercept
  // prevented submits (terms, split or the website's async handoff).
  const submitted = new WeakSet();
  document.addEventListener('submit', event => {
    const form = event.target;
    if (!form.matches('form[data-ee-payment-submit],form[data-ee-checkout-cancel]')) return;
    if (submitted.has(form)) { event.preventDefault(); return; }
    if (!event.defaultPrevented) submitted.add(form);
  });
})();
