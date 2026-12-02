// Service worker: makes the app installable and lets the app shell open offline.
// Data, Supabase API calls, functions and storage are NEVER cached here (always network).
const VERSION = 'v5';
const SHELL = `shell-${VERSION}`, LIBS = `libs-${VERSION}`;
const SHELL_FILES = ['./', 'index.html', 'manifest.webmanifest', 'icon-192.png', 'icon-512.png'];
const LIB_HOSTS = ['cdn.jsdelivr.net', 'fonts.googleapis.com', 'fonts.gstatic.com'];

self.addEventListener('install', e => {
  e.waitUntil(caches.open(SHELL).then(c => c.addAll(SHELL_FILES)).then(() => self.skipWaiting()));
});
self.addEventListener('activate', e => {
  e.waitUntil(caches.keys().then(keys => Promise.all(keys.filter(k => ![SHELL, LIBS].includes(k)).map(k => caches.delete(k)))).then(() => self.clients.claim()));
});
self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.origin === location.origin) {
    // page: network first (so updates show up), cached copy when offline
    if (req.mode === 'navigate') {
      // open instantly from cache, refresh in the background, and tell the page when a new version arrived
      e.respondWith((async () => {
        const c = await caches.open(SHELL), hit = await c.match('index.html');
        const net = fetch(req).then(async r => {
          if (r.ok) { const a = hit ? await hit.clone().text() : null, b = await r.clone().text(); await c.put('index.html', r.clone()); if (a && a !== b) (await self.clients.matchAll()).forEach(cl => cl.postMessage('updated')); }
          return r;
        }).catch(() => hit || caches.match('./'));
        e.waitUntil(net);
        return hit || net;
      })());
      return;
    }
    e.respondWith(caches.match(req).then(hit => hit || fetch(req)));
    return;
  }
  if (LIB_HOSTS.includes(url.hostname)) {
    // libraries and fonts: stale-while-revalidate
    e.respondWith(caches.open(LIBS).then(async c => {
      const hit = await c.match(req);
      const net = fetch(req).then(r => { if (r.ok) c.put(req, r.clone()); return r; }).catch(() => hit);
      return hit || net;
    }));
  }
  // everything else (Supabase, Openverse, Wikimedia...) goes straight to the network
});
