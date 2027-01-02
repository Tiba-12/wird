/* مصطلحات الطب البيطري — تشغيل بدون إنترنت */
const CACHE = 'vterms-v2';
const CORE = ['./','./index.html','./data/terms.json','./manifest.webmanifest',
  './icon-192.png','./icon-512.png','./icon-maskable-512.png','../fonts.css',
  '../fonts/IBMPlexSansArabic-400-arabic.woff2','../fonts/IBMPlexSansArabic-400-latin.woff2',
  '../fonts/IBMPlexSansArabic-600-arabic.woff2','../fonts/IBMPlexSansArabic-600-latin.woff2',
  '../fonts/IBMPlexSansArabic-700-arabic.woff2','../fonts/IBMPlexSansArabic-700-latin.woff2'];

self.addEventListener('install', e => {
  e.waitUntil(caches.open(CACHE)
    .then(c => Promise.all(CORE.map(u => c.add(new Request(u,{cache:'reload'})).catch(()=>{}))))
    .then(() => self.skipWaiting()));
});

self.addEventListener('activate', e => {
  e.waitUntil(caches.keys()
    .then(ks => Promise.all(ks.filter(k => k !== CACHE && k.startsWith('vterms')).map(k => caches.delete(k))))
    .then(() => self.clients.claim()));
});

self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  const same = url.origin === location.origin;

  // الصوت: كاش أولًا ثم الشبكة، ويتحفظ بعد أول تشغيل
  if (req.destination === 'audio' || /\.mp3$/.test(url.pathname)) {
    e.respondWith(caches.match(req).then(hit => hit || fetch(req).then(res => {
      const copy = res.clone();
      caches.open(CACHE).then(c => c.put(req, copy)).catch(()=>{});
      return res;
    }).catch(() => new Response('', {status:504}))));
    return;
  }

  // الصفحة: من الشبكة أولًا (عشان التحديثات توصل) ومن الكاش لو مفيش نت
  if (req.mode === 'navigate' || url.pathname.endsWith('/index.html') || url.pathname.endsWith('/medical/')) {
    e.respondWith(fetch(req).then(res => {
      const copy = res.clone();
      caches.open(CACHE).then(c => c.put(req, copy)).catch(()=>{});
      return res;
    }).catch(() => caches.match('./index.html').then(hit => hit || caches.match('./'))));
    return;
  }

  // البيانات: من الكاش فورًا مع تحديث في الخلفية
  if (url.pathname.endsWith('/data/terms.json')) {
    e.respondWith(caches.match(req).then(hit => {
      const net = fetch(req).then(res => {
        const copy = res.clone();
        caches.open(CACHE).then(c => c.put(req, copy)).catch(()=>{});
        return res;
      }).catch(() => hit);
      return hit || net;
    }));
    return;
  }

  e.respondWith(caches.match(req).then(hit => hit || fetch(req).then(res => {
    if (same && res.ok) {
      const copy = res.clone();
      caches.open(CACHE).then(c => c.put(req, copy)).catch(()=>{});
    }
    return res;
  }).catch(() => (req.mode === 'navigate' ? caches.match('./index.html') : new Response('', {status:504})))));
});
