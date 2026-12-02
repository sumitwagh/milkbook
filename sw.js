// MilkBook offline support: the app shell and libraries are cached so the site opens without a connection.
// Account data never passes through this cache — it lives in the page's own offline store and syncs with Supabase.
const CACHE = 'milkbook-shell-v2';
const CORE = ['/', '/manifest.json', '/icon-192.png', '/icon-512.png', '/icon-180.png'];
const LIBS = ['cdn.jsdelivr.net', 'cdnjs.cloudflare.com', 'fonts.googleapis.com', 'fonts.gstatic.com'];

self.addEventListener('install', e => {
  e.waitUntil(caches.open(CACHE).then(c => c.addAll(CORE)).then(() => self.skipWaiting()));
});
self.addEventListener('activate', e => {
  e.waitUntil(caches.keys()
    .then(keys => Promise.all(keys.filter(k => k !== CACHE).map(k => caches.delete(k))))
    .then(() => self.clients.claim()));
});
self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.hostname.endsWith('supabase.co')) return; // sync and sign-in always go to the network
  if (req.mode === 'navigate') {
    // Newest page when online, cached page when offline.
    const key = url.pathname === '/' || url.pathname === '/index.html' ? '/' : url.pathname;
    e.respondWith(fetch(req).then(res => {
      if (res.ok && key !== '/admin') { const copy = res.clone(); caches.open(CACHE).then(c => c.put(key, copy)); }
      return res;
    }).catch(() => caches.match(key).then(hit => hit || caches.match('/'))));
    return;
  }
  if (url.origin === location.origin || LIBS.some(h => url.hostname.endsWith(h))) {
    e.respondWith(caches.match(req).then(hit => {
      const net = fetch(req).then(res => {
        if (res.ok || res.type === 'opaque') caches.open(CACHE).then(c => c.put(req, res.clone()));
        return res;
      }).catch(() => hit);
      return hit || net;
    }));
  }
});
