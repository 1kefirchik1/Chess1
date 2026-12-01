/* сначала сеть, без сети берём сохранённую копию */
var CACHE='sora-714bf2726a';
var FILES=['./','index.html','manifest.webmanifest','icon-192.png','icon-512.png','icon-maskable.png'];
self.addEventListener('install',function(e){e.waitUntil(caches.open(CACHE).then(function(c){return c.addAll(FILES);}).then(function(){return self.skipWaiting();}));});
self.addEventListener('activate',function(e){e.waitUntil(caches.keys().then(function(k){return Promise.all(k.filter(function(n){return n.indexOf('sora-')===0&&n!==CACHE;}).map(function(n){return caches.delete(n);}));}).then(function(){return self.clients.claim();}));});
self.addEventListener('fetch',function(e){var u=new URL(e.request.url);if(e.request.method!=='GET'||(u.origin!==location.origin&&u.hostname!=='cdnjs.cloudflare.com'))return;
  e.respondWith(fetch(e.request).then(function(r){if(r.ok||r.type==='opaque'){var copy=r.clone();caches.open(CACHE).then(function(c){c.put(e.request,copy);});}return r;}).catch(function(){return caches.match(e.request,{ignoreSearch:true});}));});
