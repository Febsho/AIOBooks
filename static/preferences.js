/* Profile preferences and their durable, timestamped outbox. */
const profilePrefs=(()=>{
 const sections=['continue','stats','goal','recent','next','downloads','collections','wishlist','finished','library'];
 const fields={spread:['layout',{'1':'Single','2':'Double',cover:'Cover + pairs'}],
   readZoom:['size',{fit:'Fit page',width:'Fit width',large:'Enlarge'}],
   paperTone:['tone',{original:'Original',warm:'Warm',night:'Night'}],
   turn:['turn',{flip:'flip',fade:'fade',none:'none'}],readDirection:['rtl',{ltr:false,rtl:true}],
   tapEdges:['edges',{yes:true,no:false}],preload:['preload',{on:true,off:false}]};
 let owner='',data={},timer,request,older=false;
 const read=(key,fallback)=>{try{return JSON.parse(localStorage.getItem(key))??fallback}catch{return fallback}};
 const storage=()=> 'aio.profilePrefs.'+owner;
 const keep=()=>{try{localStorage.setItem(storage(),JSON.stringify(data))}catch{}};
 const get=(key,fallback)=>data.values?.[key]?.value??fallback;
 const changed=key=>document.dispatchEvent(new CustomEvent('profilePreferences',{detail:key}));
 function set(key,value,at){
   if(!owner||! /^[a-z][A-Za-z0-9._-]{0,95}$/.test(key)||JSON.stringify(get(key,null))===JSON.stringify(value))return;
   const stamp=at??Math.max(Date.now(),(data.values[key]?.at||0)+1),row={value,at:stamp};
   const encoded=JSON.stringify(value).replace(/[^\x00-\x7f]/g,c=>'\\u'+c.charCodeAt(0).toString(16).padStart(4,'0'));
   if(encoded.length>37000)throw Error('This setting is too large to sync.');
   data.values[key]=data.pending[key]=row;keep();changed(key);
   clearTimeout(timer);timer=setTimeout(sync,1000)
 }
 async function sync(){
   if(!owner||older||!navigator.onLine||window.offlineTitles?.locked()||request)return;
   clearTimeout(timer);
   const name=owner,state=data,run=Symbol();request=run;
   try{
     do{
       const changes={};let size=64;
       for(const [key,row] of Object.entries(state.pending)){
         const length=new TextEncoder().encode(JSON.stringify({[key]:row})).length;
         if(size+length>63000||Object.keys(changes).length>=450)break;
         changes[key]=row;size+=length
       }
       const result=await api('/preferences',{since:state.rev,changes});
       if(data!==state)return;
       state.rev=result.rev;
       const keys=[];
       for(const [key,row] of Object.entries(result.values)){
         if(row.at>=(state.values[key]?.at??-1)&&JSON.stringify(row)!==JSON.stringify(state.values[key])){
           state.values[key]=row;keys.push(key)
         }
       }
       for(const [key,row] of Object.entries(changes))if(state.pending[key]===row)delete state.pending[key];
       keep();keys.forEach(changed);
     }while(owner===name&&data===state&&Object.keys(state.pending).length)
   }catch(error){if(data===state&&error.status===404)older=true}
   finally{if(request===run)request=null}
 }
 function defaults(kind){
   return {layout:'Single',size:'Fit page',tone:'Original',turn:window.prefs?.turn||'flip',rtl:kind==='manga',edges:true,preload:true,translateTo:localStorage.getItem('aio.translateTo')||'de'}
 }
 function migrate(){
   for(const kind of ['ebook','comic','manga']){
     const key='reader.'+kind,prefix='aio.reader.'+owner+'.'+kind+'.',value=defaults(kind);
     let found=false;
     for(const [id,[field,map]] of Object.entries(fields)){
       const legacy=localStorage.getItem(prefix+id);
       if(legacy!==null&&Object.hasOwn(map,legacy)){value[field]=map[legacy];found=true}
     }
     if(found&&!data.values[key])set(key,value,1)
   }
   for(const key of Object.keys(localStorage)){
     const prefix='aio.reader.'+owner+'.title.';
     if(!key.startsWith(prefix)||!key.endsWith('.textSize'))continue;
     const id='title.'+key.slice(prefix.length,-9),font=Number(localStorage.getItem(key));
     if(!data.values[id]&&[14,17,20,24].includes(font))set(id,{font},1)
   }
   const goal=Number(localStorage.getItem('aio.goal.'+owner));
   if(goal>0&&!data.values.goal)set('goal',{minutes:goal},1);
   const hidden=[['stats','homeStats'],['goal','homeGoal'],['recent','homeRecent'],['wishlist','homeWishlist']]
     .filter(([,key])=>window.prefs?.[key]===false).map(([id])=>id);
   if(hidden.length&&!data.values.home)set('home',{order:sections,hidden},1)
 }
 function start(name){
   clearTimeout(timer);owner=name;older=false;request=null;
   data=owner?read(storage(),{rev:0,values:{},pending:{}}):{};
   if(owner){migrate();sync()}
 }
 function home(){
   const value=get('home',{}),order=Array.isArray(value.order)?value.order:[],hidden=Array.isArray(value.hidden)?value.hidden:[];
   return {order:[...new Set([...order,...sections].filter(key=>sections.includes(key)))],hidden:hidden.filter(key=>sections.includes(key))}
 }
 document.addEventListener('visibilitychange',()=>{if(!document.hidden)sync()});
 addEventListener('online',sync);addEventListener('mediaLogout',()=>start(''));
 setInterval(()=>{if(!document.hidden)sync()},60000);
 return {start,sync,get,set,home,fields,defaults,reader:kind=>({...defaults(kind),...get('reader.'+kind,{})}),
   library:()=>({view:'grid',sort:'recent',group:'',...get('library',{})}),
   collections:()=>Object.entries(data.values||{}).filter(([key,row])=>key.startsWith('collection.')&&row.value?.name&&Array.isArray(row.value.items)).map(([key,row])=>({key,...row.value})),
   title(item,patch){const key='title.'+item.id,value=get(key,{});if(patch)set(key,{...value,...patch});return value}}
})();
