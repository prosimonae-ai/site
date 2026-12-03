/* Content hors ligne : garde une copie de l'app sur l'appareil.
   - L'app elle-même (/content/…) : on essaie le réseau d'abord (pour avoir la dernière version), sinon la copie.
   - Polices et bibliothèque Supabase : la copie d'abord, mise à jour en arrière-plan.
   - Les données (Supabase), la météo, les cartes, les aperçus de liens : jamais mis en cache, toujours en direct. */
const CACHE = 'content-v14'
const SHELL = ['/content/', '/content/manifest.webmanifest', '/content/icons/icon-192.png', '/content/icons/apple-touch-icon.png']
const STATIC_HOSTS = ['fonts.googleapis.com', 'fonts.gstatic.com', 'cdn.jsdelivr.net']

self.addEventListener('install', e => { e.waitUntil(caches.open(CACHE).then(c => c.addAll(SHELL)).then(() => self.skipWaiting())) })
self.addEventListener('activate', e => { e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k !== CACHE).map(k => caches.delete(k)))).then(() => self.clients.claim())) })

self.addEventListener('fetch', e => {
  const req = e.request; if (req.method !== 'GET') return
  const url = new URL(req.url)
  if (url.origin === location.origin && url.pathname.startsWith('/content/')) {
    e.respondWith(fetch(req).then(res => { if (res.ok) { const copy = res.clone(); caches.open(CACHE).then(c => c.put(req, copy)) } return res })
      .catch(() => caches.match(req).then(r => r || caches.match('/content/'))))
    return
  }
  if (STATIC_HOSTS.includes(url.hostname)) {
    e.respondWith(caches.match(req).then(hit => { const net = fetch(req).then(res => { if (res.ok || res.type === 'opaque') { const copy = res.clone(); caches.open(CACHE).then(c => c.put(req, copy)) } return res }).catch(() => hit); return hit || net }))
  }
})
