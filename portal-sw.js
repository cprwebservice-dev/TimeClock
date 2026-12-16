const CACHE='timeattendance-portal-r102-20261216';
const SHELL=['./portal.html','./portal.css?v=6.15.29-portal-r3-20261130','./portal.js?v=6.16-r102-20261216','./ux-r101.css?v=20261216-r101','./ux-r102.css?v=20261216-r102','./ux-r101.js?v=20261216-r101','./favicon.svg','./portal-manifest.webmanifest'];
const allowed=new Set(SHELL.map(x=>new URL(x,self.location.href).href));
self.addEventListener('install',e=>e.waitUntil(caches.open(CACHE).then(c=>c.addAll(SHELL)).then(()=>self.skipWaiting())));
self.addEventListener('activate',e=>e.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(k=>k!==CACHE&&k.startsWith('timeattendance-portal-')).map(k=>caches.delete(k)))).then(()=>self.clients.claim())));
self.addEventListener('fetch',e=>{
  if(e.request.method!=='GET'||!allowed.has(e.request.url))return;
  e.respondWith(fetch(e.request,{cache:'no-cache'}).then(async r=>{if(r.ok){const c=await caches.open(CACHE);await c.put(e.request,r.clone()).catch(()=>{});}return r;}).catch(async()=>{const cached=await caches.match(e.request,{cacheName:CACHE});return cached||Response.error();}));
});
