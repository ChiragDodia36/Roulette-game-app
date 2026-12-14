// Offline launch: network-first for same-origin GET requests, with a copy kept
// for when the network is gone. Cross-origin requests (the API) are never touched.
const CACHE = 'tableside-v3';

// What a launch needs, cached on install so the very first visit works offline.
// CanvasKit comes in two variants (Chromium and the rest); either may be loaded.
const SHELL = [
  './',
  'index.html',
  'flutter_bootstrap.js',
  'flutter.js',
  'main.dart.js',
  'canvaskit/chromium/canvaskit.js',
  'canvaskit/chromium/canvaskit.wasm',
  'canvaskit/canvaskit.js',
  'canvaskit/canvaskit.wasm',
  'assets/FontManifest.json',
  'assets/AssetManifest.bin.json',
  'assets/fonts/MaterialIcons-Regular.otf',
  'assets/assets/fonts/Roboto-Thin.ttf',
  'assets/assets/fonts/Roboto-Light.ttf',
  'assets/assets/fonts/Roboto-Regular.ttf',
  'assets/assets/fonts/Roboto-Medium.ttf',
  'assets/assets/fonts/Roboto-Bold.ttf',
  'manifest.json',
  'favicon.png',
  'icons/Icon-192.png',
];

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches
      .open(CACHE)
      // Best effort: one missing file must not fail the install.
      .then((c) => Promise.all(SHELL.map((u) => c.add(u).catch(() => {}))))
      .then(() => self.skipWaiting()),
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim()),
  );
});

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.origin !== self.location.origin) return;

  event.respondWith(
    fetch(req)
      .then((res) => {
        if (res.ok && res.type === 'basic') {
          const copy = res.clone();
          event.waitUntil(caches.open(CACHE).then((c) => c.put(req, copy)));
        }
        return res;
      })
      .catch(async () => {
        const cache = await caches.open(CACHE);
        const hit = await cache.match(req);
        if (hit) return hit;
        if (req.mode === 'navigate') {
          const shell = (await cache.match('index.html')) || (await cache.match('/'));
          if (shell) return shell;
        }
        return Response.error();
      }),
  );
});
