const CACHE_NAME = 'mala-shop-shell-v3';
const SHELL_FILES = ['/manifest.webmanifest', '/soupsoup-180.png', '/soupsoup-192.png', '/soupsoup-512.png'];
const API_PREFIXES = ['/rest/v1/', '/functions/v1/', '/auth/v1/', '/storage/v1/'];

// Cache the Vite entry files with the HTML, including on the first visit
// when the document's requests may still bypass the service worker.
async function cacheShell(response) {
  const html = await response.clone().text();
  const assets = [...html.matchAll(/(?:src|href)=["'](\/assets\/[a-zA-Z0-9._-]+\.(?:js|css))["']/g)]
    .map(match => match[1]);
  if (!assets.some(asset => asset.endsWith('.js'))) throw new Error('Missing app entry');
  const cache = await caches.open(CACHE_NAME);
  await cache.addAll([...new Set(assets)]);
  await cache.put('/', response);
}

self.addEventListener('install', event => {
  event.waitUntil((async () => {
    const cache = await caches.open(CACHE_NAME);
    await cache.addAll(SHELL_FILES);
    const response = await fetch('/', { cache: 'reload' });
    if (!response.ok) throw new Error('Could not load app shell');
    await cacheShell(response);
    await self.skipWaiting();
  })());
});

self.addEventListener('activate', event => {
  event.waitUntil(caches.keys().then(keys => Promise.all(
    keys.filter(key => key.startsWith('mala-shop-shell-') && key !== CACHE_NAME)
      .map(key => caches.delete(key))
  )));
  self.clients.claim();
});

self.addEventListener('fetch', event => {
  const request = event.request;
  const url = new URL(request.url);
  if (request.method !== 'GET' || url.origin !== self.location.origin ||
      API_PREFIXES.some(prefix => url.pathname.startsWith(prefix))) return;

  if (request.mode === 'navigate') {
    event.respondWith(fetch(request).then(response => {
      if (response.ok) event.waitUntil(cacheShell(response.clone()).catch(() => {}));
      return response;
    }).catch(async () => (await caches.match('/')) || Response.error()));
    return;
  }

  if (!['script', 'style', 'image', 'font'].includes(request.destination)) return;
  event.respondWith(caches.match(request).then(cached => cached || fetch(request).then(response => {
    if (response.ok) event.waitUntil(caches.open(CACHE_NAME).then(cache => cache.put(request, response.clone())));
    return response;
  })));
});
