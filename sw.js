/* وِرْد — service worker: تشغيل أوف لاين */
const CACHE = 'wird-v6';
const SHELL = ['./', './index.html', './design.html', './data.js', './supabase.js', './manifest.json',
               './icon-192.png', './icon-512.png', './fonts.css',
               './fonts/Amiri-400-arabic.woff2',
               './fonts/Amiri-400-latin.woff2',
               './fonts/Amiri-700-arabic.woff2',
               './fonts/Amiri-700-latin.woff2',
               './fonts/AmiriQuran-400-arabic.woff2',
               './fonts/AmiriQuran-400-latin.woff2',
               './fonts/IBMPlexSansArabic-300-arabic.woff2',
               './fonts/IBMPlexSansArabic-300-latin.woff2',
               './fonts/IBMPlexSansArabic-400-arabic.woff2',
               './fonts/IBMPlexSansArabic-400-latin.woff2',
               './fonts/IBMPlexSansArabic-500-arabic.woff2',
               './fonts/IBMPlexSansArabic-500-latin.woff2',
               './fonts/IBMPlexSansArabic-600-arabic.woff2',
               './fonts/IBMPlexSansArabic-600-latin.woff2',
               './fonts/IBMPlexSansArabic-700-arabic.woff2',
               './fonts/IBMPlexSansArabic-700-latin.woff2'];

self.addEventListener('install', e => {
  e.waitUntil(
    caches.open(CACHE)
      // كل ملف لوحده: فشل ملف مايوقّفش الباقي
      .then(c => Promise.all(SHELL.map(u => c.add(new Request(u, {cache:'reload'})).catch(() => {}))))
      .then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', e => {
  e.waitUntil(
    caches.keys()
      .then(ks => Promise.all(ks.filter(k => k !== CACHE).map(k => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  const isHTML = req.mode === 'navigate' || (req.headers.get('accept') || '').includes('text/html');

  if (isHTML) {
    // الشبكة أولًا، ولو وقعت نرجع النسخة المخزّنة (بنفس المسار مهما كانت ?v=)
    e.respondWith(
      fetch(req).then(r => {
        const cp = r.clone();
        caches.open(CACHE).then(c => c.put(req, cp)).catch(() => {});
        return r;
      }).catch(() =>
        caches.match(req, {ignoreSearch: true})
          .then(m => m || caches.match('./index.html', {ignoreSearch: true}))
          .then(m => m || Response.error())
      )
    );
    return;
  }

  // الملفات: المخزّن أولًا
  e.respondWith(
    caches.match(req, {ignoreSearch: true}).then(hit => hit || fetch(req).then(r => {
      if (r && r.status === 200 && (url.origin === location.origin ||
          /fonts\.(googleapis|gstatic)\.com|cdn\.jsdelivr\.net/.test(url.host))) {
        const cp = r.clone();
        caches.open(CACHE).then(c => c.put(req, cp)).catch(() => {});
      }
      return r;
    }))
  );
});

/* ===== إشعارات الويب ===== */
self.addEventListener('push', e => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (err) { d = { body: (e.data && e.data.text()) || '' }; }
  const title = d.title || 'وِرْد';
  const body = d.body || 'وردك النهاردة مستنيك.';
  e.waitUntil(self.registration.showNotification(title, {
    body: body, icon: './icon-192.png', badge: './icon-192.png',
    dir: 'rtl', lang: 'ar', tag: d.tag || 'wird-daily', renotify: false, data: { url: d.url || './' }
  }));
});

self.addEventListener('notificationclick', e => {
  e.notification.close();
  const url = (e.notification.data && e.notification.data.url) || './';
  e.waitUntil((async () => {
    const all = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    for (const c of all) { if (c.url.indexOf(url) > -1 && 'focus' in c) return c.focus(); }
    if (self.clients.openWindow) return self.clients.openWindow(url);
  })());
});
