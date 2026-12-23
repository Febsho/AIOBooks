const {readFileSync}=require('node:fs');
const {join}=require('node:path');
const assert=require('node:assert/strict');
const {test}=require('node:test');
const {runInNewContext}=require('node:vm');

function worker(){
 const handlers=new Map(),entries=new Map();
 const cache={
   addAll:async paths=>paths.forEach(path=>entries.set(path,new Response(path))),
   match:async key=>entries.get(key.url?new URL(key.url).pathname:key)?.clone(),
   put:async (key,response)=>entries.set(key.url?new URL(key.url).pathname:key,response)
 };
 let offline=false;
 runInNewContext(readFileSync(join(__dirname,'sw.js'),'utf8'),{
   URL,
   self:{location:{origin:'https://books.test'},addEventListener:(name,handler)=>handlers.set(name,handler),skipWaiting(){}},
   caches:{open:async()=>cache},
   fetch:async request=>{
     if(offline)throw Error('offline');
     return new Response(new URL(request.url).search)
   }
 });
 return {
   install:()=>new Promise(resolve=>handlers.get('install')({waitUntil:promise=>resolve(promise)})),
   offline:()=>{offline=true},
   request(path,{method='GET',mode='cors'}={}){
     let response;
     handlers.get('fetch')({request:{url:new URL(path,'https://books.test').href,method,mode},
       respondWith:result=>{response=result}});
     return response
   }
 }
}

test('the offline shell preserves its navigation shortcuts and local scripts',async()=>{
 const app=worker();
 await app.install();app.offline();
 assert.equal(await (await app.request('/?action=continue',{mode:'navigate'})).text(),'/');
 assert.equal(await (await app.request('/static/media.js')).text(),'/static/media.js')
});

test('the service worker leaves APIs, book assets and cross-origin requests alone',()=>{
 const app=worker();
 for(const path of ['/covers/1.jpg','/cover/1','/reader/id/0/0','/media/id','/timeline/id','https://other.test/static/media.js'])
   assert.equal(app.request(path),undefined,path);
 for(const path of ['/saved','/library','/progress','/catalog'])
   assert.equal(app.request(path,{method:'POST'}),undefined,path)
});
