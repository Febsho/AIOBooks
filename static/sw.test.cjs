const {readFileSync}=require('node:fs');
const {join}=require('node:path');
const assert=require('node:assert/strict');
const {test}=require('node:test');
const {runInNewContext}=require('node:vm');

function worker(){
 const handlers=new Map(),entries=new Map(),partitions=new Map();
 const cache={
   addAll:async paths=>paths.forEach(path=>entries.set(path,new Response(path))),
   match:async key=>entries.get(key.url?new URL(key.url).pathname:key)?.clone(),
   put:async (key,response)=>entries.set(key.url?new URL(key.url).pathname:key,response)
 };
 let offline=false;
 runInNewContext(readFileSync(join(__dirname,'sw.js'),'utf8'),{
   URL,Response,
   self:{location:{origin:'https://books.test'},addEventListener:(name,handler)=>handlers.set(name,handler),skipWaiting(){}},
   caches:{open:async name=>name.startsWith('aiobooks-offline-')?{
     match:async key=>partitions.get(name)?.get(new URL(key).pathname)?.clone()
   }:cache},
   fetch:async request=>{
     if(offline)throw Error('offline');
     return new Response(new URL(request.url||request).search)
   }
 });
 return {
   install:()=>new Promise(resolve=>handlers.get('install')({waitUntil:promise=>resolve(promise)})),
   offline:()=>{offline=true},
   cacheMedia(token,id,path,body){
     const key='aiobooks-offline-'+token+'-'+id;
     if(!partitions.has(key))partitions.set(key,new Map());
     partitions.get(key).set(path,new Response(body,{headers:{'Content-Type':'audio/mp4'}}))
   },
   request(path,{method='GET',mode='cors',range}={}){
     let response;
     handlers.get('fetch')({request:{url:new URL(path,'https://books.test').href,method,mode,headers:new Headers(range?{Range:range}:{})},
       respondWith:result=>{response=result}});
     return response
   }
 }
}

test('the offline shell preserves its navigation shortcuts and local scripts',async()=>{
 const app=worker();
 await app.install();app.offline();
 assert.equal(await (await app.request('/app?action=continue',{mode:'navigate'})).text(),'/app');
 assert.equal(await (await app.request('/',{mode:'navigate'})).text(),'/app');
 for(const path of ['/static/media.js','/static/glass.css','/static/preferences.js','/static/library-features.js','/static/downloads.js','/static/reading-features.js','/static/audio-editions.js','/static/admin.js','/static/admin.css'])
   assert.equal(await (await app.request(path)).text(),path)
});

test('the service worker leaves APIs, book assets and cross-origin requests alone',()=>{
 const app=worker();
 for(const path of ['/covers/1.jpg','/cover/1','/reader/id/0/0','/media/id','/timeline/id','https://other.test/static/media.js'])
   assert.equal(app.request(path),undefined,path);
 for(const path of ['/saved','/library','/progress','/catalog'])
   assert.equal(app.request(path,{method:'POST'}),undefined,path)
});

test('explicit offline audio reads only its own profile cache and serves byte ranges',async()=>{
 const app=worker(),token='a'.repeat(32),id='1'.repeat(32),path='/media/'+id+'/0';
 app.cacheMedia(token,id,path,'abcdef');app.offline();
 assert.equal(app.request(path),undefined);
 assert.equal(await (await app.request(path+'?aioOffline='+token)).text(),'abcdef');
 for(const [range,expected,content] of [['bytes=1-3','bcd','bytes 1-3/6'],['bytes=3-','def','bytes 3-5/6'],['bytes=-2','ef','bytes 4-5/6']]){
   const response=await app.request(path+'?aioOffline='+token,{range});
   assert.equal(response.status,206);
   assert.equal(await response.text(),expected);
   assert.equal(response.headers.get('Content-Range'),content)
 }
 const invalid=await app.request(path+'?aioOffline='+token,{range:'bytes=99-100'});
 assert.equal(invalid.status,416);
 assert.equal(invalid.headers.get('Content-Range'),'bytes */6');
 await assert.rejects(app.request(path+'?aioOffline='+'b'.repeat(32)),/offline/)
});

test('a home screen app installed at / opens the web app, a visit from it keeps the start page',()=>{
 const launch=(standalone,referrer,hash)=>{
   let target;
   try{runInNewContext(readFileSync(join(__dirname,'portal.js'),'utf8'),{
     navigator:{standalone},matchMedia:()=>({matches:false}),document:{referrer},location:{hash,replace:path=>{target=path}}
   })}catch{}
   return target
 };
 assert.equal(launch(true,'',''),'/app');
 assert.equal(launch(true,'https://books.test/app',''),undefined);
 assert.equal(launch(true,'','#profiles'),undefined);
 assert.equal(launch(false,'',''),undefined)
});
