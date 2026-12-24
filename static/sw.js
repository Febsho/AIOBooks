const CACHE='aiobooks-shell-v3';
const ASSETS=new Set([
 '/static/app.css','/static/media.css','/static/media.js','/static/settings.js','/static/saved.js',
 '/static/pageturn.js','/static/ring.js','/static/bookmarks.js','/static/readertools.js','/static/icon-192.png','/static/icon-512.png','/static/apple-touch-icon.png'
]);

self.addEventListener('install',event=>{
 event.waitUntil(caches.open(CACHE).then(cache=>cache.addAll(['/',...ASSETS])).then(()=>self.skipWaiting()))
});
self.addEventListener('activate',event=>{
 event.waitUntil(caches.keys().then(keys=>Promise.all(keys
   .filter(key=>key.startsWith('aiobooks-shell-')&&key!==CACHE)
   .map(key=>caches.delete(key)))).then(()=>self.clients.claim()))
});
self.addEventListener('fetch',event=>{
 const {request}=event,url=new URL(request.url);
 if(request.method!=='GET'||url.origin!==self.location.origin)return;
 const shell=request.mode==='navigate'&&url.pathname==='/';
 if(!shell&&(!ASSETS.has(url.pathname)||url.search))return;
 event.respondWith((async()=>{
   try{
     const response=await fetch(request);
     if(response.ok&&!response.redirected){
       const cache=await caches.open(CACHE);
       await cache.put(shell?'/':request,response.clone()).catch(()=>{})
     }
     return response
   }catch(error){
     const cache=await caches.open(CACHE),cached=await cache.match(shell?'/':request);
     if(cached)return cached;
     throw error
   }
 })())
});
