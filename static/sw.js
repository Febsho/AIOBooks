const CACHE='aiobooks-shell-v37';
const ASSETS=new Set([
 '/static/glass.css','/static/ui.css','/static/menu.js','/static/lists.js','/static/preferences.js','/static/library-features.js','/static/downloads.js','/static/reading-features.js','/static/audio-editions.js',
 '/static/app.css','/static/media.css','/static/media.js','/static/settings.js','/static/saved.js',
 '/static/pageturn.js','/static/ring.js','/static/bookmarks.js','/static/readertools.js','/static/extras.js','/static/extras.css','/static/admin.js','/static/admin.css','/static/customize.js','/static/customize.css','/static/discovery.js','/static/search.js','/static/webtoon.js','/static/icon-192.png','/static/icon-512.png','/static/apple-touch-icon.png'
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
 const token=url.searchParams.get('aioOffline'),item=url.pathname.match(/^\/media\/([0-9a-f]{32})\/(?:cover|\d+)$/)?.[1];
 if(token&&item&&/^[a-f0-9]{32}$/.test(token)){
   url.searchParams.delete('aioOffline');
   event.respondWith(offlineMedia(request,url,'aiobooks-offline-'+token+'-'+item));
   return
 }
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

async function offlineMedia(request,url,name){
 const cache=await caches.open(name),response=await cache.match(url.href);
 if(!response)return fetch(url.href,{headers:request.headers,credentials:'same-origin'});
 const range=request.headers.get('Range');
 if(!range)return response;
 const blob=await response.blob(),size=blob.size,match=/^bytes=(\d*)-(\d*)$/.exec(range);
 let start=0,end=size-1;
 if(match?.[1]){
   start=Number(match[1]);if(match[2])end=Math.min(end,Number(match[2]))
 }else if(match?.[2])start=Math.max(0,size-Number(match[2]));
 if(!match||(!match[1]&&!match[2])||start>=size||end<start)
   return new Response(null,{status:416,headers:{'Content-Range':'bytes */'+size}});
 return new Response(blob.slice(start,end+1),{status:206,headers:{
   'Content-Type':response.headers.get('Content-Type')||'application/octet-stream',
   'Accept-Ranges':'bytes','Content-Range':'bytes '+start+'-'+end+'/'+size,'Content-Length':String(end-start+1)
 }})
}
