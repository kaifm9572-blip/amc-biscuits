self.addEventListener('fetch',e=>{e.respondWith(fetch(e.request).catch(()=>caches.match(e.request)))});
self.addEventListener('install',e=>{self.skipWaiting();e.waitUntil(caches.open('amc137').then(c=>c.addAll(['.','index.html','logo-c.png','icon-192.png','apple-touch-icon.png','manifest.json'])))});
self.addEventListener('activate',e=>{e.waitUntil(caches.keys().then(ks=>Promise.all(ks.filter(k=>k!='amc137').map(k=>caches.delete(k))))))});
