const CACHE_NAME = 'sarv-barcode-pwa-v1';

const APP_SHELL = [
  './',
  './index.html',
  './barcode.html',
  './Truck-load.html',
  './config.js',
  './no-login.js',
  './date-dmy.js',
  './caps-input.js?v=20261202a',
  './hover-tip.js',
  './ios-ui.css?v=20261118a',
  './ios-ui.js?v=20261118a',
  './ios-dropdown.css?v=20261120a',
  './ios-dropdown.js?v=20261203a',
  './ios-dialog.css?v=20261120a',
  './ios-dialog.js?v=20261120a',
  './sarv-qr.js?v=20261123a',
  './amz-boxes.js?v=20261208a',
  './barcode-labels.js?v=20261222b',
  './barcode-designer.css?v=20261208a',
  './barcode-designer.js?v=20261222b',
  './sync-button.js?v=20261208a',
  './tw-guard.js?v=20261230a',
  './tw/barcode.css?v=1772f177',
  './pwa-native.js?v=20261230a',
  './manifest.json?v=sarv1',
  './icons/icon-192.png?v=sarv1',
  './icons/icon-512.png?v=sarv1',
  './icons/icon-maskable-192.png?v=sarv1',
  './icons/icon-maskable-512.png?v=sarv1',
  './icons/apple-touch-icon.png?v=sarv1'
];

self.addEventListener('install', event => {
  event.waitUntil(
    caches.open(CACHE_NAME).then(async cache => {
      await Promise.allSettled(
        APP_SHELL.map(url =>
          fetch(url, { cache: 'reload' }).then(res => {
            if (res && res.ok) return cache.put(url, res);
          })
        )
      );
    }).then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', event => {
  event.waitUntil(
    caches.keys()
      .then(keys => Promise.all(keys.filter(k => k !== CACHE_NAME).map(k => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('message', event => {
  if (event.data && event.data.type === 'SKIP_WAITING') {
    self.skipWaiting();
  }
});

self.addEventListener('fetch', event => {
  const req = event.request;
  if (req.method !== 'GET') return;

  let url;
  try { url = new URL(req.url); } catch (e) { return; }

  // Never cache live Supabase API or local WhatsApp bridge
  if (
    url.hostname.endsWith('supabase.co') ||
    url.pathname.includes('/rest/v1/') ||
    (url.hostname === '127.0.0.1' && url.port === '3080')
  ) {
    return;
  }

  // Cache-first for CDN assets (fonts, JsBarcode, html2canvas, jsPDF, ExcelJS)
  if (url.origin !== self.location.origin) {
    if (url.hostname === 'cdnjs.cloudflare.com' || url.hostname === 'cdn.jsdelivr.net') {
      event.respondWith(
        caches.match(req).then(cached => {
          if (cached) return cached;
          return fetch(req).then(res => {
            if (res && res.ok) {
              const copy = res.clone();
              caches.open(CACHE_NAME).then(cache => cache.put(req, copy));
            }
            return res;
          }).catch(() => cached || new Response('', { status: 503 }));
        })
      );
    }
    return;
  }

  // Navigation requests: network-first, fallback to cached barcode.html
  if (req.mode === 'navigate') {
    event.respondWith(
      fetch(req)
        .then(res => {
          if (res && res.ok) {
            const copy = res.clone();
            caches.open(CACHE_NAME).then(cache => cache.put(req, copy));
          }
          return res;
        })
        .catch(() => caches.match(req).then(r => r || caches.match('./barcode.html')).then(r => r || caches.match('./')))
    );
    return;
  }

  // Same-origin static assets: network-first with cache fallback
  event.respondWith(
    fetch(req)
      .then(res => {
        if (res && res.ok) {
          const copy = res.clone();
          caches.open(CACHE_NAME).then(cache => cache.put(req, copy));
        }
        return res;
      })
      .catch(() => caches.match(req, { ignoreSearch: true }).then(r => r || new Response('', { status: 503 })))
  );
});
