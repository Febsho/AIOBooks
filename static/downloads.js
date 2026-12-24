/* Explicit, profile-partitioned offline downloads. The shell cache contains no account data. */
const offlineTitles=(()=>{
 const supported=()=>!!(window.caches&&navigator.serviceWorker&&window.isSecureContext);
 const layoutFor=file=>['epub','mobi','fb2'].includes(file?.ext)?'480x720x17':'';
 const read=(key,fallback)=>{try{return JSON.parse(localStorage.getItem(key))??fallback}catch{return fallback}};
 const write=(key,value)=>{try{localStorage.setItem(key,JSON.stringify(value))}catch{}};
 const prefix='aio.offline.',activeKey=prefix+'active',manifestKey=()=>prefix+owner;
 let owner='',data={},blocked=false,reopening=false,jobs=[],catalog=[],runs=new Map();
 const list=()=>Object.values(data.titles||{});
 const get=id=>data.titles?.[id];
 const has=id=>get(id)?.state==='Downloaded';
 const storageName=(id,token=data.token)=>'aiobooks-offline-'+token+'-'+id;
 const initialOwner=()=>read(activeKey,'');
 const changed=()=>{
   if(owner)write(manifestKey(),data);
   document.dispatchEvent(new Event('downloadsChanged'))
 };
 function start(name,offline=false,display=name){
   for(const run of runs.values())run.abort();
   runs=new Map();owner=name;blocked=offline?'connection':false;catalog=[];jobs=[];
   data=read(manifestKey(),{token:crypto.randomUUID?.().replaceAll('-','')||'',titles:{},remove:false});
   for(const row of list())if(row.state==='Downloading')row.state='Paused';
   write(activeKey,name);write(prefix+'name.'+name,display);changed();banner()
 }
 function signOut(){
   for(const run of runs.values())run.abort();
   const name=owner;
   for(const row of list())if(row.state==='Downloading')row.state='Paused';
   if(name)write(manifestKey(),data);
   localStorage.removeItem(activeKey);owner='';data={};blocked=false;reopening=false;banner()
 }
 function banner(){
   const bar=$('offlineBanner');if(!bar)return;
   bar.hidden=!owner||(!blocked&&navigator.onLine);document.body.classList.toggle('offlineMode',!bar.hidden);
   bar.firstElementChild.textContent=!navigator.onLine?'You’re offline':blocked==='session'?'Your downloads are available offline.':'Server unavailable. Your downloads are available offline.';
   bar.lastElementChild.hidden=blocked!=='session'||!navigator.onLine
 }
 function lock(){
   if(!owner||!list().some(row=>row.state==='Downloaded'))return false;
   blocked='session';banner();return true
 }
 function disconnect(){
   if(!owner||!list().some(row=>row.state==='Downloaded'))return false;
   if(!blocked)blocked='connection';banner();return true
 }
 function unlock(){blocked=false;banner();profilePrefs.sync();window.refreshLibraryFromJobs?.();savedBooks.refresh?.();bookmarks.sync().catch(()=>{})}
 async function restore(){
   if(!navigator.onLine||!owner||reopening)return;
   reopening=true;
   try{const session=await api('/session');if(owner===(session.profileKey||session.username))unlock();else location.reload()}
   catch{}finally{reopening=false;banner()}
 }
 addEventListener('offline',banner);addEventListener('online',restore);
 addEventListener('focus',()=>{if(blocked==='connection')restore()});
 setInterval(()=>{if(blocked==='connection'&&!document.hidden)restore()},30000);
 addEventListener('mediaLogout',signOut);
 $('offlineBanner').lastElementChild.onclick=()=>{
   $('overlay').classList.remove('hidden');$('leaveLogin').hidden=false;$('password').focus()
 };
 $('leaveLogin').onclick=()=>{$('leaveLogin').hidden=true;$('overlay').classList.add('hidden')};
 function scoped(item,url){
   if(!has(item.id)||!navigator.serviceWorker?.controller)return url;
   const source=new URL(url,location.href);
   if(source.origin!==location.origin)return url;
   source.searchParams.set('aioOffline',data.token);return source.pathname+source.search
 }
 const rawPage=(item,file,page)=>'/reader/'+item.id+'/'+file+'/'+page;
 function pagePath(item,file,page){
   const layout=layoutFor(item.files[file]),q=new URLSearchParams({inline:'1',w:1000});
   if(layout)q.set('layout',layout);
   return rawPage(item,file,page)+'?'+q
 }
 function contentsPath(item,file){
   const layout=layoutFor(item.files[file]);return rawPage(item,file,'contents')+(layout?'?layout='+layout:'')
 }
 async function asset(item,url,options){
   if(!has(item.id))return fetch(url,options);
   const cache=await caches.open(storageName(item.id)),r=await cache.match(url);
   return r||fetch(url,options)
 }
 const titles=()=>list().filter(row=>row.state==='Downloaded').map(row=>row.item);
 function merged(items){const all=new Map(items.map(item=>[item.id,item]));for(const item of titles())if(!all.has(item.id))all.set(item.id,item);return [...all.values()]}
 const format=bytes=>bytes>=1e9?(bytes/1e9).toFixed(2)+' GB':bytes>=1e6?(bytes/1e6).toFixed(1)+' MB':Math.round(bytes/1024)+' KB';
 async function download(item){
   if(!supported()||!owner||runs.has(item.id)||has(item.id))return;
   if(!navigator.onLine||blocked){notify('Connect and sign in to download this title.');return}
   navigator.storage?.persist?.().catch(()=>{});
   const run=new AbortController(),state=data,name=owner,id=item.id,cacheName=storageName(id);
   const row=state.titles[id]??={item,date:Date.now(),bytes:0,progress:0,done:{}};
   const persist=()=>{if(owner===name&&data===state)changed()};
   row.state='Downloading';row.error='';runs.set(id,run);persist();
   try{
     const cache=await caches.open(cacheName);
     async function save(url,optional=false,callback){
       if(!url)return;
       const stored=await cache.match(url);
       if(stored&&row.done[url]!==undefined)return callback?.(stored);
       const response=await fetch(url,{signal:run.signal});
       if(!response.ok){
         if(response.status===401)lock();
         if(optional&&[404,415].includes(response.status))return;
         throw Error(response.status===401?'Sign in again to continue.':'A file could not be downloaded ('+response.status+').')
       }
       if(callback)await callback(response.clone());
       const size=Number(response.headers.get('Content-Length'));
       if(size>0){await cache.put(url,response);row.done[url]=size}
       else{const blob=await response.blob();await cache.put(url,new Response(blob,{headers:response.headers}));row.done[url]=blob.size}
       row.bytes=Object.values(row.done).reduce((a,b)=>a+b,0);persist()
     }
     await save(item.cover,true);
     if(item.kind==='audio')await save('/timeline/'+id,true);
     for(const [index,file] of item.files.entries()){
       if(item.kind==='audio')await save(file.url);
       else{
         let count=0;
         await save(pagePath(item,index,0),false,async r=>{count=(await r.json()).count});
         if(!Number.isSafeInteger(count)||count<1)throw Error('The server did not return pages for this file.');
         await save(contentsPath(item,index),true);
         for(let page=1;page<count;page++){
           await save(pagePath(item,index,page));
           row.progress=(index+(page+1)/count)/item.files.length;persist()
         }
       }
       row.progress=(index+1)/item.files.length;persist()
     }
     await navigator.serviceWorker.ready;
     row.state='Downloaded';delete row.done;persist();
     window.extras?.downloaded();
     window.refreshLibraryFromJobs?.()
   }catch(error){
     if(row.state==='Downloading'){row.state=run.signal.aborted?'Paused':'Failed';row.error=run.signal.aborted?'':error.message}
     persist()
   }finally{
     if(runs.get(id)===run)runs.delete(id);
     if(run.signal.reason==='remove')await caches.delete(cacheName)
   }
 }
 async function remove(id){
   const cache=storageName(id),run=runs.get(id);run?.abort('remove');
   if(data.titles)delete data.titles[id];changed();
   if(supported()&&!run)await caches.delete(cache)
 }
 function finished(item){
   if(data.remove&&get(item.id))remove(item.id).catch(()=>{})
 }
 function setCatalog(items){catalog=items}
 function setJobs(value){jobs=value;document.dispatchEvent(new Event('downloadJobsChanged'))}
 const button=(label,action,cls='btn')=>Object.assign(text('button',label,cls),{type:'button',onclick:action});
 function manager(){
   const {body,dialog}=libraryFeatures.sheet('Downloads'),selected=new Set(),sizes=new Map();
   dialog.classList.add('downloadManager');let sort='date',usage;
   navigator.storage?.estimate?.().then(result=>{usage=result;if(dialog.open)draw()}).catch(()=>{});
   if(!supported())Promise.allSettled(catalog.map(async item=>{
     const list=await Promise.all(item.files.map(async file=>{
       try{
         const response=await fetch(file.url,{headers:{Range:'bytes=0-0'}});
         const length=response.headers.get('Content-Range')?.split('/').at(-1)||response.headers.get('Content-Length');
         response.body?.cancel().catch(()=>{});return response.ok?Number(length)||0:0
       }catch{return 0}
     }));
     sizes.set(item.id,list.reduce((a,b)=>a+b,0))
   })).then(()=>{if(dialog.open)draw()});
   const alive=()=>dialog.open;
   const update=()=>{if(alive())draw()};
   for(const event of ['downloadsChanged','downloadJobsChanged'])document.addEventListener(event,update);
   dialog.addEventListener('close',()=>{for(const event of ['downloadsChanged','downloadJobsChanged'])document.removeEventListener(event,update)});
   function draw(){
     const cached=supported(),rows=cached?list():catalog.map(item=>({item,state:'On server',date:item.added,bytes:sizes.get(item.id)||0,progress:1}));
     const bytes=rows.reduce((n,r)=>n+r.bytes,0),size=text('progress'),bar=text('div','','downloadSpace');
     size.max=Math.max(usage?.quota||0,bytes,1);size.value=bytes;size.setAttribute('aria-label','Space used by downloads');
     if(cached)bar.append(text('strong',format(bytes)+' downloaded'),size,text('small',usage?.quota?format(usage.quota)+' available to this site':'Browser storage'));
     else bar.append(text('strong','Downloads on this server'),text('small',format(bytes)+' across '+quantity(rows.length,'title')));
     const options=text('select');options.setAttribute('aria-label','Sort downloads');
     for(const [key,label] of [['date','Date'],['size','Size'],['title','Title']])options.add(new Option(label,key));
     options.value=sort;options.onchange=()=>{sort=options.value;draw()};
     const toggle=text('input'),label=text('label','','dateToggle');
     toggle.type='checkbox';toggle.checked=!!data.remove;
     toggle.onchange=()=>{data.remove=toggle.checked;changed()};
     label.append(toggle,text('span','Remove when finished'));
     const actions=text('div','','actions');
     const deleteRows=async ids=>{
       if(!await ask('Delete '+quantity(ids.length,'download')+'? ',cached?'The offline copies will be removed from this device.':'These files will be removed from the server.','Delete'))return;
       for(const id of ids)try{if(cached)await remove(id);else await api('/library/'+id+'/delete');selected.delete(id)}catch(error){notify(error.message)}
       window.refreshLibraryFromJobs?.();draw()
     };
     const del=button('Delete selected',()=>deleteRows([...selected]),'btn danger');del.disabled=!selected.size;
     const all=button('Delete all',()=>deleteRows(rows.map(r=>r.item.id)),'btn danger');all.disabled=!rows.length;
     actions.append(options,del,all);if(cached)actions.append(label);
     body.replaceChildren(bar,actions);
     if(!rows.length)body.append(text('p',cached?'Choose Download for offline use from a title’s menu in My Library.':'There are no downloads on this server.','notice'));
     rows.sort((a,b)=>sort==='title'?a.item.title.localeCompare(b.item.title):sort==='size'?b.bytes-a.bytes:b.date-a.date);
     for(const row of rows){
       const {item,state}=row,line=text('div','','downloadRow'),check=text('input'),copy=text('div'),controls=text('div','','actions');
       check.type='checkbox';check.checked=selected.has(item.id);check.setAttribute('aria-label','Select '+item.title);
       check.onchange=()=>{check.checked?selected.add(item.id):selected.delete(item.id);del.disabled=!selected.size};
       const cover=text('span','','downloadCover');if(item.cover){const img=text('img');img.alt='';img.src=scoped(item,item.cover);cover.append(img)}
       copy.append(text('strong',item.title),text('small',[singular[item.kind],row.bytes?format(row.bytes):'',state].filter(Boolean).join(' · ')));
       if(state!=='Downloaded'&&cached){
         const progress=text('progress');progress.max=1;progress.value=row.progress;progress.setAttribute('aria-label',item.title+' download progress');copy.append(progress);
         if(row.error)copy.append(text('small',row.error));
         if(state==='Downloading')controls.append(button('Pause',()=>{row.state='Paused';runs.get(item.id)?.abort();draw()}));
         else controls.append(button(state==='Failed'?'Retry':'Resume',()=>download(item)));
         controls.append(button('Cancel',()=>remove(item.id).catch(e=>notify(e.message))))
       }else controls.append(button('Open',()=>window.playLibraryItem(item,cover)));
       line.append(check,cover,copy,controls);body.append(line)
     }
     const pending=jobs.filter(job=>job.active);
     if(pending.length)body.append(text('h3','Server imports'));
     for(const job of pending){
       const row=text('div','','featureRow');
       row.append(text('span',[job.title,job.status,job.progress!=null?Math.round(job.progress)+'%':''].filter(Boolean).join(' · ')));
       if(!job.committed&&!job.cancel)row.append(button('Cancel',async()=>{try{await api('/job',{id:job.id,action:'cancel'});refreshJobs()}catch(e){notify(e.message)}}));
       body.append(row)
     }
   }
   draw()
 }
 return {start,displayName:key=>read(prefix+'name.'+key,key),signOut,restore,unlock,banner,lock,disconnect,locked:()=>!!blocked,initialOwner,supported,has,titles,merged,download,remove,manager,
   setCatalog,setJobs,finished,scoped,asset,pagePath,contentsPath,layoutFor,get}
})();
