// Tells the test server what happens on the page.
const log = (t) => navigator.sendBeacon('/log', location.pathname.split('/').pop() + ' ' + t);
addEventListener('pageshow', () => log('loaded'));
document.addEventListener('focusin', (e) => log('focus ' + (e.target.id || e.target.tagName)));
document.addEventListener('input', (e) => log('input ' + e.target.id + '=' + e.target.value));
log('ratio ' + devicePixelRatio);
