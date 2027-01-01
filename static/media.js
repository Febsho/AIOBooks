(() => {
'use strict';
const by=id=>document.getElementById(id);
const library=by('mediaLibrary'), player=by('listenSheet'), reader=by('readSheet'), audio=by('localAudio'), mini=by('miniAudio');
const kinds={audio:'Audiobook',ebook:'Book',comic:'Comic',manga:'Manga'};
const icons={
 translate:'M3 5h12M9 3v2m3 0c-.5 4-3 7-7 9m2-7c1 3 3 5 6 6m1 8 4-10 4 10m-7-3h6',
 close:'M6 6l12 12M6 18L18 6',down:'M5 9l7 7 7-7',left:'M15 5l-7 7 7 7',right:'M9 5l7 7-7 7',
 play:'M7 4L20 12 7 20Z',pause:'M6 5h4v14H6zM14 5h4v14h-4z',
 prev:'M5 5v14M19 5L8 12l11 7z',next:'M19 5v14M5 5l11 7-11 7z',
 refresh:'M20 5v5h-5M20 10a8 8 0 1 0-1 7',
 settings:'M3 7h4m4 0h10M3 17h10m4 0h4M7 7a2 2 0 1 0 4 0 2 2 0 1 0-4 0M13 17a2 2 0 1 0 4 0 2 2 0 1 0-4 0',
 list:'M8 6h12M8 12h12M8 18h12M4 6h.1M4 12h.1M4 18h.1',bookmark:'M6 4h12v17l-6-4-6 4z',more:'M5 12h.1M12 12h.1M19 12h.1',
 share:'M12 15V3m-4 4 4-4 4 4M7 10H5v11h14V10h-2',
 voice:'M3 9h4l5-4v14l-5-4H3zM16 8a6 6 0 0 1 0 8m3-11a10 10 0 0 1 0 14',
 rewind:'M8 3H3v5M3 3l3.2 3.2A8.8 8.8 0 1 1 3.5 15',
 forward:'M16 3h5v5m0-5-3.2 3.2A8.8 8.8 0 1 0 20.5 15'
};
function icon(el,id){
 const svg=document.createElementNS('http://www.w3.org/2000/svg','svg');
 svg.setAttribute('viewBox','0 0 24 24');svg.setAttribute('aria-hidden','true');
 const path=document.createElementNS(svg.namespaceURI,'path');path.setAttribute('d',icons[id]);
 if(['play','pause','prev','next'].includes(id))path.setAttribute('fill','currentColor');
 svg.append(path);
 if(id==='rewind'||id==='forward'){
   path.setAttribute('stroke-width','1.4');
   const label=document.createElementNS(svg.namespaceURI,'text');
   label.textContent=window.prefs?.skip||'15';label.setAttribute('x','12');label.setAttribute('y','15.6');
   label.setAttribute('style','fill:currentColor;stroke:none;text-anchor:middle;font:bold 8px system-ui');svg.append(label)
 }
 el.replaceChildren(svg)
}
document.querySelectorAll('[data-symbol]').forEach(el=>icon(el,el.dataset.symbol));
function animate(el,frames,duration=280){
 if(!motionOK()||!el?.animate)return;
 return el.animate(frames,{duration,easing:'cubic-bezier(.18,.79,.25,1)'})
}
function show(sheet,origin){
 if(sheet.open)return;
 sheet.showModal();
 if(origin)coverZoom(sheet,origin)
}
async function dismiss(sheet){
 if(sheet.dataset.closing||!sheet.open)return;
 sheet.dataset.closing='1';
 try{
   const a=animate(sheet,[{opacity:1,transform:'none'},{opacity:0,transform:'translateY(32px) scale(.96)'}],190);
   if(a)await a.finished.catch(()=>{});
   sheet.close()
 }finally{delete sheet.dataset.closing}
}
for(const sheet of [by('editBook'),reader,player]){
 sheet.querySelector('[data-dismiss]').onclick=()=>dismiss(sheet);
 sheet.oncancel=e=>{e.preventDefault();dismiss(sheet)}
}
const coverVersions=new Map();
addEventListener('mediaLogout',()=>coverVersions.clear());
function art(item){
 const node=text('span','','libArt'+(item.kind==='audio'?' square':''));
 node.setAttribute('aria-hidden','true');node.append(text('b',item.title));
 if(item.cover){
   const img=new Image();img.alt='';img.loading='lazy';
   const version=coverVersions.get(item.id);
   const url=version&&!offlineTitles.has(item.id)?item.cover+(item.cover.includes('?')?'&':'?')+'v='+version:item.cover;
   const source=offlineTitles.scoped(item,url),session=authRevision;
   let retries=0;
   img.onerror=async()=>{
     if(!img.isConnected||session!==authRevision||!navigator.onLine||!source.startsWith('/')||retries++>4){img.remove();return}
     try{
       const reply=await fetch(source,{cache:'no-store'});
       if(reply.status===202){setTimeout(()=>{if(img.isConnected&&session===authRevision)img.src=source},2000);return}
       if(reply.ok&&session===authRevision){
         const local=URL.createObjectURL(await reply.blob());
         img.onload=()=>URL.revokeObjectURL(local);img.onerror=()=>{URL.revokeObjectURL(local);img.remove()};
         img.src=local;return
       }
     }catch{}
     img.remove()
   };
   if(item.kind==='audio')img.addEventListener('load',()=>{if(!node.querySelector('.coverFill'))coverFill(img)});
   img.src=source;node.append(img)
 }
 return node
}
function paint(el,item){
 const hue=Array.from(item.title).reduce((v,c)=>(v*31+c.codePointAt(0))%360,11);
 el.style.setProperty('--tone',hue)
}
// Pick the dominant colours of the poster; dark enough for white text on top.
const palettes=new Map();let accentItem='',accentRun=0,frontItem=null;
// On Overview the accent belongs to the cover in front of the ring, elsewhere to the title opened last.
function followFront(item){
 frontItem=item;
 if(view==='Overview'){applyAutomaticAccent();refreshAmbient()}
}
function activateAccent(item){
 if(!item?.cover)return;
 accentItem=item.cover;localStorage.setItem(accountKey('accentCover'),item.cover);
 applyAutomaticAccent(item)
}
function applyAutomaticAccent(item){
 const front=view==='Overview'&&frontItem?.cover?frontItem:null,cover=front?.cover||accentItem;
 if(window.prefs?.accent||!cover)return;
 const run=++accentRun,img=new Image(),source=front||item;
 img.onload=()=>{
   if(run!==accentRun||window.prefs?.accent)return;
   try{
     const [primary]=pickColours(img),[h,s,l]=primary.match(/[0-9.]+/g).map(Number);
     document.body.style.setProperty('--automatic-accent','hsl('+h+' '+Math.max(45,s)+'% '+Math.max(69,l)+'%)')
   }catch{}
 };
 img.src=source?offlineTitles.scoped(source,cover):cover
}
window.restoreAutomaticAccent=()=>applyAutomaticAccent();
window.clearCoverPalettes=()=>palettes.clear();
function pickColours(img){
 const canvas=document.createElement('canvas');canvas.width=canvas.height=32;
 const g=canvas.getContext('2d',{willReadFrequently:true});g.drawImage(img,0,0,32,32);
 const pixels=g.getImageData(0,0,32,32).data,buckets=new Map();
 for(let i=0;i<pixels.length;i+=4){
   const r=pixels[i]/255,gr=pixels[i+1]/255,b=pixels[i+2]/255,max=Math.max(r,gr,b),min=Math.min(r,gr,b),d=max-min;
   const l=(max+min)/2,s=d?d/(1-Math.abs(2*l-1)):0;
   const h=!d?0:60*(max===r?((gr-b)/d+6)%6:max===gr?(b-r)/d+2:(r-gr)/d+4);
   const key=s<.14?'grey':Math.round(h/30)%12,e=buckets.get(key)||{h:0,x:0,s:0,l:0,n:0,score:0};
   e.h+=Math.sin(h*Math.PI/180);e.x+=Math.cos(h*Math.PI/180);e.s+=s;e.l+=l;e.n++;
   e.score+=s<.14?.15:.3+s*(1-Math.abs(l-.5));
   buckets.set(key,e)
 }
 const best=[...buckets.values()].sort((a,b)=>b.score-a.score).slice(0,3);
 while(best.length<3)best.push(best[0]);
 return best.map((e,i)=>'hsl('+Math.round((Math.atan2(e.h,e.x)*180/Math.PI+360)%360)+' '+
   Math.round(Math.min(.72,e.s/e.n)*100)+'% '+Math.round(Math.max(.16,Math.min([.4,.32,.22][i],e.l/e.n))*100)+'%)')
}
window.tintFrom=function(el,url){
 el.dataset.tint=url||'';
 const apply=colours=>{
   if(el.dataset.tint!==(url||''))return;
   for(let i=0;i<3;i++)if(colours)el.style.setProperty('--c'+(i+1),colours[i]);else el.style.removeProperty('--c'+(i+1))
 };
 if(!url)return apply();
 if(palettes.has(url))return apply(palettes.get(url));
 apply();
 const source=new URL(url,location.href),foreign=source.origin!==location.origin&&source.protocol==='https:';
 const img=new Image();
 img.onload=()=>{try{const colours=pickColours(img);palettes.set(url,colours);apply(colours)}catch{}};
 img.src=foreign?'/artwork?url='+encodeURIComponent(source.href):url
};
// Match the desktop canvas to the artwork visible in the current view.
const ambient=document.createElement('div');
ambient.id='artworkCanvas';ambient.setAttribute('aria-hidden','true');document.body.prepend(ambient);
const ambientScreen=matchMedia('(min-width: 900px)');
let ambientTimer=0,ambientRun=0,ambientColours='',ambientShift=false;
function refreshAmbient(){
 clearTimeout(ambientTimer);
 const run=++ambientRun;
 if(!ambientScreen.matches||window.prefs?.theme!=='ambient'||document.hidden)return;
 ambientTimer=setTimeout(async()=>{
   const pane=document.querySelector('dialog[open]:has(.poster img,.libArt img)')||
     [by('mediaLibrary'),by('discovery'),by('dashboard')].find(part=>part&&!part.hidden);
   const artworks=[...(pane?.querySelectorAll('.poster img,.libArt img,.ringCover img')||[])]
     .filter(img=>{const box=img.getBoundingClientRect();return img.complete&&img.naturalWidth&&
       box.width>16&&box.height>16&&box.bottom>60&&box.top<innerHeight&&box.right>0&&box.left<innerWidth})
     .sort((a,b)=>a.getBoundingClientRect().top-b.getBoundingClientRect().top).slice(0,3);
   const found=await Promise.all(artworks.map(async img=>{
     const url=img.currentSrc||img.src;
     if(palettes.has(url))return palettes.get(url);
     try{
       const source=new URL(url,location.href);
       if(source.origin!==location.origin&&source.protocol==='https:'){
         const proxy=new Image();proxy.src='/artwork?url='+encodeURIComponent(source.href);await proxy.decode();img=proxy
       }
       const colours=pickColours(img);
       if(palettes.size>240)palettes.clear();
       palettes.set(url,colours);return colours
     }catch{return []}
   }));
   if(run!==ambientRun)return;
   const base=found.find(colors=>colors.length)||[],palette=[base[0],found[1]?.[0]||base[1],found[2]?.[0]||base[2]];
   const hash=palette.join('|');if(hash===ambientColours)return;
   ambientColours=hash;ambientShift=!ambientShift;ambient.classList.toggle('drift',ambientShift);
   palette.forEach((value,i)=>value?ambient.style.setProperty('--artwork-'+i,value):ambient.style.removeProperty('--artwork-'+i))
 },150)
}
window.refreshAmbient=refreshAmbient;
ambientScreen.addEventListener('change',refreshAmbient);
addEventListener('scroll',refreshAmbient,{passive:true,capture:true});
document.addEventListener('visibilitychange',refreshAmbient);
document.addEventListener('load',event=>{if(event.target instanceof HTMLImageElement)refreshAmbient()},true);
new MutationObserver(refreshAmbient).observe(document.body,{subtree:true,childList:true});
function clock(value){
 const t=Math.max(0,Math.floor(value||0)),hours=Math.floor(t/3600);
 return (hours?hours+':':'')+String(Math.floor(t/60)%60).padStart(hours?2:1,'0')+':'+String(t%60).padStart(2,'0')
}
function progressKey(item){return 'aio.media.'+window.activeProfileKey+'.'+(item.progressKey||item.id)}
function saved(item){
 try{return JSON.parse(localStorage.getItem(progressKey(item)))||{}}catch{return {}}
}
function store(item,record){
 try{localStorage.setItem(progressKey(item),JSON.stringify(record))}catch{}
}
// While the server is asked for a newer position, the old one must not be written back.
let holding='';
function save(item,file,value,extra){
 if(!item||!Number.isFinite(value)||holding===item.id)return;
 const old=saved(item);
 
 // Opening or pausing without moving is no news for the other devices.
 const unmoved=old.at&&old.file===file&&Math.abs((extra?.done??0)-(old.done??0))<.001&&
   (item.kind==='audio'?Math.abs(old.value-value)<1:old.value===value);
 const relaid=old.at&&extra?.count&&old.count&&extra.count!==old.count&&Math.abs(extra.done-old.done)<1/extra.count+.001;
 if(unmoved||relaid)return;
 const record={file,value,at:Date.now(),...extra};
 store(item,record);
 window.trackProgress?.(item,file,extra);
 send(item.id,record)
}
const outbox=new Map();let sendTimer=0,progressSession=0;
function send(id,record){
 if(!/^[0-9a-f]{32}$/.test(id))return;
 outbox.set(id,record);
 if(!sendTimer)sendTimer=setTimeout(flush,2000)
}
function flush(){
 clearTimeout(sendTimer);sendTimer=0;
 if(!by('user').textContent)return outbox.clear();
 if(!navigator.onLine||offlineTitles.locked())return;
 const session=progressSession;
 for(const [id,record] of outbox){
   outbox.delete(id);
   fetch('/progress',{method:'POST',headers:{'Content-Type':'application/json'},keepalive:true,
     body:JSON.stringify(record.reset?{action:'reset',item:id,at:record.at}:{action:'save',item:id,record})})
     // Offline: kept and retried with the next pull.
     .then(r=>{if(session===progressSession&&!r.ok&&(r.status>=500||r.status===401)&&!outbox.has(id))outbox.set(id,record)}).catch(()=>{if(session===progressSession&&!outbox.has(id))outbox.set(id,record)})
 }
}
// Takes over every position that is newer than the one on this device, and returns their ids.
async function pull(item=''){
 if(!by('user').textContent||offlineTitles.locked()||!navigator.onLine)return new Set();
 flush();
 const session=progressSession,{items={}}=await api('/progress',{action:'pull',item}),changed=new Set();
 if(session!==progressSession)return changed;
 for(const [id,record] of Object.entries(items)){
   const local=saved({id});
   if(record.at<=(local.at||0))continue;
   changed.add(id);
   if(record.reset){try{localStorage.removeItem(progressKey({id}))}catch{}}
   else store({id},record)
 }
 // Positions this device had before syncing existed, or made while offline.
 for(const entry of item?[]:collection){
   const local=saved(entry);
   if(local.at&&local.at>(items[entry.id]?.at||0))send(entry.id,local)
 }
 return changed
}
const within=(promise,ms)=>Promise.race([promise,new Promise(resolve=>setTimeout(resolve,ms,new Set()))]).catch(()=>new Set());
// Where to continue in a file of `count` pages: other layouts and other apps only know the fraction.
function resumePage(item,mark,file,count){
 if(Number.isFinite(mark.value)&&(!mark.count||mark.count===count))return Math.min(count-1,mark.value);
 const inside=Math.max(0,Math.min(1,(mark.done||0)*item.files.length-file));
 return Math.max(0,Math.min(count-1,Math.round(inside*count)-1))
}
function resumeFile(item,mark){
 if(Number.isFinite(mark.value))return item.files[mark.file]?mark.file:0;
 return Math.max(0,Math.min(item.files.length-1,Math.ceil((mark.done||0)*item.files.length)-1))
}
function slider(el,value,max){
 el.max=Math.max(1,max||1);el.value=value||0;
 el.style.setProperty('--played',(100*el.value/el.max)+'%')
}
const shortcutBlocked=e=>e.target.closest?.('button,a,input,select,textarea');
// End matter and credits are rarely played or paged through, so this counts as finished.
const FILE_END=.98;
let collection=[],filter='',loadId=0;
let libraryIndex=new Map();
// One item for each title; further versions of it stay behind the one in use.
const titles=()=>groupChapters(titleVersions.single(collection));
window.libraryItems=()=>collection;
window.titleProgress=saved;
window.continueItems=()=>itemsInProgress();
window.continueItem=(item,cover)=>openItem(item,cover);
window.coverArt=item=>art(item);
window.libraryArt=art;
let seriesFolders=[];
function rememberSeries(rows){seriesFolders=Array.isArray(rows)?rows:[]}
function setCollection(items){
 offlineTitles.setCatalog(items);collection=offlineTitles.merged(items);
 titleVersions.index(collection);
 libraryIndex=new Map();
 for(const item of collection){const key=savedBooks.libraryKey(item);if(!libraryIndex.has(key))libraryIndex.set(key,[]);libraryIndex.get(key).push(item)}
 document.dispatchEvent(new Event('libraryChanged'))
}
// The owned copy in the same format; comics and manga are kept apart by some sources only.
const drawn=kind=>kind==='manga'?'comic':kind;
window.libraryMatch=book=>{
 if(!book.author)return;
 const found=libraryIndex.get(savedBooks.libraryKey(book))?.find(item=>!book.kind||drawn(item.kind)===drawn(book.kind));
 return found&&titleVersions.current(found)
};
window.playLibraryItem=(item,cover)=>window.openLibrarySources?window.openLibrarySources(item,cover):openItem(item,cover);
window.refreshLibraryFromJobs=async()=>{
 if(!by('user').textContent||offlineTitles.locked()||!navigator.onLine)return;
 const owner=by('user').textContent;
 try{const response=await api('/library');if(owner===by('user').textContent){rememberSeries(response.series);setCollection(response.items);redraw()}}catch{}
};
document.addEventListener('downloadsChanged',()=>{
 if(!navigator.onLine||offlineTitles.locked()){setCollection([]);redraw()}
});
window.libraryTitleOptions=(item,cover,anchor)=>itemMenu(item,cover,anchor);
function drawWishlist(){
 const root=by('libWishlist');
 root.replaceChildren();
 if(!filter)savedBooks.wishlist(root)
}
document.addEventListener('savedBooksChanged',()=>{
 if(!library.hidden)drawLibrary();
 if(view==='Statistics'||view==='Overview')dashboard()
});
function chapterRead(item){
 return (saved(item).done||0)>=1
}
// Collections list a series once too; lists.js runs outside this closure.
window.groupChapters=groupChapters;
window.libraryTitles=()=>collection;
function groupChapters(items){
 const groups=new Map(),output=[];
 const chaptersById=new Map(),folders=new Map(seriesFolders.map(row=>[row.id,row]));
 for(const entry of collection){
   if(!entry.chapter)continue;
   const id=entry.chapter.id;
   if(!chaptersById.has(id))chaptersById.set(id,[]);
   chaptersById.get(id).push(entry)
 }
 for(const item of items){
   const info=item.chapter;
   if(!info){output.push(item);continue}
   if(groups.has(info.id))continue;
   const rank=new Map((folders.get(info.id)?.chapters||[]).map((id,index)=>[id,index]));
   const chapters=(chaptersById.get(info.id)||[]).sort((a,b)=>
     (rank.has(a.id)?rank.get(a.id):1e9)-(rank.has(b.id)?rank.get(b.id):1e9)||
     (Number(a.chapter.number??Infinity)-Number(b.chapter.number??Infinity))||
     (Number(a.chapter.volume??Infinity)-Number(b.chapter.volume??Infinity))||
     a.title.localeCompare(b.title,undefined,{numeric:true}));
   const folder={...item,id:info.id,title:info.title,author:info.author,seriesFolder:true,chapters,auto:!!info.auto,custom:!!info.custom,
     cover:navigator.onLine&&!offlineTitles.locked()?'/library/series/'+info.id+'/cover':item.cover};
   groups.set(info.id,folder);output.push(folder)
 }
 return output
}
const seriesAction=(id,data={})=>api('/library/series/'+id,data);
async function openSeries(folder){
 const {dialog,body}=libraryFeatures.sheet(folder.title);
 // The page takes the colours of the series cover, like the page of a single title.
 dialog.classList.add('seriesSheet');window.tintFrom(dialog,folder.cover);
 let large=localStorage.getItem('aio.seriesLargeCovers')==='1',chapters=folder.chapters||collection.filter(item=>item.chapter?.id===folder.id),gaps=[],continueId=null;
 const action=(label,fn)=>{const b=text('button',label,'btn');b.type='button';b.onclick=fn;return b};
 const open=item=>{dialog.close();openItem(item)};
 const openGap=async number=>{
   try{
     const found=await seriesAction(folder.id,{action:'find-chapter',number});
     dialog.close();openDetail(found.book,null,null,false,found.number)
   }catch(error){notify(error.message)}
 };
 function render(){
   if(!dialog.open)return;
   const fresh=new Map(collection.map(item=>[item.id,item]));
   chapters=chapters.map(item=>({...item,...fresh.get(item.id)}));
   const finished=item=>item.read??chapterRead(item);
   const unread=chapters.filter(item=>!finished(item));
   const resume=unread.find(i=>i.id===continueId)||unread.find(i=>saved(i).at)||unread[0];
   const online=navigator.onLine&&!offlineTitles.locked(),controls=text('div','','actions');
   if(resume)controls.append(action('Continue reading',()=>open(resume)));
   if(online&&chapters.some(finished))controls.append(action('Delete read chapters',async()=>{
     if(!await ask('Delete read chapters?','This removes the read chapters from your library.','Delete'))return;
     try{
       const result=await seriesAction(folder.id,{action:'delete-read'}),removed=new Set(result.deleted);
       for(const id of removed){await offlineTitles.remove(id);localStorage.removeItem(progressKey({id}))}
       chapters=chapters.filter(item=>!removed.has(item.id));
       setCollection(collection.filter(item=>!removed.has(item.id)));redraw();
       if(Object.keys(result.failed).length)notify(Object.values(result.failed)[0]);
       if(chapters.length)await update();else dialog.close()
     }catch(error){notify(error.message)}
   }));
   const own=chapters[0]?.chapter.custom,grouped=own||chapters[0]?.chapter.auto;
   dialog.classList.toggle('bigCovers',large);
   controls.append(action(large?'Show as list':'Large covers',()=>{large=!large;localStorage.setItem('aio.seriesLargeCovers',large?'1':'0');render()}));
   if(online)controls.append(action('Choose cover',()=>coverPicker(folder,render)));
   if(online&&!grouped)controls.append(action('AniList match',()=>seriesMatch(folder)),action('Series details',()=>seriesDetails(folder,dialog)));
   body.replaceChildren(controls);
   if(online&&gaps.length&&!grouped){
     const missing=text('button','Get a missing chapter · '+gaps.length,'pickerButton');missing.type='button';missing.setAttribute('aria-haspopup','menu');
     missing.onclick=()=>glassMenu.open(missing,[{items:[...gaps].sort((a,b)=>a-b).map(number=>({label:'Chapter '+number,action:()=>openGap(number)}))}],{label:'Missing chapters',search:true});
     body.append(missing)
   }
   const list=text('div','','seriesList');body.append(list);
   for(const item of chapters){
     const number=item.chapter.number,row=text('div','','featureRow seriesChapter');row.dataset.item=item.id;
     {
       const details=text('span','','rowWords'),title=grouped?item.title:item.chapter.label||(number?'Chapter '+number:item.title);
       const read=finished(item),mark=saved(item);
       details.append(text('strong',title),text('small',read?'Read':mark.done>0||item.progress?.done>0?'In progress':'Unread'));
       const start=action(read?(item.kind==='audio'?'Listen again':'Read again'):(mark.done||item.progress?.done)>0?'Continue':item.kind==='audio'?'Listen':'Read',()=>open(item));
       const controls=text('div','','actions');
       controls.append(start);
       if(online){
         controls.append(action(read?'Mark unread':'Mark read',async()=>{
           try{
             const at=Date.now(),record={...saved(item),at,done:read?0:1,fileDone:false};
             const response=await api('/progress',read?{action:'reset',item:item.id,at}:{action:'save',item:item.id,record});
             if(read)store(item,{at,done:0,reset:true});else store(item,response.newer||record);
             await update();redraw()
           }catch(error){notify(error.message)}
         }),action('Cover',()=>coverPicker(item,render)));
         if(grouped){
           const index=chapters.indexOf(item);
           if(index>0)controls.append(action('Move up',()=>moveInFolder(folder,chapters,index,-1).then(rows=>{chapters=rows;render()}).catch(error=>notify(error.message))));
           if(index<chapters.length-1)controls.append(action('Move down',()=>moveInFolder(folder,chapters,index,1).then(rows=>{chapters=rows;render()}).catch(error=>notify(error.message))));
           controls.append(action('Remove from folder',()=>placeInFolder([item],'').then(()=>{chapters=chapters.filter(c=>c.id!==item.id);chapters.length?render():dialog.close()}).catch(error=>notify(error.message))));
         }
       }
       const cover=art(item);cover.onclick=()=>open(item);
       row.append(cover,details,controls)
     }
     list.append(row)
   }
 }
 async function update(){
   const data=await seriesAction(folder.id);
   chapters=data.series.chapters;gaps=data.gaps;continueId=data.series.continueId;
   for(const item of chapters){
     if(item.progress?.at>(saved(item).at||0))store(item,item.progress);
   }
   render()
 }
 render();
 if(navigator.onLine&&!offlineTitles.locked()){
   try{
     await update();
     if(!folder.chapters?.[0]?.chapter?.custom&&!folder.chapters?.[0]?.chapter?.auto){
       const remote=await seriesAction(folder.id,{action:'gaps'});
       gaps=[...new Set([...gaps,...remote.gaps])];render()
     }
   }catch(error){if(dialog.open)body.append(text('p',error.message,'notice'))}
 }
}
async function seriesDetails(folder,dialog){
 try{const found=await seriesAction(folder.id,{action:'details'});dialog?.close();openDetail(found.book)}
 catch(error){notify(error.message)}
}
function seriesMenu(folder,at){
 const own=folder.chapters[0]?.chapter.custom,grouped=own||folder.chapters[0]?.chapter.auto;
 const online=navigator.onLine&&!offlineTitles.locked(),unread=folder.chapters.filter(item=>!chapterRead(item));
 const resume=unread.find(item=>saved(item).at)||unread[0];
 const remove=async()=>{
   if(!await ask('Delete “'+folder.title+'”?','All '+quantity(folder.chapters.length,own?'title':'chapter')+' are removed from your library. This cannot be undone.','Delete'))return;
   for(const item of folder.chapters){
     try{await api('/library/'+item.id+'/delete');await offlineTitles.remove(item.id);forget(item);setCollection(collection.filter(i=>i.id!==item.id))}
     catch(error){notify(error.message);break}
   }
   redraw()
 };
 const markAll=async()=>{
   for(const item of unread){
     const at=Date.now(),record={...saved(item),at,done:1,fileDone:false};
     try{const response=await api('/progress',{action:'save',item:item.id,record});store(item,response.newer||record)}catch(error){notify(error.message);break}
   }
   redraw()
 };
 glassMenu.open(at,[
   {title:folder.title,items:[
     ...(resume?[{label:'Continue reading',icon:'book',action:()=>openItem(resume)}]:[]),
     {label:grouped?'Show titles':'Show chapters',icon:'folder',action:()=>openSeries(folder)},
     ...(online&&!grouped?[{label:'Series details',icon:'search',action:()=>seriesDetails(folder)}]:[]),
     ...(online&&grouped?[{label:'Rename folder',icon:'pencil',action:()=>renameFolder(folder)},
       {label:'Remove folder',hint:'The titles stay in your library',icon:'folder',action:()=>placeInFolder(folder.chapters,'').catch(error=>notify(error.message))}]:[])]},
   {items:online?[
     ...(unread.length?[{label:'Mark all as read',icon:'check',action:markAll}]:[]),
     {label:'Choose cover',icon:'image',action:()=>coverPicker(folder,redraw)},
     ...(grouped?[]:[{label:'AniList match',icon:'pencil',action:()=>seriesMatch(folder)}])]:[]},
   {items:online?[{label:grouped?'Delete folder and titles':'Delete series',icon:'trash',danger:true,action:remove}]:[]}
 ],{label:'Options for '+folder.title})
}
async function seriesMatch(folder){
 const {dialog,body}=libraryFeatures.sheet('AniList match');
 const status=text('p','Loading …','notice'),form=text('form','','actions'),results=text('div');
 const query=text('input');query.value=folder.title;query.required=true;query.setAttribute('aria-label','AniList title');
 form.append(query,text('button','Search','btn'));body.append(status,form,results);
 const base={service:'anilist',item:folder.id};
 try{
   const state=await api('/tracking',{...base,action:'match'});
   status.textContent=state.connected?(state.match?'Matched to '+state.match.title:'No match selected.'):
     'Connect AniList in Settings → Sync and tracking.';
   if(!state.connected){form.hidden=true;return}
   form.onsubmit=async event=>{
     event.preventDefault();results.textContent='Searching …';
     try{
       const found=await api('/tracking',{...base,action:'search',query:query.value});
       results.replaceChildren();
       if(!found.found.length)results.textContent='No matches found.';
       for(const match of found.found){
         const button=text('button',[match.title,match.detail].filter(Boolean).join(' · '),'featureChoice');
         button.onclick=async()=>{
           try{await api('/tracking',{...base,action:'link',id:match.id});dialog.close();notify('AniList match saved.','AniList')}
           catch(error){status.textContent=error.message}
         };results.append(button)
       }
     }catch(error){results.textContent=error.message}
   }
 }catch(error){status.textContent=error.message;form.hidden=true}
}
async function coverPicker(item,redrawSheet){
 const {dialog,body}=libraryFeatures.sheet('Choose cover');
 const status=text('p','Searching for covers …','notice'),choices=text('div','','coverChoices'),actions=text('div','','actions');
 body.append(status,actions,choices);
 const endpoint='/library/'+(item.seriesFolder?'series/':'')+item.id+'/covers';
 const confirm=async(path,data)=>{
   try{
     await api(path,data);coverVersions.set(item.id,Date.now());
     dialog.close();await window.refreshLibraryFromJobs?.();redrawSheet?.();notify('Cover updated.','Artwork')
   }
   catch(error){status.textContent=error.message}
 };
 if(item.chapter&&!item.seriesFolder){
   const pick=text('form','','actions'),pageInput=text('input');
   pageInput.type='number';pageInput.min=1;pageInput.value=1;pageInput.required=true;pageInput.setAttribute('aria-label','Page number');
   const file=text('select');file.setAttribute('aria-label','Chapter file');item.files.forEach((f,i)=>file.add(new Option(f.name,i)));
   pick.append(file,pageInput,text('button','Use page','btn'));pick.onsubmit=e=>{
     e.preventDefault();confirm('/library/'+item.id+'/chapter-cover',{page:Number(pageInput.value)-1,file:Number(file.value)})
   };
   body.insertBefore(pick,status);
   const reset=text('button','Reset page cover','btn');reset.onclick=()=>confirm('/library/'+item.id+'/chapter-cover',{action:'reset'});actions.append(reset)
 }
 const reset=text('button','Clear cover choice','btn');reset.onclick=()=>confirm(endpoint,{action:'reset'});actions.append(reset);
 if(item.seriesFolder){
   const members=text('div','','coverChoices');
   for(const title of item.chapters||[]){
     if(!title.cover)continue;
     const button=text('button','','btn'),img=new Image();
     img.alt='';img.src=title.cover;button.append(img,text('span',title.title));
     button.onclick=()=>confirm(endpoint,{action:'member',item:title.id});members.append(button)
   }
   const upload=text('input');upload.type='file';upload.accept='image/png,image/jpeg,image/webp';
   upload.setAttribute('aria-label','Choose a logo or picture from this device');
   upload.onchange=async()=>{
     const file=upload.files[0];if(!file)return;
     try{
       if(!['image/png','image/jpeg','image/webp'].includes(file.type)||file.size>16000000)throw Error();
       const src=await createImageBitmap(file),canvas=document.createElement('canvas');
       let scale=Math.min(1,900/Math.max(src.width,src.height)),chosen='';
       do{
         canvas.width=Math.round(src.width*scale);canvas.height=Math.round(src.height*scale);
         canvas.getContext('2d').drawImage(src,0,0,canvas.width,canvas.height);
         chosen=canvas.toDataURL('image/jpeg',.86);scale*=.8
       }while(chosen.length>45000);
       src.close();await confirm(endpoint,{action:'upload',image:chosen})
     }catch{status.textContent='Choose a JPEG, PNG or WebP under 16 MB.'}
   };
   body.insertBefore(members,status);actions.append(upload)
 }
 try{
   let found;
   do {
     found=await api(endpoint,{action:'search'});
     if(found.status==='searching')await new Promise(resolve=>setTimeout(resolve,2000));
   }while(dialog.open&&found.status==='searching');
   if(!dialog.open)return;
   status.textContent=found.candidates.length?'':'No matching covers found.';
   for(const option of found.candidates){
     const button=text('button','','btn'),img=new Image();
     img.alt='';img.src=option.cover;
     button.append(img,text('span',option.provider+' · '+option.width+' × '+option.height));
     button.onclick=()=>confirm(endpoint,{action:'choose',candidate:option.id});choices.append(button)
   }
 }catch(error){status.textContent=error.message}
}
// A title of the library as a tile, with its progress and its menu.
function libraryCard(item,stack=[]){
  const b=text('button'),cover=art(item),mark=saved(item);paint(b,item);
  if(item.seriesFolder){
    const wrapper=text('div','','libItem seriesStack'),copy=text('div','','libCopy');
    copy.append(text('strong',item.title),text('small',item.author),text('span',quantity(item.chapters.length,item.chapters[0]?.chapter.custom||item.chapters[0]?.chapter.auto?'title':'chapter'),'mKicker'));
    cover.append(text('span',String(item.chapters.length),'stackCount glass'));
    const more=text('button','⋯','editItem glass');more.setAttribute('aria-label','Options for '+item.title);
    wrapper.dataset.series=item.id;more.onclick=e=>{e.stopPropagation();seriesMenu(item,more)};more.onpointerdown=e=>e.stopPropagation();
    b.append(cover,copy);b.onclick=()=>openSeries(item);wrapper.append(b,more);return wrapper
  }
  const detail=savedBooks.setAside(item,mark)?'✓ Finished':mark.at?(item.kind==='audio'?clock(mark.value):
    Number.isFinite(mark.value)?'Page '+(mark.value+1):Math.round((mark.done||0)*100)+'%'):'';
  const copy=text('div','','libCopy');copy.append(text('strong',item.title),text('small',item.author||'Unknown author'),
    text('span',[kinds[item.kind],detail,offlineTitles.has(item.id)?'Downloaded':''].filter(Boolean).join(' · '),'mKicker'));
  if(mark.done>0){const meter=text('progress','','libProgress');meter.max=1;meter.value=Math.min(1,mark.done);meter.setAttribute('aria-label','Title progress');cover.append(meter)}
  const versions=titleVersions.of(item).length;
  if(versions>1)cover.append(text('span',versions+' versions','versionBadge'));
  const wrapper=text('div','','libItem'),more=text('button','⋯','editItem glass');
  if(stack.length>1){
    wrapper.classList.add('seriesStack');cover.append(text('span',String(stack.length),'stackCount glass'));
    b.onclick=()=>{const {body}=libraryFeatures.sheet(libraryFeatures.series(item));const row=text('div','','libGroupGrid');
      stack.forEach(entry=>row.append(libraryCard(entry)));body.append(row)}
  }else b.onclick=()=>openFromCover(item,cover);
  more.setAttribute('aria-label','Options for '+item.title);wrapper.dataset.item=item.id;
  more.onclick=e=>{e.stopPropagation();itemMenu(item,cover,more)};
  more.onpointerdown=e=>e.stopPropagation();b.append(cover,copy);wrapper.append(b,more);return wrapper
}
window.libraryCard=item=>libraryCard(item);
const LIBRARY_PARTS={wishlist:['Wishlist','libWishlist'],collections:['Collections','libCollections'],resume:['Continue','libResume'],titles:['Your titles','libGrid']};
function libraryParts(){
 const value=profilePrefs.get('libraryParts',{}),order=Array.isArray(value.order)?value.order:[];
 return {order:[...new Set([...order,...Object.keys(LIBRARY_PARTS)].filter(k=>k in LIBRARY_PARTS))],hidden:(value.hidden||[]).filter(k=>k!=='titles')}
}
function arrangeLibrary(){
 const {order,hidden}=libraryParts(),nodes=Object.fromEntries(order.map(k=>[k,by(LIBRARY_PARTS[k][1])]));
 const first=Object.values(nodes).sort((a,b)=>a.compareDocumentPosition(b)&Node.DOCUMENT_POSITION_FOLLOWING?-1:1)[0];
 const mark=document.createComment('');first.before(mark);
 for(const key of order){mark.before(nodes[key]);nodes[key].classList.toggle('partHidden',hidden.includes(key))}
 mark.remove()
}
function editLibrary(){
 const {body}=libraryFeatures.sheet('Arrange My Library');
 function draw(){
   const state=libraryParts(),save=()=>{profilePrefs.set('libraryParts',state);drawLibrary();draw()};
   body.replaceChildren(...state.order.map((id,i)=>{
     const row=text('div','','featureRow'),check=text('input'),label=text('label'),actions=text('div','','actions');
     check.type='checkbox';check.checked=!state.hidden.includes(id);check.disabled=id==='titles';
     check.onchange=()=>{state.hidden=check.checked?state.hidden.filter(x=>x!==id):[...state.hidden,id];save()};
     label.append(check,text('span',LIBRARY_PARTS[id][0]));
     for(const [step,word,icon] of [[-1,'up','↑'],[1,'down','↓']]){
       const move=text('button',icon,'btn');move.type='button';move.setAttribute('aria-label','Move '+LIBRARY_PARTS[id][0]+' '+word);move.disabled=!state.order[i+step];
       move.onclick=()=>{[state.order[i],state.order[i+step]]=[state.order[i+step],id];save()};actions.append(move)
     }
     row.append(label,actions);return row
   }))
 }
 draw()
}
window.editLibraryParts=editLibrary;
const libraryText=value=>value.normalize('NFKD').replace(/\p{M}/gu,'').toLowerCase().trim();
function drawLibrary(){
 arrangeLibrary();drawWishlist();
 const collections=by('libCollections');collections.replaceChildren();libraryFeatures.collectionRow(collections);
 if(window.drawTracker?.(filter)){by('libResume').replaceChildren();by('facet').hidden=true;return}
 const q=libraryText(by('libSearch').value),terms=q.split(/\s+/),options=profilePrefs.library();
 const grid=by('libGrid'),resume=by('libResume'),facet=by('facet'),old=facet.value;
 for(const b of by('libViews').children)b.setAttribute('aria-pressed',String(b.dataset.view===options.view));
 const group=options.group||(options.view==='shelves'?'series':'');
 const groups=b=>String(group==='author'?b.author:b.facets?.[group]||'').split(',').map(x=>x.trim()).filter(Boolean);
 let items=collection.filter(b=>(!filter||filter==='downloaded'&&offlineTitles.has(b.id)||b.kind===filter)&&(!q||matches(b)));
 function matches(b){
   const value=libraryText([b.title,b.author,b.folder,b.chapter?.title,b.chapter?.author].join(' '));
   return terms.every(term=>value.includes(term))
 }
 const names=[...new Set(items.flatMap(groups))].sort((a,b)=>a.localeCompare(b));
 facet.hidden=!options.group||!names.length;facet.replaceChildren(new Option('All groups',''),...names.map(x=>new Option(x,x)));
 if(!facet.hidden&&names.includes(old)){facet.value=old;items=items.filter(i=>groups(i).includes(old))}
 const single=filter==='downloaded'?rows=>rows:titleVersions.single,eligible=new Set(items.map(item=>item.id));
 const resumable=single(items);
 items=groupChapters(resumable);
 grid.replaceChildren();resume.replaceChildren();grid.dataset.view=options.view;
 by('libStatus').textContent=quantity(items.length,'title');
 if(!items.length){emptyState(grid,collection.length?'No matching titles.':'Imported titles will appear here.',
   collection.length?'Clear filters':'Explore Discovery',()=>{
     if(!collection.length){navigate('Discovery');return}
     by('libSearch').value=by('facet').value='';by('libFilters').firstElementChild.click()
   });return}
 const alpha=(a,b)=>a.title.localeCompare(b.title,undefined,{numeric:true});
 const progress=new Map();
 function mark(item){
   if(!progress.has(item))progress.set(item,saved(item));
   return progress.get(item)
 }
 const ordering={recent:(a,b)=>(mark(b).at||0)-(mark(a).at||0),added:(a,b)=>(b.added||0)-(a.added||0),
   title:alpha,author:(a,b)=>(a.author||'').localeCompare(b.author||''),progress:(a,b)=>(mark(b).done||0)-(mark(a).done||0)};
 items.sort((a,b)=>(ordering[options.sort]||ordering.recent)(a,b)||alpha(a,b));
 const current=!q&&options.sort==='recent'&&resumable.sort(ordering.recent).find(item=>mark(item).at&&
   (item.chapter?!chapterRead(item):!savedBooks.setAside(item,mark(item))));
 if(current&&!q&&options.sort==='recent'){
   const button=text('button','','glass'),cover=art(current),copy=text('span','','resumeCopy'),arrow=text('span');
   paint(button,current);icon(arrow,current.kind==='audio'?'play':'right');
   copy.append(text('span',current.kind==='audio'?'Continue listening':'Continue reading','mKicker'),
     text('strong',current.title),text('small',progressText(current)));
   button.append(cover,copy,arrow);button.onclick=()=>openItem(current,cover);resume.append(button)
 }
 const manga=items.filter(item=>item.kind==='manga');
 if(manga.length && manga.length<items.length){
   render(items.filter(item=>item.kind!=='manga'));
   grid.append(text('h2','Manga · '+manga.length,'mangaHeading'));
   render(manga)
 }else render(items);
 function render(items){
   if(options.view==='shelves'){
     const shelves=new Map();
     for(const item of items){
       const key=groups(item)[0]||'Other titles';
       if(!shelves.has(key))shelves.set(key,[]);
       shelves.get(key).push(item)
     }
     for(const [name,rows] of shelves){
       const section=text('section','','libShelf'),rail=text('div','','libGroupGrid');
       const works=new Set(rows.map(titleVersions.key));
       section.append(shelfHeading(name,()=>showCollection(name,()=>single(collection.filter(item=>eligible.has(item.id)&&works.has(titleVersions.key(item)))),{local:true})),rail);
       if(group!=='series'){
         const stacks=new Map();
         for(const item of rows){const key=libraryFeatures.series(item)||item.id;if(!stacks.has(key))stacks.set(key,[]);stacks.get(key).push(item)}
         for(const stack of stacks.values())rail.append(libraryCard(stack[0],stack))
       }else rows.forEach(item=>rail.append(libraryCard(item)));
       grid.append(section)
     }
   }else items.forEach(item=>grid.append(libraryCard(item)))
 }
}
const libraryPreference=patch=>profilePrefs.set('library',{...profilePrefs.library(),...patch});
document.addEventListener('profilePreferences',e=>{
 if(['library','versions'].includes(e.detail)&&!library.hidden)drawLibrary();
 if(e.detail==='versions'){dashboard();document.dispatchEvent(new Event('libraryChanged'))}
 if(e.detail==='home'||e.detail==='goal'||e.detail.startsWith('collection.')){if(!library.hidden)drawLibrary();dashboard()}
 if(reading&&e.detail==='reader.'+reading.kind&&reader.open)applyReaderSettings(reading,true);
 if(active&&e.detail==='title.'+active.id)applyRate(active)
});
for(const [kind,label] of Object.entries({'':'All',audio:'Audiobooks',ebook:'Books',comic:'Comics',manga:'Manga',downloaded:'Downloaded'})){
 const b=text('button',label);b.setAttribute('aria-pressed',String(!kind));
 b.onclick=()=>{filter=kind;for(const btn of by('libFilters').children)btn.setAttribute('aria-pressed',String(btn===b));drawLibrary();window.spawn?.(by('libGrid').children);by('libBody').scrollTop=0};
 by('libFilters').append(b)
}
window.openLibrary=async function(folder){
 const id=++loadId;
 if(by('activityDialog').open)by('activityDialog').close();
 setView('My Library');
 if(!navigator.onLine||offlineTitles.locked()){setCollection([]);drawLibrary();return}
 by('libStatus').textContent='Loading library …';
 by('libResume').replaceChildren();by('libWishlist').replaceChildren();skeleton(by('libGrid'),'Loading library',12);
 try{
   const result=await api('/library');
   if(loadId!==id||library.hidden)return;
   rememberSeries(result.series);setCollection(result.items);
   if(folder){
     const item=collection.find(b=>b.folder===folder||b.id===folder);
     if(item){drawLibrary();openItem(item.chapter?groupChapters([item])[0]:item);return}
   }
   drawLibrary();window.spawn([...by('libResume').children,...by('libGrid').children]);
   window.refreshTrackerTabs?.();
   refresh()
 }catch(e){if(id===loadId){if(offlineTitles.locked()||!navigator.onLine){setCollection([]);drawLibrary()}else{by('libStatus').textContent='';emptyState(by('libGrid'),e.message,'Retry',()=>window.openLibrary(folder))}}}
};
for(const [view,label,path] of [['grid','Grid','M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z'],['list','List','M8 6h12M8 12h12M8 18h12M4 6h.1M4 12h.1M4 18h.1'],['shelves','Shelves','M4 4v14m4-14v14m4-14v14m4-13 4 13M2 21h20']]){
 const button=text('button'),mark=glyph('link');mark.firstChild.setAttribute('d',path);button.type='button';button.dataset.view=view;
 button.setAttribute('aria-label',label);button.title=label;button.append(mark);
 button.onclick=()=>libraryPreference({view});by('libViews').append(button)
}
by('libArrange').onclick=()=>{
 const options=profilePrefs.library(),choices=(key,labels)=>Object.entries(labels).map(([value,label])=>({label,checked:options[key]===value,action:()=>libraryPreference({[key]:value})}));
 glassMenu.open(by('libArrange'),[{title:'Sort by',items:choices('sort',{recent:'Recently opened',added:'Recently added',title:'Title',author:'Author',progress:'Progress'})},
   {title:'Group by',items:choices('group',{'':'No grouping',author:'Author',series:'Series',genres:'Genres'})},
   {items:[{label:'Arrange sections',hint:'Order, and hide what you do not need',icon:'folder',action:editLibraryParts}]}],{label:'Sort and group'})
};
by('facet').onchange=drawLibrary;
by('libReload').onclick=()=>window.openLibrary();
let searchWait=0;by('libSearch').oninput=()=>{clearTimeout(searchWait);searchWait=setTimeout(drawLibrary,120)};
function openItem(item,cover){
 if(item?.seriesFolder)return openSeries(item);
 if(!item?.files?.length){notify('There are no playable files for this title.');return}
 const origin=cover?.getBoundingClientRect?.();
 if((!navigator.onLine||offlineTitles.locked())&&!offlineTitles.has(item.id)){notify('Download this title before opening it offline.');return}
 tick();record(item);
 const mark=saved(item),part=item.files[mark.file]?mark.file:0;
 if(item.kind==='audio'){
   show(player,origin);mini.hidden=true;
   // Playback starts at once, within the click; a newer position from elsewhere is taken over right after.
   if(active?.id!==item.id){startTrack(item,part,mark.value||0);catchUp()}
   else{catchUp();play()}
 }else{
   audio.pause();activateAccent(item);openReader(item);window.extras?.openBook(cover,item.kind==='manga',item.kind)
 }
}
async function catchUp(){
 const item=active;if(!item||holding===item.id)return;
 holding=item.id;
 const changed=await within(pull(item.id),5000);
 if(holding===item.id)holding='';
 if(active===item&&changed.has(item.id))await applyRemote(item)
}
// Move what is open to the position that another device or app reached.
async function applyRemote(item){
 const mark=saved(item);if(!mark.at)return;
 if(item===active){
   const file=item.files[mark.file]?mark.file:0;
   // Switching tracks must not write the old place over the one just received.
   holding=item.id;
   try{
     if(file===track&&audio.readyState)audio.currentTime=mark.value||0;
     else startTrack(item,file,mark.value||0,!audio.paused)
   }finally{holding=''}
 }
 if(item.id===reading?.id&&data){
   const file=resumeFile(item,mark);
   if(file!==part){part=file;by('readFiles').value=String(file);paper.replaceChildren()}
   data=null;
   const count=(await prepare(0)).result.count;
   loadPage(resumePage(item,mark,file,count))
 }
}
let refreshing=false;
async function refresh(){
 if(refreshing||document.hidden||!by('user').textContent||offlineTitles.locked()||!navigator.onLine)return;
 refreshing=true;
 try{
   const changed=await pull();
   const busy=active&&!audio.paused?active.id:'';
   for(const item of [active,reading])if(item&&item.id!==busy&&changed.has(item.id))await applyRemote(item);

   if(changed.size){if(!library.hidden)drawLibrary();dashboard()}
 }catch{}finally{refreshing=false}
}
setInterval(refresh,60000);
document.addEventListener('visibilitychange',()=>{if(document.hidden)flush();else refresh()});
addEventListener('online',refresh);
addEventListener('offline',()=>{if(reader.open&&offlineTitles.has(reading?.id))relayout()});
const speeds=[.65,.8,1,1.15,1.25,1.5,1.75,2,2.5];
function rates(el){for(const n of speeds)el.add(new Option(n+'×',n));el.value='1'}
rates(by('listenRate'));rates(by('miniRate'));
by('miniSleep').replaceChildren(...[...by('sleepTimer').options].map(o=>o.cloneNode(true)));
let active=null,track=0,sleep=0,lastSaved=0,defaultSleepHandled=false,sleepEndedTrack=false;
window.playingItem=()=>active;
window.sleepLeft=()=>[by('sleepTimer').value,deadline?Math.max(0,deadline-Date.now()):0];
let heard=null,lastCoverage=0,deadline=0,sleepFade=0,sleepPosition=0,endedSleep=0,previousChapter=-1;
function applyRate(item){
 const rate=profilePrefs.title(item).speed||Number(window.prefs?.speed)||1;
 for(const id of ['listenRate','miniRate']){
   const select=by(id);if(![...select.options].some(option=>Number(option.value)===rate))select.add(new Option(rate+'×',rate));
   select.value=String(rate)
 }
 if(!accelerated)audio.playbackRate=Math.max(.5,Math.min(3,rate))
}
function sampleAudio(final=false){
 if(!active||!Number.isFinite(audio.duration))return;
 const time=audio.currentTime,now=performance.now(),normal=!audio.paused&&!audio.seeking||final;
 if(normal&&heard?.item===active&&heard.track===track){
   const elapsed=(now-heard.at)/1000,delta=time-heard.time;
   if(delta>=0&&delta<=elapsed*Math.max(1,audio.playbackRate)+.6){
     heard.end=time;
     if(final||now-lastCoverage>=1500){completion.audio(active,track,heard.start,time,audio.duration);heard.start=time;lastCoverage=now}
     heard.time=time;heard.at=now;return
   }
   if(heard.end>heard.start)completion.audio(active,track,heard.start,heard.end,audio.duration)
 }
 heard=normal?{item:active,track,time,start:time,end:time,at:now}:null
}
function resetCoverage(){
 if(heard?.item===active&&heard.end>heard.start)completion.audio(active,track,heard.start,heard.end,audio.duration);
 heard=null
}
function syncAudio(){
 const playing=active&&!audio.paused;
 player.classList.toggle('playing',!!playing);mini.classList.toggle('playing',!!playing);
 by('miniPrevious').disabled=by('previousTrack').disabled;by('miniNext').disabled=by('nextTrack').disabled;
 for(const id of ['toggleAudio','miniToggle']){
   icon(by(id),playing?'pause':'play');by(id).setAttribute('aria-label',playing?'Pause':'Play')
 }
 if('mediaSession' in navigator)navigator.mediaSession.playbackState=!active?'none':playing?'playing':'paused'
}
function rememberAudio(){
 if(!active||!(audio.readyState>0))return;
 const at=(timeline?.offsets[track]||0)+audio.currentTime;
 const extra=timeline?{done:at/timeline.length,left:Math.max(0,timeline.length-at)}
   :{done:(track+audio.currentTime/(audio.duration||1))/active.files.length};
 save(active,track,audio.currentTime,extra)
}
function play(){
 if(!active)return;
 if(audio.ended&&sleepEndedTrack&&active.files[track+1]){
   startTrack(active,track+1);return
 }
 if(window.prefs?.skipSilence)enableSilenceDetection();
 audio.play().catch(e=>{if(e.name!=='AbortError')by('playerStatus').textContent='Tap play or check the audio format.'})
}
function toggle(){if(audio.paused)play();else audio.pause()}
function startTrack(item,n,offset=0,autoplay=true){
 if(!item?.files[n])return;
 resetCoverage();rememberAudio();audio.pause();sleepEndedTrack=false;
 if(active!==item){
   defaultSleepHandled=false;previousChapter=-1;endedSleep=0;
   by('sleepRecovery').hidden=true;
   retries=0;clearTimeout(retryTimer);pausedAt=0;inspectAudio(item)
 }
 active=item;track=n;lastSaved=0;activeTab='chapters';
 applyRate(item);activateAccent(item);
 const file=item.files[n];
 paint(player,item);paint(mini,item);tintFrom(player,item.cover);tintFrom(mini,item.cover);
 by('albumArt').replaceChildren(art(item));by('miniArt').replaceChildren(art(item));
 by('miniLabel').textContent=item.title;by('playerTitle').textContent=item.title;by('playerAuthor').textContent=item.author;
 by('playerSwitch').hidden=!window.hasOtherFormat?.(item);by('playerSwitch').onclick=()=>switchFormat(item);
 if(!timeline)by('trackSelect').value=String(n);
 by('previousTrack').disabled=n===0;by('nextTrack').disabled=n===item.files.length-1;
 by('playerStatus').textContent='Loading …';if(!timeline)by('chapterName').textContent='Part '+(n+1);by('bookLeft').textContent='';by('trackTime').textContent=clock(offset);by('trackLeft').textContent='';
 scrubbing=null;
 if(!timeline){slider(by('trackPosition'),0,1);drawChapterMarks(by('trackPosition'))}
 audio.onloadedmetadata=()=>{
   if(offset>0&&offset<audio.duration)audio.currentTime=offset;
   if(!accelerated)audio.playbackRate=Number(by('listenRate').value);
   by('playerStatus').textContent=''
 };
 audio.src=offlineTitles.scoped(item,file.url);audio.playbackRate=Number(by('listenRate').value);if(autoplay)play();
 if('mediaSession' in navigator&&window.MediaMetadata){
   navigator.mediaSession.metadata=new MediaMetadata({title:item.title,artist:item.author,album:file.name,artwork:item.cover?[{src:item.cover}]:[]})
 }
}
function setTimer(extend=false){
 clearInterval(sleep);sleep=0;deadline=0;sleepFade=0;audio.volume=desiredVolume;
 const minutes=Number(by('sleepTimer').value);
 if(!extend){sleepPosition=(timeline?.offsets[track]||0)+audio.currentTime;by('sleepRecovery').hidden=true}
 if(minutes>0)deadline=Date.now()+minutes*60000;
 else if(extend)deadline=Date.now()+300000;
 if(minutes||deadline)sleep=setInterval(checkTimer,250);
 checkTimer()
}
function checkTimer(){
 const mode=Number(by('sleepTimer').value);
 const at=(timeline?.offsets[track]||0)+audio.currentTime,index=timeline?Math.max(0,timeline.cuts.findLastIndex(c=>c.at<=at)):track;
 const chapter=section(index),chapterLeft=chapter.start+chapter.length-at;
 const left=deadline?(deadline-Date.now())/1000:mode===-1&&chapter.length?chapterLeft/Math.max(.5,audio.playbackRate):null;
 by('sleepCountdown').textContent=left===null?'':clock(Math.max(0,left));
 if(left!==null&&left<=12&&left>0&&!audio.paused){
   sleepFade=12-left;audio.volume=desiredVolume*Math.min(1,left/12)
 }
 if(left!==null&&left<=0&&(deadline||!audio.paused))endSleep()
}
function endSleep(){
 clearInterval(sleep);sleep=0;deadline=0;sleepFade=0;endedSleep=Date.now();
 by('sleepTimer').value=by('miniSleep').value='0';by('sleepCountdown').textContent='';
 audio.pause();audio.volume=desiredVolume;
 by('playerStatus').textContent='Sleep timer ended';
 const panel=by('sleepRecovery');panel.hidden=false;
}
function extendSleep(){
 if(!active)return;
 if(endedSleep&&Date.now()-endedSleep<120000){
   endedSleep=0;setTimer(true);play();return
 }
 if(deadline||by('sleepTimer').value==='-1'){setTimer(true);by('playerStatus').textContent='Sleep timer extended by 5 minutes'}
}
by('sleepRewind').onclick=()=>{jumpTo(sleepPosition);by('sleepRecovery').hidden=true;play()};
by('sleepKeep').onclick=()=>{by('sleepRecovery').hidden=true;endedSleep=0};
for(const button of by('sleepRecovery').querySelectorAll('[data-rewind]'))button.onclick=()=>{
 seek(-Number(button.dataset.rewind)*60);by('sleepRecovery').hidden=true;endedSleep=0;play()
};
by('sleepPermission').onclick=async()=>{
 try{
   if(typeof window.DeviceMotionEvent?.requestPermission==='function'&&await DeviceMotionEvent.requestPermission()!=='granted')return;
   by('sleepPermission').textContent='Shake to extend enabled';by('sleepPermission').disabled=true
 }catch{by('playerStatus').textContent='Motion access is unavailable in this browser.'}
};
by('sleepPermission').hidden=typeof window.DeviceMotionEvent?.requestPermission!=='function';
let lastShake=0;
addEventListener('devicemotion',e=>{
 const a=e.acceleration;if(!a||Date.now()-lastShake<2200)return;
 if(Math.hypot(a.x||0,a.y||0,a.z||0)>15){lastShake=Date.now();extendSleep()}
});
function stop(){
 tick();resetCoverage();rememberAudio();audio.pause();active=null;clearTimeout(retryTimer);stopSilenceDetection();audio.onloadedmetadata=null;
 audio.removeAttribute('src');audio.load();mini.hidden=true;by('sleepTimer').value=by('miniSleep').value='0';setTimer();
 if('mediaSession' in navigator)navigator.mediaSession.metadata=null;
 syncAudio();dismiss(player)
}
let timeline=null,fileTimeline=null,chapterSource='File chapters';
function chapterTitle(title,i){
 let name=(title||'').replace(/\.[a-z0-9]{2,4}$/i,'').replace(/_/g,' ').replace(/^(?:(?:chapter|part|track|kapitel|disc)\s*)?\d+[\s.:-]*/i,'').trim();
 if(name.length>55||name.toLowerCase()===active.title.toLowerCase())name='';
 return 'Chapter '+(i+1)+(name?' · '+name:'')
}
let scrubbing=null;
// One bar for the whole book, cut into its chapters. Where chapters are too close to tell
// apart, the bar stays solid and only the current one is lit.
function drawChapterMarks(bar){
 const width=bar.clientWidth,cuts=timeline?.cuts||[],key=width+':'+cuts.length+':'+(timeline?.length||0);
 if(bar.dataset.marks===key)return;
 bar.dataset.marks=key;
 let mask='';
 if(width&&cuts.length>1&&width/cuts.length>=10){
   const stops=['#000 0'];let last=0;
   for(const cut of cuts.slice(1)){
     const x=cut.at/timeline.length*width;
     if(x-last<6||width-x<4)continue;
     last=x;const p=(cut.at/timeline.length*100).toFixed(3)+'%';
     stops.push('#000 calc('+p+' - 1.5px)','#0000 calc('+p+' - 1.5px)','#0000 calc('+p+' + 1.5px)','#000 calc('+p+' + 1.5px)')
   }
   if(stops.length>1)mask='linear-gradient(to right,'+stops.join(',')+',#000 100%)'
 }
 bar.style.webkitMaskImage=bar.style.maskImage=mask
}
function paintTimeline(t,total,part){
 for(const id of ['trackPosition','miniPosition']){
   const bar=by(id);
   slider(bar,t,total);drawChapterMarks(bar);bar.setAttribute('aria-valuetext',clock(t)+' of '+clock(total));
   bar.style.setProperty('--from',(timeline?part.start/total*100:0)+'%');
   bar.style.setProperty('--to',(timeline?(part.start+part.length)/total*100:0)+'%')
 }
}
// Start and length of the chapter (or single track) that the scrubber shows.
function section(index){
 if(!timeline)return {start:0,length:audio.duration||0};
 const start=timeline.cuts[index]?.at||0;
 return {start,length:(timeline.cuts[index+1]?.at??timeline.length)-start}
}
function span(seconds){
 const mins=Math.round(seconds/60);
 return mins>=60?Math.floor(mins/60)+'h '+mins%60+'m':mins+'m'
}
let activeTab='chapters',audioPanelOpener=null;
const audioPanel=by('chapterSheet'),audioList=by('chapterSheetList');
const audioButton=(label,action,cls='btn')=>Object.assign(text('button',label,cls),{type:'button',onclick:action});
function showAudioPanel(tab='chapters',opener){
 if(!active)return;
 activeTab=tab;
 if(audioPanel.hidden){audioPanelOpener=opener;audioPanel.hidden=false;coverPlayer(true)}
 drawAudioPanel();
 if(!audioPanel.contains(document.activeElement))by('chapterSheetClose').focus({preventScroll:true})
}
function hideAudioPanel(){
 if(audioPanel.hidden)return;
 audioPanel.hidden=true;coverPlayer(false);
 if(player.open)audioPanelOpener?.focus({preventScroll:true});
 audioPanelOpener=null
}
// The controls below the panel cannot be reached; the row above it stays in use.
function coverPlayer(on){for(const el of player.children)if(el!==audioPanel&&el!==player.firstElementChild)el.inert=on}
player.oncancel=e=>{e.preventDefault();audioPanel.hidden?dismiss(player):hideAudioPanel()};
player.addEventListener('close',hideAudioPanel);
function drawAudioPanel(editing,mark){
 if(!active||audioPanel.hidden)return;
 const item=active,tab=activeTab;
 const select=by('trackSelect'),now=Number(select.value);
 by('audioPanelTitle').textContent=tab==='bookmarks'?'Bookmarks':'Chapters';
 audioList.replaceChildren();
 const add=audioButton('Add bookmark',()=>{
   const page=Math.floor(audio.currentTime),count=Math.max(1,Math.round(audio.duration||1));
   drawAudioPanel('new',{item:item.id,file:track,page:Math.min(count-1,page),count,place:Math.min(count-1,page)/count,label:by('chapterName').textContent+' · '+clock(page)})
 });
 add.disabled=!Number.isFinite(audio.duration);
 if(tab==='bookmarks')audioList.append(add);
 if(editing){
   const form=readerExtras.noteForm(mark.text||'',value=>{
     if(editing==='new')bookmarks.add({...mark,text:value});
     else bookmarks.edit(mark.id,value);
     showAudioPanel('bookmarks')
   },()=>drawAudioPanel());
   audioList.append(form);form.querySelector('textarea').focus();return
 }
 if(tab==='chapters'){
   audioList.append(text('p',chapterSource,'small'));
   if(fileTimeline)audioList.append(audioButton('Choose edition…',()=>audioEditions.picker(item,fileTimeline.length,value=>{if(active===item)useAudioEdition(value)})));
   for(const [i,option] of [...select.options].entries()){
     const row=audioButton('',()=>{changeChapter(i);hideAudioPanel()},'audioChapterRow');
     row.setAttribute('aria-current',String(i===now));row.append(text('span',i+1),text('strong',option.textContent),text('small',timeline?clock(section(i).length):''));
     audioList.append(row)
   }
 }else{
   const rows=bookmarks.of(item.id);
   if(!rows.length)audioList.append(text('p','No bookmarks yet.','toolNote'));
   for(const row of rows){
     const card=text('div','','toolCard'),jump=audioButton(row.label||clock(row.page),()=>{jumpBookmark(row);hideAudioPanel()},'bookmarkOpen'),actions=text('div','','actions');
     if(row.file===track&&Math.abs(audio.currentTime-row.page)<2)jump.setAttribute('aria-current','true');
     card.append(jump);if(row.text)card.append(text('p',row.text,'bookmarkText'));
     actions.append(audioButton(row.text?'Edit note':'Add note',()=>drawAudioPanel('edit',row)),
       audioButton('Delete',async()=>{if(await ask('Delete bookmark?','The note is deleted on all your devices.','Delete'))bookmarks.remove(row.id)},'btn danger'));
     card.append(actions);audioList.append(card)
   }
 }
 // The focused row was replaced: stay in the panel.
 if(document.activeElement===document.body)by('chapterSheetClose').focus({preventScroll:true})
}
function jumpBookmark(row){
 if(row.file===track)audio.currentTime=Math.min(audio.duration||Infinity,row.page);
 else startTrack(active,row.file,row.page,!audio.paused)
}
function playerMenu(){
 if(!active)return;
 const item=active,offline=offlineTitles.supported()&&offlineTitles.has(item.id),finished=savedBooks.isFinished(item);
 glassMenu.open(by('playerMore'),[
   {items:[{label:'Chapters',action:()=>showAudioPanel('chapters',by('playerMore'))},{label:'Bookmarks and notes',action:()=>showAudioPanel('bookmarks',by('playerMore'))},
     {label:'Skip silence',checked:silenceControl.checked,disabled:silenceControl.disabled,action:()=>silenceControl.click()},
     {label:'Book club',action:()=>window.showAudioClub?.(item,clock(audio.currentTime),(timeline?.offsets[track]||0)+audio.currentTime,timeline?.length||audio.duration)}]},
   {items:[...(item.author?[{label:'View author',hint:item.author,action:()=>libraryFeatures.author(item.author.split(',')[0].trim(),item.language,item.kind)}]:[]),
     {label:'Book details',action:()=>{
       const {body}=libraryFeatures.sheet(item.title);
       body.append(text('p',item.author));
       Object.entries(item.facets||{}).forEach(([key,value])=>body.append(text('p',key[0].toUpperCase()+key.slice(1)+' · '+value)));
       body.append(text('h3','Files'),...item.files.map(file=>text('p',file.name,'small')))
     }},
     {label:'Versions',action:()=>titleVersions.sheet(item)},
     {label:finished?'Mark as not finished':'Mark as finished',action:()=>savedBooks.finish(item,!finished).catch(e=>notify(e.message))},
     ...(offlineTitles.supported()?[offline?{label:'Remove offline download',action:()=>offlineTitles.remove(item.id).catch(e=>notify(e.message))}:
       {label:'Download for offline use',action:()=>{offlineTitles.download(item);offlineTitles.manager()}}]:[])]},
   {items:[{label:'Stop and close',danger:true,action:stop}]}
 ],{label:'Player options'})
}
document.addEventListener('bookmarksChanged',()=>{
 if(active){if(!audioPanel.contains(document.activeElement)||!audioPanel.querySelector('textarea'))drawAudioPanel()}
});
by('chapterButton').onclick=()=>showAudioPanel('chapters',by('chapterButton'));
by('playerBookmarks').onclick=()=>showAudioPanel('bookmarks',by('playerBookmarks'));
by('chapterSheetClose').onclick=hideAudioPanel;
by('playerMore').onclick=playerMenu;
function useAudioEdition(value){
 if(!fileTimeline)return;
 const {offsets,length}=fileTimeline;
 const valid=value?.duration===length&&Array.isArray(value.cuts)&&value.cuts.length>1;
 const cuts=valid?value.cuts.map(cut=>{
   const file=Math.max(0,offsets.findLastIndex(offset=>offset<=cut.at));
   return {...cut,file,offset:cut.at-offsets[file]}
 }):fileTimeline.cuts;
 if(valid&&cuts[0].at>0)cuts.unshift({file:0,offset:0,at:0,title:'Opening'});
 timeline={offsets,length,cuts};chapterSource=valid?value.source:'File chapters';
 by('trackSelect').replaceChildren(...cuts.map((c,i)=>new Option(chapterTitle(c.title,i),i)));
 by('chapterButton').hidden=false;
 audio.ontimeupdate();drawAudioPanel()
}
async function inspectAudio(item){
 timeline=fileTimeline=null;chapterSource='Individual tracks';hideAudioPanel();
 const tracks=by('trackSelect');
 tracks.replaceChildren(...item.files.map((f,i)=>new Option('Part '+(i+1),i)));by('chapterButton').hidden=false;
 try{
   const r=await offlineTitles.asset(item,'/timeline/'+item.id);if(!r.ok)return;
   const {tracks:parts}=await r.json();if(active!==item)return;
   if(!parts.length||parts.some(p=>!p)){by('playerStatus').textContent='Using individual tracks';return}
   const cuts=[],offsets=[];let length=0,embedded=false;
   parts.forEach((p,file)=>{
     offsets.push(length);embedded||=p.chapters.length>1;
     for(const c of p.chapters)cuts.push({file,offset:c.start,at:length+c.start,title:c.title});
     length+=p.duration
   });
   if(!length||!cuts.length)return;
   fileTimeline={length,cuts,offsets};
   const stored=audioEditions.read(item);useAudioEdition(stored);
   if(!stored&&!embedded){
     const value=await audioEditions.automatic(item,length);
     if(active===item&&value&&chapterSource==='File chapters'&&audioPanel.hidden)useAudioEdition(value)
   }
 }catch{}
}
function jumpTo(t){
 if(!timeline){if(audio.readyState)audio.currentTime=Math.max(0,Math.min(audio.duration,t));return}
 t=Math.max(0,Math.min(t,timeline.length-.01));
 const file=timeline.offsets.findLastIndex(x=>x<=t),offset=t-timeline.offsets[file];
 if(file===track)audio.currentTime=offset;else startTrack(active,file,offset,!audio.paused)
}
function changeChapter(i){
 if(!timeline)return startTrack(active,i);
 const cut=timeline.cuts[i];if(cut)jumpTo(cut.at)
}
function seek(delta){if(active)jumpTo((timeline?.offsets[track]||0)+audio.currentTime+delta)}
function showPosition(t,total){
 const index=timeline?Math.max(0,timeline.cuts.findLastIndex(c=>c.at<=t)):track,part=section(index);
 const inside=Math.max(0,Math.min(part.length,t-part.start)),count=by('trackSelect').length;
 paintTimeline(t,total,part);
 by('chapterName').textContent=by('trackSelect').options[index]?.textContent||'';
 const rate=Math.max(.5,audio.playbackRate||1);
 by('miniChapter').textContent=by('chapterName').textContent+' · −'+clock((total-t)/rate);
 by('trackTime').textContent=clock(t);
 by('trackLeft').textContent='−'+clock((total-t)/rate);
 by('bookLeft').textContent=timeline&&count>1?clock((part.length-inside)/rate)+' left in chapter':''
}
audio.ontimeupdate=()=>{
 if(!active||!Number.isFinite(audio.duration))return;
 sampleAudio();
 const t=(timeline?.offsets[track]||0)+audio.currentTime,max=timeline?.length||audio.duration;
 const index=timeline?timeline.cuts.findLastIndex(c=>c.at<=t):track;
 if(by('sleepTimer').value==='-1'&&!deadline&&timeline&&previousChapter>=0&&index>previousChapter&&!audio.seeking&&!audio.paused)endSleep();
 if(!audio.seeking)previousChapter=index;
 by('trackSelect').value=String(index);
 if(!audioPanel.hidden&&activeTab==='chapters')for(const [i,row] of [...audioList.querySelectorAll('.audioChapterRow')].entries())row.setAttribute('aria-current',String(i===index));
 by('previousTrack').disabled=index<=0;by('nextTrack').disabled=index>=by('trackSelect').length-1;
 by('miniPrevious').disabled=by('previousTrack').disabled;by('miniNext').disabled=by('nextTrack').disabled;
 // While a finger is on the bar, it shows where letting go will land.
 showPosition(scrubbing??t,max);
 if(Date.now()-lastSaved>3000){rememberAudio();lastSaved=Date.now()}
};
audio.onplaying=()=>{
 sampleAudio();retries=0;lastTick=Date.now();syncAudio();by('playerStatus').textContent='';
 if(window.prefs?.skipSilence)enableSilenceDetection();
 if(defaultSleepHandled||!active)return;
 defaultSleepHandled=true;
 const hours=new Date().getHours(),minutes=window.prefs?.sleep;
 if((hours>=22||hours<5)&&Number(minutes)>0&&by('sleepTimer').value==='0'){
   by('sleepTimer').value=by('miniSleep').value=minutes;setTimer()
 }
};
audio.onpause=()=>{
 if(!audio.seeking)sampleAudio(true);
 resetCoverage();
 if(active&&audio.readyState)record(active,Math.max(0,Math.min(5,(Date.now()-lastTick)/1000)));
 lastTick=Date.now();syncAudio();rememberAudio()
};
audio.addEventListener('seeking',()=>{resetCoverage();previousChapter=-1});
audio.onended=()=>{
 if(!active)return;
 sampleAudio(true);resetCoverage();
 const item=active,last=!item.files[track+1],chapterSleep=by('sleepTimer').value==='-1';
 if(last){
   save(item,track,audio.currentTime,{done:1,left:0,fileDone:true});
   if(completion.listened(item,timeline?.length||0))savedBooks.finish(item).catch(e=>notify(e.message));
   by('playerStatus').textContent='End of audiobook';
   offerNext(item,by('playerStatus'),by('albumArt'),()=>active===item)
 }
 if(chapterSleep){sleepEndedTrack=true;endSleep();return}
 if(!last)startTrack(item,track+1)
};
// Phones only let sound start from a tap, so claim the player while the stream is still being prepared.
window.primeAudio=()=>{
 if(active)return;
 audio.src='data:audio/wav;base64,UklGRiQAAABXQVZFZm10IBAAAAABAAEAQB8AAEAfAAABAAgAZGF0YQAAAAA=';
 audio.play().catch(()=>{})
};
// A stream can drop for a moment, so try again from the same place before giving up.
let retries=0,retryTimer;
audio.onerror=()=>{
 if(!active)return;
 if(!active.stream){by('playerStatus').textContent='Audio unavailable. Check your session or file format.';return}
 if(retries>=2){by('playerStatus').textContent='Stream interrupted. If parts are missing, a repaired copy downloads · see Activity.';return}
 const item=active,index=track,last=saved(item),at=audio.currentTime||(last.file===index&&last.value)||0;
 by('playerStatus').textContent='Reconnecting …';
 clearTimeout(retryTimer);
 retryTimer=setTimeout(()=>{if(active===item&&track===index&&audio.error)startTrack(item,index,at,true)},1500*++retries)
};
// A repaired title has real files under the same addresses; continue where it stopped.
window.reloadTitle=folder=>{
 if(active?.folder!==folder)return;
 const playing=!audio.paused||!!audio.error,at=saved(active).value||0;
 active.stream=false;timeline=null;inspectAudio(active);
 startTrack(active,track,at,playing)
};
by('toggleAudio').onclick=by('miniToggle').onclick=toggle;
by('miniStop').onclick=by('playerStop').onclick=stop;
by('trackSelect').onchange=e=>changeChapter(Number(e.target.value));
by('trackPosition').oninput=by('miniPosition').oninput=e=>{
 if(!active)return;
 scrubbing=+e.target.value;
 showPosition(scrubbing,timeline?.length||audio.duration||1)
};
// Jump once on release: dragging across a long book must not load every file on the way.
function release(){
 if(scrubbing===null)return;
 const t=scrubbing;scrubbing=null;jumpTo(t)
}
for(const id of ['trackPosition','miniPosition'])for(const name of ['change','pointerup','pointercancel','blur'])by(id).addEventListener(name,release);
addEventListener('resize',()=>{if(active)audio.ontimeupdate()});
by('listenRate').onchange=by('miniRate').onchange=e=>{
 by('listenRate').value=by('miniRate').value=e.target.value;resetSilence();audio.playbackRate=Number(e.target.value);
 if(active){profilePrefs.title(active,{speed:Number(e.target.value)});audio.ontimeupdate()}
};
by('sleepTimer').onchange=by('miniSleep').onchange=e=>{by('sleepTimer').value=by('miniSleep').value=e.target.value;setTimer()};
let desiredVolume=1;
function setVolume(value){
 desiredVolume=value;audio.volume=sleepFade?value*Math.max(0,1-sleepFade/12):value;
 for(const el of document.querySelectorAll('.volumeSlider'))slider(el,value,1);
 try{localStorage.setItem('aio.volume',value)}catch{}
}
// iOS ignores page volume (hardware buttons only), so the sliders are hidden there.
audio.volume=.5;
if(audio.volume===.5){
 const stored=parseFloat(localStorage.getItem('aio.volume'));
 for(const el of document.querySelectorAll('.volumeSlider'))el.oninput=()=>setVolume(Number(el.value));
 for(const el of document.querySelectorAll('.volumeSlider'))el.max=1;
 setVolume(stored>=0&&stored<=1?stored:1)
}else for(const el of document.querySelectorAll('.volume'))el.hidden=true;
by('previousTrack').onclick=by('miniPrevious').onclick=()=>changeChapter(+by('trackSelect').value-1);
by('nextTrack').onclick=by('miniNext').onclick=()=>changeChapter(+by('trackSelect').value+1);
const skip=()=>Number(window.prefs?.skip)||15;
by('back15').onclick=by('miniBack').onclick=()=>seek(-skip());by('forward15').onclick=by('miniForward').onclick=()=>seek(skip());
addEventListener('keydown',e=>{
 if(!active||reader.open||e.defaultPrevented||e.ctrlKey||e.metaKey||e.altKey||shortcutBlocked(e))return;
 if(e.key===' '){e.preventDefault();toggle()}
 else if(e.key==='j'||e.key==='J'){e.preventDefault();seek(-skip())}
 else if(e.key==='l'||e.key==='L'){e.preventDefault();seek(skip())}
});
// Accelerate sustained quiet audio and restore the chosen speed at the first audible sample.
const silenceControl=by('skipSilence');
let audioContext,analyser,samples,quietSince=0,accelerated=false,silenceTimer=0;
function resetSilence(){
 quietSince=0;
 if(accelerated){audio.playbackRate=Number(by('listenRate').value)||1;accelerated=false}
}
function checkSilence(){
 if(audio.paused||audio.seeking||audio.readyState<3||audioContext?.state!=='running'){
   resetSilence();return
 }
 analyser.getFloatTimeDomainData(samples);
 const peak=samples.reduce((max,sample)=>Math.max(max,Math.abs(sample)),0);
 if(peak>.008){resetSilence();return}
 quietSince ||= performance.now();
 if(!accelerated&&performance.now()-quietSince>=220){
   audio.playbackRate=Math.max(3,Number(by('listenRate').value)||1);accelerated=true
 }
}
function stopSilenceDetection(){
 clearInterval(silenceTimer);silenceTimer=0;resetSilence()
}
function enableSilenceDetection(){
 const Context=window.AudioContext||window.webkitAudioContext;
 if(!Context||!audio.src||new URL(audio.src).origin!==location.origin)return;
 try{
   if(!audioContext){
     audioContext=new Context();
     analyser=audioContext.createAnalyser();
     analyser.fftSize=2048;samples=new Float32Array(analyser.fftSize);
     audioContext.createMediaElementSource(audio).connect(analyser).connect(audioContext.destination)
   }
   audioContext.resume().catch(()=>{});
   silenceTimer ||= setInterval(checkSilence,50)
 }catch{}
}
silenceControl.disabled=!(window.AudioContext||window.webkitAudioContext);
silenceControl.onchange=()=>window.setSkipSilence(silenceControl.checked);
audio.addEventListener('pause',stopSilenceDetection);
for(const event of ['seeking','emptied'])audio.addEventListener(event,resetSilence);
let speedPref='',pausedAt=0;
window.applyPlayerPrefs=()=>{
 for(const [id,symbol,label] of [['back15','rewind','Back '],['miniBack','rewind','Back '],['forward15','forward','Forward '],['miniForward','forward','Forward ']]){
   icon(by(id),symbol);by(id).setAttribute('aria-label',label+skip()+' seconds')
 }
 silenceControl.checked=!!window.prefs.skipSilence;
 if(silenceControl.checked&&!audio.paused)enableSilenceDetection();
 if(!silenceControl.checked)stopSilenceDetection();
 keepReaderAwake();
 // Only a changed preference replaces the speed picked in the player.
 if(window.prefs.speed!==speedPref){resetSilence();speedPref=window.prefs.speed;if(active)applyRate(active);else{by('listenRate').value=by('miniRate').value=speedPref;audio.playbackRate=Number(speedPref)}}
};
audio.addEventListener('pause',()=>pausedAt=Date.now());
audio.addEventListener('play',()=>{
 if(active&&pausedAt&&Date.now()-pausedAt>=10000)catchUp();
 const back=Number(window.prefs?.rewind)||0;
 if(back&&pausedAt&&Date.now()-pausedAt>=30000)seek(-back);
 pausedAt=0
});
function miniPanel(open){
 by('miniPanel').hidden=!open;by('miniMore').setAttribute('aria-expanded',String(open))
}
by('miniMore').onclick=()=>miniPanel(by('miniPanel').hidden);
for(const button of by('miniPanel').querySelectorAll('[data-press]'))button.onclick=()=>by(button.dataset.press).click();
document.addEventListener('pointerdown',e=>{if(!mini.contains(e.target))miniPanel(false)});
// Other fixed elements make room for the mini player, whatever its height.
new ResizeObserver(()=>document.body.style.setProperty('--mini',mini.offsetHeight+'px')).observe(mini);
by('expandAudio').onclick=()=>{mini.hidden=true;show(player)};
player.onclose=()=>{
 if(!library.hidden)drawLibrary();dashboard();
 if(!active)return;

 if(by('activityDialog').open)by('activityDialog').close();
 mini.hidden=false;animate(mini,[{opacity:0,translate:'0 14px'},{opacity:1,translate:'0 0'}])
};
if('mediaSession' in navigator){
 for(const [key,fn] of Object.entries({play,pause:()=>audio.pause(),nexttrack:by('nextTrack').onclick,
   previoustrack:by('previousTrack').onclick,seekbackward:()=>seek(-skip()),seekforward:()=>seek(skip()),
   seekto:e=>{if(active&&Number.isFinite(e.seekTime))audio.currentTime=e.seekTime}})){
   try{navigator.mediaSession.setActionHandler(key,fn)}catch{}
 }
}

// Around the page it is dark unless the reader chose the page colour.
const look=(kind,tone)=>kind==='ebook'&&window.prefs?.readerSurround==='paper'?tone:'art';
const paper=by('paper'),position=by('pageSlider'),status=by('readerStatus');
let reading,part,page,total,data,revision=0;
const rtl=()=>by('readDirection').value==='rtl';
function controls(){
 const backwards=rtl();
 for(const [id,delta] of [['pageLeft',backwards?1:-1],['pageRight',backwards?-1:1]]){
   const b=by(id);
   b.disabled=!canTurn(delta);
   b.setAttribute('aria-label',delta>0?'Next page':'Previous page');
   b.onclick=()=>turnPage(delta>0?1:-1)
 }
 position.dir='ltr';position.disabled=!data;
 slider(position,page+1,total);position.style.setProperty('--played',(total>1?100*page/(total-1):0)+'%');
 position.setAttribute('aria-valuetext',data?'Page '+(page+1)+(data.spread.length>1?'–'+(page+2):'')+' of '+total:'');
 by('pageCount').textContent=data?(page+1)+(data.spread.length>1?'–'+(page+2):'')+' / '+total:'—'
}
let wakeLock,wakePending=false;
async function keepReaderAwake(){
 const wanted=()=>reader.open&&!document.hidden&&window.prefs?.awake!==false;
 if(!navigator.wakeLock)return;
 if(!wanted()){const lock=wakeLock;wakeLock=null;await lock?.release().catch(()=>{});return}
 if(wakePending||wakeLock&&!wakeLock.released)return;
 wakePending=true;
 try{
   const lock=await navigator.wakeLock.request('screen');
   if(wanted())wakeLock=lock;else await lock.release()
 }catch{}finally{wakePending=false}
}
document.addEventListener('visibilitychange',keepReaderAwake);
async function openReader(item,origin){
 const start=saved(item),index=resumeFile(item,start);
 const opening=++revision;
 reader.classList.remove('focusMode');
 by('miniReader').hidden=true;cancelTurn();cache.clear();clearPageCache();reading=item;part=index;page=total=0;data=null;controls();
 by('readTitle').textContent=item.title;tintFrom(reader,item.cover);
 by('readFiles').replaceChildren(...item.files.map((file,i)=>new Option(file.name,i)));
 by('readFiles').value=String(index);
 by('readSettings').hidden=true;by('readOptions').setAttribute('aria-expanded','false');
 applyReaderSettings(item);readerExtras.configure(item);
 paper.replaceChildren();resetZoom();show(reader,origin);keepReaderAwake();
 status.textContent='Loading …';
 by('textSizeRow').hidden=!reflowable();measure();
 // Ask for the latest position before showing a page, so an old one is never written back.
 await within(pull(item.id),2500);
 if(opening!==revision||reading!==item)return;
 const mark=saved(item),file=resumeFile(item,mark);
 if(file!==part){part=file;by('readFiles').value=String(file);measure()}
 try{
   const count=(await prepare(0)).result.count;
   if(reading===item&&opening===revision)loadPage(resumePage(item,mark,file,count))
 }catch{if(reading===item&&opening===revision)loadPage(0)}
}
function applyReaderSettings(item,remote=false){
 const settings=profilePrefs.reader(item.kind);
 for(const [id,[field,map]] of Object.entries(profilePrefs.fields)){
   const select=by(id),value=Object.keys(map).find(key=>map[key]===settings[field])||select.options[0].value;
   const before=select.value;select.value=value;
   select.oninput=()=>profilePrefs.set('reader.'+item.kind,{...profilePrefs.reader(item.kind),[field]:map[select.value]});
   if(remote&&before!==value)select.dispatchEvent(new Event('change'))
 }
 const size=by('textSize'),legacy=Number(localStorage.getItem('aio.reader.'+window.activeProfileKey+'.'+item.kind+'.textSize'));
 size.value=String(profilePrefs.title(item).font||([14,17,20,24].includes(legacy)?legacy:0)||({small:14,medium:17,large:20})[window.prefs?.textSize]||17);
 size.oninput=()=>profilePrefs.title(item,{font:Number(size.value)});
 paper.style.setProperty('--reading-font',size.value+'px');
 paper.dataset.zoom=by('readZoom').value;paper.dataset.tone=by('paperTone').value;
 reader.dataset.look=look(item.kind,by('paperTone').value);
 syncSettings();if(remote)readerExtras.configure(item)
}
const cachedReader=()=>reading&&offlineTitles.has(reading.id)&&(!navigator.onLine||offlineTitles.locked());
const reflowable=()=>['epub','mobi','fb2'].includes(reading?.files[part]?.ext);
const coarse=matchMedia('(pointer:coarse)').matches;
let screenFit={w:0,layout:''};
// Ask the server for pages that match this screen's pixels, so that text stays sharp.
function measure(){
 if(cachedReader()){screenFit={w:1000,layout:offlineTitles.layoutFor(reading.files[part])};return}
 const box=by('paperView'),columns=by('spread').value==='1'?1:2,dpr=Math.min(3,window.devicePixelRatio||1);
 const width=(box.clientWidth||innerWidth)/columns,height=box.clientHeight||innerHeight-130;
 const text=reflowable(),page=Math.round(Math.max(280,Math.min(width,Math.max(340,height*.7))));
 const shown=text?page:by('readZoom').value==='fit'?Math.min(width,height*.8):width*(by('readZoom').value==='large'?1.65:1);
 screenFit={w:Math.round(Math.min(2800,Math.max(800,shown*dpr))),
   layout:text?page+'x'+Math.round(Math.max(400,Math.min(1400,height)))+'x'+by('textSize').value:''}
}
// A new layout changes the page numbers, so the place is kept as a fraction of the file.
async function relayout(){
 if(!reading||!data)return;
 const before=screenFit.w+screenFit.layout;measure();
 if(before===screenFit.w+screenFit.layout)return;
 const inside=total?page/total:0,run=++revision;
 cancelTurn();cache.clear();clearPageCache();++prerendering;
 try{
   const count=(await prepare(0)).result.count;
   if(run===revision){data=null;paper.replaceChildren();loadPage(Math.min(count-1,Math.round(inside*count)))}
 }catch{if(run===revision)status.textContent='Page unavailable.'}
}
function pageUrl(n,width=screenFit.w){
 if(cachedReader())return offlineTitles.pagePath(reading,part,n);
 const query=new URLSearchParams({inline:'1',w:width});
 if(screenFit.layout)query.set('layout',screenFit.layout);
 return '/reader/'+reading.id+'/'+part+'/'+n+'?'+query
}
async function getPage(url){
 const item=reading,response=item?await offlineTitles.asset(item,url):await fetch(url);
 if(response.status===401){offlineTitles.lock();throw Error('Sign in again.')}
 if(!response.ok)throw Error('Unable to read this page.');
 return response.json()
}
const cache=new Map(),raw=new Map();
let rawBytes=0,prerendering=0;
// Phones run out of memory long before a desktop does.
const RAW_LIMIT=coarse?90e6:350e6,RAW_ENTRIES=256;
function clearPageCache(){
 raw.clear();rawBytes=0
}
function fetchPage(n){
 const url=pageUrl(n),cached=raw.get(url);
 if(cached){
   raw.delete(url);raw.set(url,cached);return cached.promise
 }
 const entry={bytes:0,promise:null};
 entry.promise=getPage(url).then(result=>{
   if(raw.get(url)===entry){
     entry.bytes=2*((result.image||'').length+(result.text||'').length);
     rawBytes+=entry.bytes;
     while(raw.size>1&&(raw.size>RAW_ENTRIES||rawBytes>RAW_LIMIT)){
       const oldest=raw.keys().next().value;
       rawBytes-=raw.get(oldest).bytes;raw.delete(oldest)
     }
   }
   return result
 }).catch(error=>{if(raw.get(url)===entry)raw.delete(url);throw error});
 raw.set(url,entry);return entry.promise
}
// Render the whole file in the background, one page at a time, nearest pages first.
async function prerender(){
 const run=++prerendering,item=reading,file=part;
 if(by('preload').value!=='on')return;
 const order=[];
 for(let i=page;i<total;i++)order.push(i);
 for(let i=page-1;i>=0;i--)order.push(i);
 for(const n of order){
   if(run!==prerendering||reading!==item||part!==file||rawBytes>=RAW_LIMIT||raw.size>=RAW_ENTRIES)return;
   try{await fetchPage(n)}catch{return}
 }
}
const paired=()=>by('spread').value!=='1';
function firstPage(n){
 if(!paired())return n;
 return by('spread').value==='cover'?Math.max(0,n-(n+1)%2):n-n%2
}
function widthAt(n){return paired()&&(n!==0||by('spread').value!=='cover')?2:1}
function prepare(n){
 const url=pageUrl(n);
 if(cache.has(url))return cache.get(url);
 const task=fetchPage(n).then(async source=>{
   const result={...source};
   let node;
   if(result.image){
     node=new Image();node.alt=(result.text||'').trim()||('Page '+(n+1));node.draggable=false;node.src=result.image;await node.decode();delete result.image;result.scanned=true
   }else node=text('article',result.text);
   node.dataset.page=String(n);
   return {node,result,n}
 }).catch(e=>{if(cache.get(url)===task)cache.delete(url);throw e});
 cache.set(url,task);return task
}
let turn=null,turning=false,turnRun=0;
function cancelTurn(){++turnRun;turn?.remove();turn=null;turning=false}
const curl=()=>by('turn').value==='flip'&&paper.dataset.zoom==='fit'&&motionOK();
const target=delta=>delta>0?page+widthAt(page):firstPage(Math.max(0,page-1));
const canTurn=delta=>data&&(delta>0?page+widthAt(page)<total||part<reading.files.length-1:page>0||part>0);
async function spreadAt(n){
 const spread=[await prepare(n)];
 if(widthAt(n)===2&&n+1<spread[0].result.count)spread.push(await prepare(n+1));
 const nodes=spread.map(v=>v.node);
 return rtl()?nodes.reverse():nodes
}
async function startTurn(delta,clientY){
 const run=++turnRun,next=await spreadAt(target(delta));
 if(run!==turnRun||!data)return null;
 turn?.remove();
 const side=(delta>0)!==rtl()?'right':'left',pairedTurn=paper.childElementCount===2&&next.length===2;
 // A single page is always bound on the reading start edge; going back unfolds it from there.
 const leaf=pairedTurn?side:rtl()?'left':'right';
 turn=PageTurn.create(paper,{old:[...paper.children],next,side:leaf,unfold:!pairedTurn&&delta<0});
 turn.grab(clientY??paper.getBoundingClientRect().bottom-paper.clientHeight*.2);turn.rest();
 return turn
}
async function endTurn(delta,complete){
 const active=turn;if(!active)return;
 turning=true;
 const n=target(delta);
 await active.settle(complete);
 if(turn!==active)return;
 if(complete)await loadPage(n,true,true);
 cancelTurn()
}
async function turnPage(delta,clientY){
 if(turning||!canTurn(delta))return;
 if(delta>0&&target(delta)>=total)return adjacentFile(1);
 if(delta<0&&page===0)return adjacentFile(-1);
 if(!curl())return loadPage(target(delta),false,true);
 turning=true;
 try{if(await startTurn(delta,clientY))await endTurn(delta,true);else turning=false}
 catch{cancelTurn();loadPage(target(delta),false,true)}
}
async function adjacentFile(delta){
 const file=part+delta;if(!reading.files[file])return;
 return window.readerView.go(file,delta>0?0:count=>count-1,true)
}
async function loadPage(n,turned=false,turnAction=false){
 n=firstPage(n);
 const samePage=data&&page===n&&data.file===part;
 const rev=++revision,forward=n>=page;
 if(!turned)cancelTurn();
 const loading=setTimeout(()=>{if(rev===revision)status.textContent='Loading page …'},180);
 try{
   const first=await prepare(n);if(rev!==revision)return;
   const count=first.result.count,spread=[first];
   if(widthAt(n)===2&&n+1<count)spread.push(await prepare(n+1));
   if(rev!==revision)return;
   const fresh=data?.file!==part;
   paper.querySelector('.turnStage')?.remove();
   const previousPage=page,viewed=spread.filter(p=>!samePage||!data.spread.some(old=>old.n===p.n));
   total=count;page=n;data={spread,file:part};controls();
   by('chapterCoverPage').hidden=!reading.chapter||!navigator.onLine||offlineTitles.locked();// Showing where one left off is not progress; only moving on from there is.
   if(!fresh||!saved(reading).at){
     const done=(part+Math.min(total,page+spread.length)/total)/reading.files.length;
     if(!reading.chapter||!chapterRead(reading))save(reading,part,page,{
       done:reading.chapter?Math.min(done,.999):done,fileDone:!reading.chapter&&page+spread.length>=total*(reading.kind==='manga'?1:FILE_END),count:total
     });
   }
   lastRead=Date.now();record(reading,0,viewed.length);
   const item=reading,arrived=turnAction&&(fresh||n>previousPage)&&n+spread.length>=count&&part===item.files.length-1;
   completion.reading(item,part,n,count,spread.length);
   if(arrived||item.chapter&&count===1&&item.files.length===1&&!chapterRead(item))verifyReadCompletion(item,part,rev);

   paper.classList.toggle('paired',spread.length===2);
   const nodes=spread.map(v=>v.node);if(rtl())nodes.reverse();
   for(const node of nodes)node.style.visibility='';
   const ghost=!turned&&!fresh&&!samePage&&by('turn').value==='fade'&&motionOK()?PageTurn.ghost(paper):null;
   resetZoom();paper.replaceChildren(...nodes);by('paperView').scrollTo(0,0);
   if(ghost){
     paper.append(ghost);
     const fade=animate(ghost,[{opacity:1},{opacity:0}],260);
     if(fade)fade.finished.catch(()=>{}).then(()=>ghost.remove());else ghost.remove()
   }
   status.textContent='';document.dispatchEvent(new Event('readerPage'));
   // Keep the neighbouring spreads decoded so a turn starts without delay.
   const nearby=[];
   const reach=coarse?2:4;
   for(let i=n-reach;i<n+spread.length+reach;i++)if(i>=0&&i<count)nearby.push(i);
   const keep=new Set(nearby.map(pageUrl));
   for(const key of cache.keys())if(!keep.has(key))cache.delete(key);
   if(by('preload').value==='on')for(const i of nearby.sort((a,b)=>Math.abs(a-n-(forward?1:-1))-Math.abs(b-n-(forward?1:-1))))prepare(i).catch(()=>{});
   if(fresh||!samePage)prerender();
 }catch(e){
   if(rev!==revision)return;
   if(n>0&&!paper.childElementCount)return loadPage(0);
   status.textContent='Page unavailable. ';
   const link=text('a','Download file');link.href=reading.files[part].url;link.download=reading.files[part].name;status.append(link)
 }finally{clearTimeout(loading)}
}
by('chapterCoverPage').onclick=async()=>{
 const item=reading;
 if(!item?.chapter)return;
 try{
   await api('/library/'+item.id+'/chapter-cover',{file:part,page});
   coverVersions.set(item.id,Date.now());await window.refreshLibraryFromJobs?.();notify('Chapter cover updated.','Artwork')
 }catch(error){notify(error.message)}
};
async function verifyReadCompletion(item,file,run){
 const account=by('user').textContent;
 const counts=await Promise.all(item.files.map(async (entry,i)=>{
   if(i===file)return total;
   const query=new URLSearchParams({inline:'1',w:screenFit.w});
   if(['epub','mobi','fb2'].includes(entry.ext)){
     const width=Math.max(280,Math.min(innerWidth,480)),height=Math.max(400,Math.min(1400,by('paperView').clientHeight||720));
     query.set('layout',screenFit.layout||width+'x'+height+'x'+by('textSize').value)
   }
   const url=cachedReader()?offlineTitles.pagePath(item,i,0):'/reader/'+item.id+'/'+i+'/0?'+query;
   try{const response=await offlineTitles.asset(item,url);return response.ok?(await response.json()).count:0}catch{return 0}
 }));
 if(account!==by('user').textContent||counts.some(n=>!n)||!completion.readEnough(item,counts))return;
 if(item.chapter){
   if(run!==revision||item!==reading)return;
   const record={file,value:page,count:counts[file],done:1,fileDone:true,at:Date.now()};
   store(item,record);send(item.id,record);redraw();
   return
 }
 await savedBooks.finish(item).catch(e=>notify(e.message));
 if(run!==revision||item!==reading)return;
 offerNext(item,status,paper,()=>run===revision&&item===reading)
}
function offerNext(item,root,cover,stillHere){
 const add=(book,local)=>{
   if(!book||!stillHere())return;
   const b=text('button','Up next · '+book.title,'btn');
   b.onclick=()=>local?openItem(book,cover):openDetail(book,cover.getBoundingClientRect());root.append(' ',b)
 };
 const next=libraryFeatures.next(item,collection);
 if(next)add(next,true);else libraryFeatures.catalogNext(item).then(book=>add(book,false))
}
// What the reader tools need to know and do.
async function searchReaderLocally(query,signal){
 const item=reading,file=part,size=total,config=screenFit,offline=cachedReader(),hits=[],needle=query.toLocaleLowerCase();
 const layouts=new URLSearchParams();if(config.layout)layouts.set('layout',config.layout);
 for(let n=0;n<size&&hits.length<60;n++){
   if(signal.aborted||item!==reading||file!==part)break;
   const cached=raw.get(pageUrl(n))?.promise;
   const url=offline?offlineTitles.pagePath(item,file,n):'/reader/'+item.id+'/'+file+'/'+n+'?'+layouts;
   const result=await (cached||offlineTitles.asset(item,url,{signal}).then(response=>response.ok?response.json():null));
   const pageText=result?.text?.replace(/\s+/g,' ')||'',match=pageText.toLocaleLowerCase().indexOf(needle);
   if(match<0)continue;
   const end=match+query.length;
   hits.push({page:n,before:pageText.slice(Math.max(0,match-60),match),match:pageText.slice(match,end),after:pageText.slice(end,end+82)})
 }
 return {hits,more:hits.length===60}
}
window.readerView={
 get item(){return reading},get file(){return part},get page(){return page},get total(){return data?total:0},
 get shown(){return data?.spread.length||1},get layout(){return screenFit.layout},get width(){return screenFit.w},get rtl(){return rtl()},
 nodes:()=>[...paper.children].filter(n=>n.matches('img,article')),
 searchLocal:searchReaderLocally,
 thumbnail:async(n)=>{const page=await prepare(n);return page.node.cloneNode(true)},
 // Lets go of a swipe or tap that became a long press.
 release(){drag=null;pan=null;pinch=null;lastTap=null;clearTimeout(tapTimer);cancelTurn()},
 images:()=>[...paper.children].filter(n=>n.tagName==='IMG'),
 canTurn:delta=>!!canTurn(delta),turn:turnPage,
 library:()=>collection,done:item=>Math.max(0,Math.min(1,saved(item).done||0)),
 // `to` is a page, or a function that finds it once the number of pages is known.
 async go(file,to,turned=false){
   const item=reading;
   if(!item?.files[file])return;
   if(file!==part){cancelTurn();part=file;by('readFiles').value=String(file);paper.replaceChildren();data=null;controls();by('textSizeRow').hidden=!reflowable();measure()}
   try{
     const n=typeof to==='function'?to(data?total:(await prepare(0)).result.count):to;
     if(reading===item&&part===file)await loadPage(n,false,turned)
   }catch{status.textContent='Page unavailable.'}
 },
 async openAt(item,done){
   if(reader.open)reader.close();
   if(player.open)player.close();
   if(active)stop();
   const record={done,at:Date.now()};store(item,record);send(item.id,record);openItem(item)
 }
};
by('spread').onchange=()=>{const old=screenFit.w+screenFit.layout;measure();if(old===screenFit.w+screenFit.layout)loadPage(page);else{screenFit={w:0,layout:''};relayout()}};
by('readDirection').onchange=()=>loadPage(page);
by('textSize').addEventListener('change',()=>{paper.style.setProperty('--reading-font',by('textSize').value+'px');relayout()});
by('preload').addEventListener('change',prerender);
by('paperTone').onchange=e=>{paper.dataset.tone=e.target.value;if(reading?.kind==='ebook')reader.dataset.look=look(reading.kind,e.target.value)};
by('readZoom').onchange=e=>{paper.dataset.zoom=e.target.value;resetZoom();relayout()};
// The sidebar shows the hidden selects as segmented controls and switches.
const settings=by('readSettings');
function setSettings(open){
 settings.hidden=!open;by('readOptions').setAttribute('aria-expanded',String(open));
 if(!open||!reading)return;
 const item=reading,download=by('readerDownloadActions');download.replaceChildren();by('panelSetting').hidden=item.kind==='ebook';
 if(offlineTitles.supported()){
   const cached=offlineTitles.has(item.id),button=text('button',cached?'Remove offline download':'Download for offline use','toolButton btn');
   button.onclick=()=>{if(cached)offlineTitles.remove(item.id).then(()=>setSettings(true)).catch(e=>notify(e.message));
     else{offlineTitles.download(item);offlineTitles.manager()}};
   download.append(button);
   if(cached&&reflowable())download.append(text('p','Offline pages use the layout saved to this device.','small'))
 }
 if(window.hasOtherFormat?.(item)){const other=text('button','Switch to the audiobook','toolButton btn');other.onclick=()=>switchFormat(item);download.append(other)}
 download.hidden=!download.children.length
}
function choose(select,value){
 select.value=value;
 for(const type of ['input','change'])select.dispatchEvent(new Event(type));
 syncSettings()
}
function syncSettings(){
 for(const row of settings.querySelectorAll('[data-kind]')){
   const select=row.querySelector('select');
   row.querySelector('.control')?.remove();
   if(row.dataset.kind==='switch'){
     const on=select.value===select.options[0].value,toggle=text('button','','control switch');
     toggle.type='button';toggle.setAttribute('role','switch');toggle.setAttribute('aria-checked',String(on));
     toggle.setAttribute('aria-label',select.getAttribute('aria-label'));
     toggle.onclick=()=>choose(select,select.options[on?1:0].value);
     row.append(toggle)
   }else{
     const group=text('div','','control segments '+row.dataset.kind);
     for(const option of select.options){
       const button=text('button',option.textContent);button.type='button';button.dataset.value=option.value;
       button.setAttribute('aria-pressed',String(option.value===select.value));
       button.onclick=()=>choose(select,option.value);
       group.append(button)
     }
     row.append(group)
   }
 }
}
by('readOptions').onclick=()=>{window.closeReadTools();setSettings(settings.hidden)};
by('readSettingsClose').onclick=by('readerSettingsHandle').onclick=()=>setSettings(false);
readerExtras.grab(by('readerSettingsHandle'),()=>setSettings(false));
paper.parentElement.addEventListener('pointerdown',e=>{if(window.closeReadTools()){e.stopImmediatePropagation();return}if(!settings.hidden){setSettings(false);e.stopImmediatePropagation()}},true);
reader.oncancel=e=>{e.preventDefault();if(!settings.hidden)setSettings(false);else if(!window.closeReadTools()&&!window.stopPanels())dismiss(reader)};
by('readFiles').onchange=e=>{cancelTurn();part=Number(e.target.value);paper.replaceChildren();data=null;controls();by('textSizeRow').hidden=!reflowable();measure();loadPage(0)};
position.oninput=()=>{slider(position,position.value,total);position.style.setProperty('--played',(total>1?100*(position.value-1)/(total-1):0)+'%');position.setAttribute('aria-valuetext','Page '+position.value+' of '+total);by('pageCount').textContent=position.value+' / '+total};
position.onchange=()=>loadPage(Number(position.value)-1);
reader.onkeydown=e=>{
 if(e.target.matches('select,input,textarea'))return;
 if(!e.ctrlKey&&!e.metaKey&&['+','=','-','0'].includes(e.key)){e.preventDefault();e.key==='0'?resetZoom():zoomBy(e.key==='-'?1/1.4:1.4);return}
 if(e.key==='ArrowRight'||e.key==='ArrowLeft'){e.preventDefault();by('page'+e.key.slice(5)).click()}
 if(shortcutBlocked(e)||e.ctrlKey||e.metaKey||e.altKey)return;
 if(e.key==='PageDown'||e.key===' '){e.preventDefault();turnPage(e.key===' '&&e.shiftKey?-1:1)}
 else if(e.key==='PageUp'){e.preventDefault();turnPage(-1)}
};
const stageView=by('paperView');
let drag=null;
stageView.onpointerdown=e=>{
 if(!e.isPrimary||e.button||!data||turning||e.target.closest('a'))return;
 drag={id:e.pointerId,x:e.clientX,y:e.clientY,lastX:e.clientX,time:e.timeStamp,speed:0,delta:0}
};
stageView.onpointermove=async e=>{
 const d=drag;
 if(!d||e.pointerId!==d.id)return;
 const dx=e.clientX-d.x,dy=e.clientY-d.y;
 d.speed=(e.clientX-d.lastX)/Math.max(1,e.timeStamp-d.time);d.lastX=e.clientX;d.time=e.timeStamp;d.now={dx,dy};
 if(paper.dataset.zoom!=='fit')return;
 if(!d.delta){
   if(Math.abs(dx)<8||Math.abs(dx)<Math.abs(dy))return;
   const delta=(dx<0)!==rtl()?1:-1;
   if(!canTurn(delta))return;
   d.delta=delta;d.sign=Math.sign(dx);stageView.setPointerCapture(d.id);
   if(curl()&&target(delta)<total&&(delta>0||page>0))d.ready=startTurn(delta,d.y).then(t=>{if(t&&drag===d)t.drag(d.now.dx,d.now.dy);return t}).catch(()=>null);
   return
 }
 if(turn&&d.ready)turn.drag(dx,dy)
};
stageView.onpointerup=stageView.onpointercancel=async e=>{
 const d=drag;
 if(!d||e.pointerId!==d.id)return;
 drag=null;
 const dx=e.clientX-d.x,cancelled=e.type==='pointercancel';
 if(d.delta){
   const flung=d.speed*d.sign>.35,back=d.speed*d.sign<-.2;
   if(d.ready){
     turning=true;
     if(!await d.ready||!turn){turning=false;return}
     turn.drag(dx,e.clientY-d.y);
     turning=false;
     endTurn(d.delta,!cancelled&&!back&&(flung||Math.abs(dx)>turn.width*.3))
   }else if(!cancelled&&!back&&(flung||Math.abs(dx)>48))turnPage(d.delta,e.clientY);
   return
 }
 if(cancelled||Math.hypot(dx,e.clientY-d.y)>8)return;
 if(window.getSelection()?.toString())return;
 const x=e.clientX/window.innerWidth;
 if(by('tapEdges').value==='yes'&&paper.dataset.zoom==='fit'&&!reader.classList.contains('focusMode')&&(x<.25||x>.75))
   return turnPage((x>.5)!==rtl()?1:-1,e.clientY);
 tap(e.clientX,e.clientY)
};
let lastTap=null,tapTimer=0;
function tap(x,y){
 const now=performance.now(),double=lastTap&&now-lastTap.at<300&&Math.hypot(x-lastTap.x,y-lastTap.y)<40;
 clearTimeout(tapTimer);
 if(double&&canZoom()){lastTap=null;zoom.s>1?resetZoom():zoomTo(2.5,x,y);return}
 lastTap={at:now,x,y};
 tapTimer=setTimeout(()=>{if(reader.open)reader.classList.toggle('focusMode')},canZoom()?300:0)
}

// Zoom: pinch or double tap on a phone; wheel with Ctrl, trackpad, buttons or +/- on a computer.
const zoom={s:1,x:0,y:0},fingers=new Map(),MAX_ZOOM=6;
let pinch=null,pan=null,sharpenTimer=0;
const canZoom=()=>paper.dataset.zoom==='fit'&&!!data&&!paper.querySelector('article');
function applyZoom(){
 zoom.x=Math.max(paper.clientWidth*(1-zoom.s),Math.min(0,zoom.x));
 zoom.y=Math.max(paper.clientHeight*(1-zoom.s),Math.min(0,zoom.y));
 paper.style.transform=zoom.s>1?'translate('+zoom.x+'px,'+zoom.y+'px) scale('+zoom.s+')':'';
 reader.classList.toggle('zoomed',zoom.s>1);
 by('zoomOut').disabled=zoom.s<=1
}
function resetZoom(){
 zoom.s=1;zoom.x=zoom.y=0;pinch=pan=null;clearTimeout(sharpenTimer);applyZoom()
}
// Keep the point under the fingers or the mouse where it is.
function zoomTo(scale,cx,cy){
 if(!canZoom())return;
 cancelTurn();
 const box=paper.getBoundingClientRect(),next=Math.max(1,Math.min(MAX_ZOOM,scale));
 const px=cx-(box.left-zoom.x),py=cy-(box.top-zoom.y);
 zoom.x=px-(px-zoom.x)*next/zoom.s;zoom.y=py-(py-zoom.y)*next/zoom.s;zoom.s=next<1.02?1:next;
 applyZoom();
 clearTimeout(sharpenTimer);sharpenTimer=setTimeout(sharpen,250)
}
function zoomBy(factor){
 const box=by('paperView').getBoundingClientRect();
 zoomTo(zoom.s*factor,box.left+box.width/2,box.top+box.height/2)
}
// Rendered pages are fetched again at the zoomed size; comic images already are the originals.
async function sharpen(){
 if(zoom.s<1.25||!data||cachedReader()||readerExtras.translated||reading.files[part].ext==='cbz')return;
 const width=Math.min(3200,Math.round(screenFit.w*zoom.s)),item=reading,file=part,shown=data;
 for(const {n,node} of shown.spread){
   if(node.tagName!=='IMG'||node.sharp>=width)continue;
   try{
     const image=new Image();image.src=(await getPage(pageUrl(n,width))).image;await image.decode();
     if(reading!==item||part!==file||data!==shown)return;
     node.src=image.src;node.sharp=width
   }catch{}
 }
}
const spreadOf=()=>{const [a,b]=[...fingers.values()];return {d:Math.hypot(a.x-b.x,a.y-b.y)||1,x:(a.x+b.x)/2,y:(a.y+b.y)/2}};
stageView.addEventListener('pointerdown',e=>{
 if(e.button||!canZoom()||e.target.closest('a'))return;
 if(e.isPrimary)fingers.clear();
 fingers.set(e.pointerId,{x:e.clientX,y:e.clientY});
 if(fingers.size===2){
   // The second finger turns a swipe into a pinch.
   drag=null;cancelTurn();clearTimeout(tapTimer);lastTap=null;pan=null;
   pinch={...spreadOf(),s:zoom.s};
 }else if(zoom.s>1&&fingers.size===1){
   pan={x:e.clientX,y:e.clientY,startX:e.clientX,startY:e.clientY,moved:false}
 }else return;
 try{stageView.setPointerCapture(e.pointerId)}catch{}
 e.stopImmediatePropagation()
},true);
stageView.addEventListener('pointermove',e=>{
 if(!fingers.has(e.pointerId))return;
 fingers.set(e.pointerId,{x:e.clientX,y:e.clientY});
 if(pinch&&fingers.size>=2){
   const now=spreadOf();
   zoom.x+=now.x-pinch.x;zoom.y+=now.y-pinch.y;pinch.x=now.x;pinch.y=now.y;
   zoomTo(pinch.s*now.d/pinch.d,now.x,now.y)
 }else if(pan){
   zoom.x+=e.clientX-pan.x;zoom.y+=e.clientY-pan.y;pan.x=e.clientX;pan.y=e.clientY;
   if(Math.hypot(e.clientX-pan.startX,e.clientY-pan.startY)>8)pan.moved=true;
   applyZoom()
 }else return;
 e.stopImmediatePropagation()
},true);
for(const name of ['pointerup','pointercancel'])stageView.addEventListener(name,e=>{
 if(!fingers.delete(e.pointerId)||!(pinch||pan))return;
 e.stopImmediatePropagation();
 if(pinch){
   pinch=null;
   // The remaining finger keeps panning without a jump.
   const [rest]=fingers.values();
   pan=rest?{x:rest.x,y:rest.y,startX:rest.x,startY:rest.y,moved:true}:null;
   return
 }
 if(!pan.moved&&name==='pointerup')tap(e.clientX,e.clientY);
 pan=null
},true);
stageView.addEventListener('wheel',e=>{
 if(!canZoom()||!(e.ctrlKey||zoom.s>1))return;
 e.preventDefault();
 if(e.ctrlKey)zoomTo(zoom.s*Math.exp(-Math.max(-50,Math.min(50,e.deltaY))*.01),e.clientX,e.clientY);
 else{zoom.x-=e.deltaX;zoom.y-=e.deltaY;applyZoom()}
},{passive:false});
// Safari would zoom the whole page instead.
for(const name of ['gesturestart','gesturechange'])reader.addEventListener(name,e=>e.preventDefault());
by('zoomIn').onclick=()=>zoomBy(1.4);by('zoomOut').onclick=()=>zoomBy(1/1.4);
new ResizeObserver(()=>{if(reader.open&&zoom.s>1)applyZoom()}).observe(stageView);
let resizeTimer=0;
window.addEventListener('resize',()=>{
 if(turn)cancelTurn();
 resetZoom();clearTimeout(resizeTimer);
 // Turning the phone needs a new layout; a collapsing address bar does not.
 const width=innerWidth;
 if(reader.open&&width!==measuredWidth){measuredWidth=width;resizeTimer=setTimeout(relayout,300)}
});
let measuredWidth=innerWidth;
reader.onclose=()=>{
 document.dispatchEvent(new Event('readerClosed'));
 keepReaderAwake();tick();flush();clearTimeout(tapTimer);fingers.clear();resetZoom();
 revision++;++prerendering;cancelTurn();cache.clear();clearPageCache();paper.replaceChildren();reader.classList.remove('focusMode');
 if(reading&&collection.length){
   const item=reading,b=by('backReader');
   b.replaceChildren(art(item),text('strong',item.title),text('small','Page '+(page+1)));
   paint(by('miniReader'),item);tintFrom(by('miniReader'),item.cover);by('miniReader').hidden=false;b.onclick=()=>openItem(item)
 }
 reading=data=null;if(!library.hidden)drawLibrary();dashboard()
};
by('dropReader').onclick=()=>by('miniReader').hidden=true;
window.addEventListener('pagehide',()=>{tick();rememberAudio();flush();window.stopSpeech?.()});
window.addEventListener('mediaLogout',()=>{
 ++loadId;++revision;++editId;++progressSession;stop();outbox.clear();reading=null;stats={};own={};remote={};dirty=new Set();by('miniReader').hidden=true;by('dashboard').replaceChildren();setCollection([]);
 for(const sheet of [reader,player,editor])if(sheet.open)sheet.close();
 by('libSearch').value=by('facet').value='';by('libFilters').firstElementChild.click()
});
const editor=by('editBook');
let editId=0;
async function edit(item){
 const rev=++editId,endpoint='/library/'+item.id+'/metadata',rows=by('fieldRows'),msg=by('editStatus'),editions=by('metaEdition');
 const fields={title:'Title',subtitle:'Subtitle',authors:'Authors',narrators:'Narrators',series:'Series',genres:'Genres',tags:'Tags',description:'Description',publisher:'Publisher',publishedYear:'Year',pages:'Page count',language:'Language',isbn:'ISBN',asin:'ASIN'};
 const original={title:item.title,authors:item.author},inputs={},suggestions={};
 let results=[],chosen='';
 rows.replaceChildren();editions.hidden=true;msg.textContent='Loading …';show(editor);
 by('saveBook').disabled=by('matchBook').disabled=true;
 by('metaQuery').value=item.title;paint(editor,item);tintFrom(editor,item.cover);
 by('metaProvider').value='Auto';
 try{
   const local=await api(endpoint,{action:'read'});if(rev!==editId)return;
   Object.assign(original,local.values)
 }catch(e){if(rev===editId)msg.textContent=e.message;return}
 msg.textContent='Changes apply to everyone who has this title.';
 by('saveBook').disabled=by('matchBook').disabled=false;
 const cover=text('div','','compareField'),currentArt=art(item),candidate=text('img'),use=text('button','Use cover'),keep=text('button','Keep mine');
 candidate.referrerPolicy='no-referrer';candidate.hidden=use.hidden=true;
 use.onclick=()=>{chosen=candidate.src;use.textContent='Selected ✓'};
 keep.onclick=()=>{chosen='';use.textContent='Use cover'};
 const upload=text('input');upload.type='file';upload.accept='image/png,image/jpeg,image/webp';
 upload.setAttribute('aria-label','Choose cover from device');
 upload.onchange=async()=>{
   const file=upload.files[0];if(!file)return;
   try{
     if(!['image/png','image/jpeg','image/webp'].includes(file.type)||file.size>16000000)throw Error();
     const src=await createImageBitmap(file),canvas=document.createElement('canvas');
     let scale=Math.min(1,900/Math.max(src.width,src.height));
     do{
       canvas.width=Math.round(src.width*scale);canvas.height=Math.round(src.height*scale);
       canvas.getContext('2d').drawImage(src,0,0,canvas.width,canvas.height);
       chosen=canvas.toDataURL('image/jpeg',.86);scale*=.8
     }while(chosen.length>45000);
     src.close();candidate.src=chosen;candidate.hidden=use.hidden=false;use.textContent='Selected ✓'
   }catch{msg.textContent='Choose a JPEG, PNG or WebP under 16 MB.'}
 };
 cover.append(currentArt,keep,candidate,use,upload);rows.append(cover);
 for(const [key,label] of Object.entries(fields)){
   const box=text('div','','compareField'),field=text('label',label),input=text(key==='description'?'textarea':'input');
   input.value=original[key]||'';inputs[key]=input;field.append(input);
   const mine=text('button','Keep mine');mine.onclick=()=>input.value=original[key]||'';
   const other=text('div','','suggestion');suggestions[key]=other;
   box.append(field,mine,other);rows.append(box)
 }
 editions.onchange=()=>{
   const result=results[editions.value];keep.click();
   use.hidden=candidate.hidden=!result?.cover;
   if(result?.cover)candidate.src=result.cover;
   for(const [key,target] of Object.entries(suggestions)){
     target.replaceChildren();const value=result?.values[key];if(!value)continue;
     const take=text('button','Use');take.onclick=()=>inputs[key].value=value;
     target.append(text('span',value),take);
     if(['authors','narrators','series','genres','tags','description'].includes(key)){
       const merge=text('button','Merge');merge.onclick=()=>{
         const sep=key==='description'?'\n\n':', ';
         const pieces=[inputs[key].value,value].flatMap(v=>v.split(sep.trim()||sep)).map(x=>x.trim()).filter(Boolean);
         inputs[key].value=[...new Map(pieces.map(v=>[v.toLowerCase(),v])).values()].join(sep)
       };target.append(merge)
     }
   }
 };
 by('matchBook').onclick=async()=>{
   msg.textContent='Looking for editions …';by('matchBook').disabled=true;
   try{
     const provider=by('metaProvider').value;
     const response=await api(endpoint,{action:'lookup',provider,query:by('metaQuery').value,kind:item.kind});
     if(rev!==editId)return;
     results=response.rows;
     editions.replaceChildren(...results.map(({values:v,provider:from},i)=>new Option([from||provider,v.title,v.authors,v.publishedYear].filter(Boolean).join(' · '),i)));
     editions.hidden=!results.length;editions.onchange();msg.textContent=results.length?'Compare each field before saving.':'No matches. Try another title or provider.'
   }catch(e){if(rev===editId)msg.textContent=e.message}
   finally{if(rev===editId)by('matchBook').disabled=false}
 };
 by('saveBook').onclick=async()=>{
   const changes={};
   for(const [key,input] of Object.entries(inputs))if(input.value!==(original[key]||''))changes[key]=input.value.trim();
   by('saveBook').disabled=true;
   try{
     await api(endpoint,{action:'save',changes,cover:chosen});
     if(rev===editId){editor.close();window.openLibrary()}
   }catch(e){if(rev===editId){msg.textContent=e.message;by('saveBook').disabled=false}}
 }
 by('matchBook').onclick()
}
let view='Overview',statTitles={},stats={},lastTick=Date.now(),lastRead=0;
const accountKey=key=>'aio.'+key+'.'+window.activeProfileKey;
const dayKey=date=>[date.getFullYear(),date.getMonth()+1,date.getDate()].join('-');
function record(item,seconds=0,pages=0){
 if(!item||!by('user').textContent)return;
 const day=own[dayKey(new Date())]??={};
 const entry=day[item.id]??={seconds:0,pages:0,kind:item.kind,title:item.title};
 entry.seconds+=seconds;entry.pages+=pages;entry.at=Date.now();
 if(seconds){const hour=new Date().getHours(),hours=entry.hours??={};hours[hour]=(hours[hour]||0)+seconds}
 dirty.add(dayKey(new Date()));saveOwn();merge();
 window.extras?.goal(dayData(new Date()).seconds,profilePrefs.get('goal',{minutes:30}).minutes)
}
// `own` is what this device recorded, `remote` the sum of the others; `stats` shows both.
let own={},remote={},dirty=new Set(),syncingStats=false;
const saveOwn=()=>{try{localStorage.setItem(accountKey('history'),JSON.stringify(own));localStorage.setItem(accountKey('unsent'),JSON.stringify([...dirty]))}catch{}};
function merge(){
 stats={};
 for(const source of [remote,own])for(const [day,rows] of Object.entries(source))for(const [id,r] of Object.entries(rows)){
   const target=(stats[day]??={}),sum=target[id];
   if(!sum){target[id]={...r,hours:{...r.hours}};continue}
   sum.seconds+=r.seconds;sum.pages+=r.pages;sum.at=Math.max(sum.at,r.at);
   for(const [h,s] of Object.entries(r.hours||{}))sum.hours[h]=(sum.hours[h]||0)+s
 }
 // Oldest day first, as the history view expects.
 stats=Object.fromEntries(Object.entries(stats).sort((a,b)=>new Date(a[0].replace(/-/g,'/'))-new Date(b[0].replace(/-/g,'/'))))
}
function device(){
 let id=localStorage.getItem('aio.device');
 if(!id){id=Array.from(crypto.getRandomValues(new Uint8Array(16)),b=>b.toString(16).padStart(2,'0')).join('');localStorage.setItem('aio.device',id)}
 return id
}
async function syncStats(){
 const user=by('user').textContent;
 if(!user||syncingStats||!navigator.onLine||offlineTitles.locked())return;
 syncingStats=true;
 try{
   let result,days={},size=100;
   const pending=[...dirty].map(day=>[day,JSON.stringify(own[day]||{})]);
   const encoder=new TextEncoder(),deviceID=device();
   async function flushDays(){
     result=await api('/stats',{device:deviceID,days});days={};size=100
   }
   for(const [day,snapshot] of pending){
     for(const [id,value] of Object.entries(JSON.parse(snapshot))){
       const bytes=encoder.encode(JSON.stringify({[day]:{[id]:value}})).length;
       if(size+bytes>63000||(Object.keys(days[day]||{}).length>=190))await flushDays();
       if(by('user').textContent!==user)return;
       (days[day]??={})[id]=value;size+=bytes
     }
   }
   if(!result||Object.keys(days).length)await flushDays();
   if(by('user').textContent!==user)return;
   for(const [day,snapshot] of pending)if(JSON.stringify(own[day]||{})===snapshot)dirty.delete(day);
   for(const [day,rows] of Object.entries(own)){
     for(const [id,r] of Object.entries(rows))if(r.at<=result.cleared)delete rows[id];
     if(!Object.keys(rows).length)delete own[day]
   }
   const before=JSON.stringify(stats);
   for(const [day,rows] of Object.entries(own)){
     for(const [id,r] of Object.entries(rows))if(r.at<=(result.removed?.[id]||0))delete rows[id];
     if(!Object.keys(rows).length)delete own[day]
   }
   statTitles=result.titles||{};
   remote=result.others;saveOwn();merge();
   if(JSON.stringify(stats)!==before)dashboard()
 }catch{}finally{syncingStats=false}
}
function loadStats(){
 try{own=JSON.parse(localStorage.getItem(accountKey('history')))||{}}catch{own={}}
 const unsent=localStorage.getItem(accountKey('unsent'));
 // History from before this version is uploaded once.
 try{dirty=new Set(unsent===null?Object.keys(own):JSON.parse(unsent))}catch{dirty=new Set(Object.keys(own))}
 remote={};merge();syncStats()
}
async function removeFromStats(id,title){
 if(!await ask('Remove “'+title+'” from your statistics?','Its reading and listening time is deleted on all your devices. This cannot be undone.','Remove'))return;
 try{
   await api('/stats',{device:device(),action:'remove',item:id});
   for(const set of [own,remote])for(const rows of Object.values(set))delete rows[id];
   saveOwn();merge();dashboard()
 }catch(error){notify(error.message)}
}
// The picture of a title in the history, also after it left the library.
function historyArt(id){
 const item=collection.find(i=>i.id===id);
 if(item){const slot=text('span','','dCover');paint(slot,item);slot.append(art(item));return slot}
 const slot=text('span','','dCover'),img=new Image();img.alt='';img.loading='lazy';img.src='/stats/cover/'+id;img.onerror=()=>img.remove();slot.append(img);return slot
}
const STAT_KINDS={audio:'Audiobooks',ebook:'Books',comic:'Comics',manga:'Manga'};
function kindFilter(){
 const chosen=profilePrefs.get('statsKinds',[]),bar=text('div','','dTabs statKinds');
 const pick=next=>{profilePrefs.set('statsKinds',next);dashboard()};
 for(const [kind,name] of [['','All'],...Object.entries(STAT_KINDS)]){
   const b=text('button',name);b.type='button';b.setAttribute('aria-pressed',String(kind?chosen.includes(kind):!chosen.length));
   b.onclick=()=>{
     const next=!kind?[]:chosen.includes(kind)?chosen.filter(k=>k!==kind):[...chosen,kind];
     pick(next.length===4?[]:next)
   };
   bar.append(b)
 }
 return bar
}
function ratingCard(chosen){
 const rows=savedBooks.ratings().filter(row=>!chosen.length||chosen.includes(row.kind));
 const box=card('Your ratings','wide');
 if(!rows.length){box.append(text('p','Rate a title from its menu or its details, and it shows up here.','dNote'));return box}
 box.append(text('p',quantity(rows.length,'rating')+' · '+(rows.reduce((s,r)=>s+r.stars,0)/rows.length).toFixed(1)+' ★ on average','dNote'));
 for(const stars of [5,4,3,2,1]){
   const of=rows.filter(r=>r.stars===stars).length;
   box.append(meter('★'.repeat(stars),of,rows.length,String(of)))
 }
 const list=text('details');list.append(text('summary','All rated titles'));
 for(const row of [...rows].sort((a,b)=>b.stars-a.stars||b.at-a.at))list.append(text('p','★'.repeat(row.stars)+'  '+row.title+(row.author?' · '+row.author:'')));
 box.append(list);return box
}
window.clearHistory=async()=>{
 await api('/stats',{device:device(),action:'clear'});
 own={};remote={};dirty.clear();saveOwn();merge()
};
setInterval(syncStats,60000);
document.addEventListener('visibilitychange',syncStats);
function tick(){
 const now=Date.now(),seconds=Math.min(60,(now-lastTick)/1000);lastTick=now;
 if(active&&!audio.paused&&!audio.seeking&&audio.readyState>=3)record(active,seconds);
 if(reading&&data&&!document.hidden&&now-lastRead<300000)record(reading,seconds)
}
setInterval(tick,5000);
document.addEventListener('visibilitychange',tick);
for(const event of ['pointerdown','keydown','scroll'])reader.addEventListener(event,()=>lastRead=Date.now(),true);
function duration(seconds){
 const mins=Math.floor(seconds/60);
 return mins>=60?Math.floor(mins/60)+'h '+mins%60+'m':mins?mins+' min':Math.floor(seconds)+' sec'
}
function setView(name){
 view=name;
 by('dashboard').hidden=['Discovery','My Library','Search','Admin'].includes(name);
 by('searchDialog').hidden=name!=='Search';
 by('discovery').hidden=name!=='Discovery';
 document.querySelector('.tabs').hidden=name!=='Discovery';
 library.hidden=name!=='My Library';
 if(by('adminPanel'))by('adminPanel').hidden=name!=='Admin';
 for(const b of by('sections').children)b.setAttribute('aria-current',b.dataset.view===(view==='History'?'Statistics':view)?'page':'false');
 by('activityBtn').hidden=name!=='My Library';
 document.body.dataset.view=name;window.scrollTo(0,0);applyAutomaticAccent()
}
function navigate(name){
 shown='';
 if(name==='My Library')return window.openLibrary();
 setView(name);
 if(name==='Discovery')return loadShelves();
 if(name==='Search')return renderSearch();
 if(name==='Admin')return window.showAdmin?.();
 dashboard()
}
for(const btn of by('sections').children)btn.onclick=()=>navigate(btn.dataset.view);
window.openHostPanel=()=>{if(window.isHost)navigate('Admin')};
window.refreshDashboard=()=>dashboard();
let started=false;
const shortcut=new URLSearchParams(location.search).get('action');
window.mediaHome=async(offline=false)=>{
 loadStats();
 accentItem=localStorage.getItem(accountKey('accentCover'))||'';document.body.style.removeProperty('--automatic-accent');applyAutomaticAccent();
 setCollection([]);setView(offline?'My Library':'Overview');if(offline){drawLibrary();return}dashboard();
 const first=!started;started=true;
 const id=++loadId;
 try{
   const result=await api('/library');
   if(loadId===id){
     rememberSeries(result.series);setCollection(result.items);dashboard();refresh();
   // On a new device nothing was opened yet, but the positions of the profile say what was last.
   const latest=startedItems()[0];if(latest&&latest.cover!==accentItem)activateAccent(latest);
     if(view==='Discovery')loadShelves();
     if(view!=='Overview')return;
     if(first&&shortcut==='continue'){
       const item=itemsInProgress().find(b=>b.kind==='audio');
       if(item)openItem(item);
       else by('dashboard').prepend(text('p','No audiobook is in progress.','notice'))
     }else if(first&&shortcut==='random'){
       await navigate('Discovery');
       const data=await cachedShelves(kind);
       if(!by('discovery').hidden&&by('overlay').classList.contains('hidden')){
         const pool=uniqueBooks(data.groups.flatMap(group=>group.items)).filter(book=>book.kind===kind&&savedBooks.visible(book));
         openRandom(pool,kind)
       }
     }else if(first&&window.prefs?.start&&window.prefs.start!=='Overview')navigate(window.prefs.start)
   }
 }catch(e){if(id===loadId)by('dashboard').append(text('p',e.message))}
};
function dashboard(){
 const root=by('dashboard');if(root.hidden)return;
 hideTip();
 root.replaceChildren();
 if(view==='History'){
   historyView(root);
   if(shown!=='History')window.spawn(root.children);
   return shown='History'
 }
 if(view==='Statistics')statisticsView(root);else overviewView(root);
 // Animate on entering a view, not on the silent refreshes that follow.
 const key=view+range+Boolean(collection.length);
 if(key!==shown&&motionOK())reveal(root);
 shown=key
}
let shown='',watcher;
window.spawn=function(elements){
 if(!motionOK())return;
 const seen=new IntersectionObserver(entries=>entries.filter(e=>e.isIntersecting).forEach((e,i)=>{
   const el=e.target;seen.unobserve(el);el.style.setProperty('--wait',Math.min(i*45,600)+'ms');el.classList.add('in');
   // Clean up afterwards: Discovery reuses its shelves.
   setTimeout(()=>el.classList.remove('reveal','in'),1800)
 }),{rootMargin:'0px 0px -20px'});
 for(const el of elements){
   el.classList.remove('in');el.classList.add('reveal');
   el.querySelectorAll('.tile').forEach((child,i)=>child.style.setProperty('--n',Math.min(i,12)));
   seen.observe(el)
 }
};
function reveal(root){
 watcher?.disconnect();
 watcher=new IntersectionObserver(entries=>entries.filter(e=>e.isIntersecting).forEach((e,i)=>{
   watcher.unobserve(e.target);e.target.style.setProperty('--wait',i*70+'ms');e.target.classList.add('in');
   e.target.querySelectorAll('.dBig,.dRing strong,.dTile strong').forEach(countUp)
 }),{rootMargin:'0px 0px -40px'});
 for(const el of root.querySelectorAll(':scope>:not(.dGrid),:scope>.dGrid>*')){
   el.classList.add('reveal');
   el.querySelectorAll('.dSlot,.dMeter,.dBook,.dDots span').forEach((child,i)=>child.style.setProperty('--n',Math.min(i,40)));
   el.querySelectorAll('.dHeat button').forEach((child,i)=>child.style.setProperty('--n',Math.floor(i/7)));
   watcher.observe(el)
 }
}
function countUp(el){
 const final=el.textContent,start=performance.now();
 const step=now=>{
   const t=Math.min(1,(now-start)/900),eased=1-(1-t)**3;
   el.textContent=t<1?final.replace(/\d+/g,n=>Math.round(n*eased)):final;
   if(t<1&&el.isConnected)requestAnimationFrame(step)
 };
 step(start)
}
const startOfDay=back=>{const d=new Date();d.setHours(12,0,0,0);d.setDate(d.getDate()-back);return d};
function dayData(d){
 const rows=Object.entries(stats[dayKey(d)]||{}).map(([id,r])=>({id,...r}));
 const of=audio=>rows.filter(r=>(r.kind==='audio')===audio).reduce((s,r)=>s+r.seconds,0);
 return {d,rows,read:of(false),listen:of(true),seconds:of(false)+of(true),pages:rows.reduce((s,r)=>s+r.pages,0)}
}
const totals=days=>days.reduce((t,d)=>({seconds:t.seconds+d.seconds,read:t.read+d.read,listen:t.listen+d.listen,pages:t.pages+d.pages,active:t.active+(d.rows.length?1:0)}),{seconds:0,read:0,listen:0,pages:0,active:0});
const lastDays=(n,skip=0)=>Array.from({length:n},(_,i)=>dayData(startOfDay(skip+n-1-i)));
function streaks(){
 let run=0,best=0;
 const days=lastDays(730);
 for(const d of days){run=d.rows.length?run+1:0;best=Math.max(best,run)}
 // Today may still be empty without ending the streak.
 let current=0;
 for(let i=days.length-(days.at(-1).rows.length?1:2);i>=0&&days[i].rows.length;i--)current++;
 return {current,best}
}
const shortDate=d=>d.toLocaleDateString('en',{month:'short',day:'numeric'});
function card(title,cls=''){
 const box=text('section','','dCard '+cls);
 if(title)box.append(text('h3',title));
 return box
}
function change(now,before){
 if(!before)return now?'New this period':'No activity yet';
 const p=Math.round((now-before)/before*100);
 return (p>0?'▲ '+p+'%':p<0?'▼ '+-p+'%':'Same')+' vs previous period'
}
function tile(value,name,note){
 const box=text('div','','dTile');box.append(text('small',name),text('strong',value));
 if(note)box.append(text('span',note));
 return box
}
// One tooltip for every mark.
const tip=text('div','','dTip');tip.hidden=true;document.body.append(tip);
function hideTip(){tip.hidden=true}
function hover(el,label){
 el.setAttribute('aria-label',label);
 const show=()=>{
   tip.textContent=label;tip.hidden=false;
   const r=el.getBoundingClientRect(),w=tip.offsetWidth;
   tip.style.left=Math.max(8,Math.min(innerWidth-w-8,r.left+r.width/2-w/2))+'px';
   tip.style.top=Math.max(8,r.top-tip.offsetHeight-8)+'px'
 };
 el.onpointerenter=el.onfocus=el.onclick=show;el.onpointerleave=el.onblur=hideTip
}
window.addEventListener('scroll',hideTip,{passive:true});
// Vertical bars; each column is a list of [value, css class] segments.
function bars(columns,format,cls=''){
 const max=Math.max(1,...columns.map(c=>c.parts.reduce((s,p)=>s+p[0],0)));
 const wrap=text('div','','dBars '+cls);
 wrap.append(text('small',format(max),'dScale'));
 const plot=text('div','','dPlot');
 for(const column of columns){
   const slot=text('button','','dSlot'),stack=text('span','','dStack');slot.type='button';
   for(const [value,name] of column.parts)if(value>0){
     const part=text('i','',name);part.style.height=Math.max(2,value/max*100)+'%';stack.append(part)
   }
   slot.append(stack,text('small',column.label||''));hover(slot,column.tip);plot.append(slot)
 }
 wrap.append(plot);return wrap
}
function legend(){
 const box=text('div','','dLegend');
 for(const [cls,name] of [['read','Reading'],['listen','Listening']]){const item=text('span',name);item.prepend(text('i','',cls));box.append(item)}
 return box
}
function meter(label,value,max,note,cover){
 const row=text(cover?'button':'div','','dMeter'),info=text('span','','dMeterText'),track=text('span','','dTrack'),fill=text('i');
 if(cover)row.append(cover);
 fill.style.width=(max?Math.max(value?2:0,value/max*100):0)+'%';track.append(fill);
 const head=text('span','','dMeterHead');head.append(text('strong',label),text('small',note));
 info.append(head,track);row.append(info);return row
}
// Opening a title: the cover travels from where it was clicked to exactly where the
// player or reader shows it, then hands over. The sheet opens first so that audio
// still starts within the click.
function openFromCover(item,cover){return window.playLibraryItem(item,cover)}
function shelf(root,title,items,caption,all=()=>items){
 if(!items.length)return;
 root.append(shelfHeading(title,()=>showCollection(title,all,{local:true})));
 const rail=text('div','','dShelf');
 for(const item of items.slice(0,12)){
   const b=text('button','','dBook');paint(b,item);b.dataset.item=item.id;
   const slot=text('span','','dCover');slot.append(art(item));
   b.append(slot,text('strong',item.title),text('small',caption(item)));
   const done=saved(item).done;
   if(done){const track=text('span','','dTrack'),fill=text('i');fill.style.width=Math.min(100,done*100)+'%';track.append(fill);b.append(track)}
   b.onclick=()=>openFromCover(item,slot.firstChild);rail.append(b)
 }
 root.append(rail)
}
function progressText(item){
 const mark=saved(item);
 if(!mark.at)return kinds[item.kind];
 const percent=mark.done?Math.round(Math.min(1,mark.done)*100)+'% · ':'';
 if(item.kind==='audio')return percent+(mark.left?duration(mark.left)+' left':clock(mark.value)+' played');
 return percent+'Page '+(mark.value+1)
}
function startedItems(){
 return titleVersions.single(collection).filter(i=>saved(i).at).sort((a,b)=>saved(b).at-saved(a).at)
}
// What comes after a started title but is not in the library yet: tapping it opens its download page.
const upcoming=new Map();
async function missingNext(item){
  if(!navigator.onLine||offlineTitles.locked())return;
  const chapter=item.chapter;
  if(chapter){
    if(chapter.number==null)return;
    const number=Math.floor(Number(chapter.number))+1;
    if(collection.some(entry=>entry.chapter?.id===chapter.id&&Math.floor(Number(entry.chapter.number))===number))return;
    return {key:chapter.id+':'+number,title:chapter.title,note:'Chapter '+number,cover:'/library/series/'+chapter.id+'/cover',
      open:async()=>{try{const found=await seriesAction(chapter.id,{action:'find-chapter',number});openDetail(found.book,null,null,false,found.number)}catch(error){notify(error.message)}}}
  }
  if(libraryFeatures.next(item,collection))return;
  if(!upcoming.has(item.id))upcoming.set(item.id,libraryFeatures.catalogNext(item));
  const book=await upcoming.get(item.id);
  if(book)return {key:book.id,title:book.title,note:'Not downloaded',cover:book.cover,open:()=>openDetail(book)}
}
async function missingShelf(root){
  const holder=text('div','');root.append(holder);
  const found=new Map();
  for(const item of startedItems().slice(0,6)){
    const next=await missingNext(item);
    if(next)found.set(next.key,next)
  }
  if(!found.size||!holder.isConnected)return;
  let rail=[...root.querySelectorAll('.dShelf')].pop();
  if(!rail){rail=text('div','','dShelf');holder.append(shelfHeading('Next up'),rail)}
  for(const next of found.values()){
    const b=text('button','','dBook missing'),slot=text('span','','dCover'),image=text('img');
    image.alt='';image.onerror=()=>image.remove();
    if(next.cover){image.src=next.cover;slot.append(image)}
    b.append(slot,text('strong',next.title),text('small',next.note));b.onclick=next.open;rail.prepend(b)
  }
}
function itemsInProgress(){
 return startedItems().filter(i=>!savedBooks.setAside(i,saved(i)))
}
let resumeId='';
let resumeRing=null;
function continueCarousel(items){
 const panel=text('section','','continueCarousel'),reel=text('div','','continueCovers');
 const dots=text('div','','continueDots'),copy=text('div','','continueCopy');
 const nodes=items.map(book=>{
   const button=text('button','','continueCover');button.type='button';button.append(art(book));return button
 });
 function chosen(index){
   const item=items[index],mark=saved(item);
   resumeId=item.id;followFront(item);
   nodes.forEach((node,i)=>node.setAttribute('aria-label',(i===index?'Open ':'Select ')+items[i].title));
   for(const [i,dot] of [...dots.children].entries())dot.setAttribute('aria-current',String(i===index));
   const resume=text('button',item.kind==='audio'?'Continue listening':'Continue reading','continueButton');
   resume.prepend(glyph(item.kind==='audio'?'play':'book'));
   resume.onclick=()=>openFromCover(item,nodes[index].firstChild);
   copy.replaceChildren(text('h2',item.title),text('p',
     [item.author,Math.round((mark.done||0)*100)+'% complete'].filter(Boolean).join(' · ')),resume)
 }
 for(const [i,item] of items.entries()){
   const dot=text('button');
   dot.setAttribute('aria-label','Select '+item.title);
   dot.onclick=()=>resumeRing.select(i);dots.append(dot)
 }
 dots.hidden=items.length<2;
 panel.append(reel,dots,copy);
 resumeRing?.stop();
 resumeRing=coverRing(reel,nodes,{index:Math.max(0,items.findIndex(book=>book.id===resumeId)),change:chosen,
   open:(i,node)=>openFromCover(items[i],node.firstChild)});
 return panel
}
function overviewView(root){
 const hour=new Date().getHours(),heading=text('div','','featureTitle'),edit=text('button','Edit','btn editOverview');edit.setAttribute('aria-label','Edit Overview');
 edit.onclick=libraryFeatures.editHome;
 heading.append(text('h1',(hour<5?'Good night':hour<12?'Good morning':hour<18?'Good afternoon':'Good evening')+', '+by('user').textContent,'greeting'),edit);
 root.append(heading);
 const open=itemsInProgress(),week=lastDays(7),today=week.at(-1),now=totals(week),run=streaks();
 const goal=profilePrefs.get('goal',{minutes:30}).minutes,config=profilePrefs.home();
 const sections={
   continue(box){
     if(open.length){
       if(open.length>1)box.append(shelfHeading('Continue',()=>showCollection('Continue',itemsInProgress,{local:true})));
       box.append(continueCarousel(open.slice(0,5)));return
     }
     const hero=text('button','','dHero empty');
     hero.append(text('strong',collection.length?'Explore your library →':'Find your first title in Discovery →'));
     hero.onclick=()=>navigate(collection.length?'My Library':'Discovery');box.append(hero)
   },
   stats(box){
     const grid=text('div','','dGrid three overviewStats');
     const values=[[run.current,'Day streak','dots'],[duration(now.seconds),'This week','bars'],[duration(today.seconds),'of '+goal+' min today','ring']];
     for(const [value,name,style] of values){
       const b=text('button','','dTile glass'),graphic=text('span','','statGraphic '+style);graphic.setAttribute('aria-hidden','true');
       if(style==='ring')graphic.style.setProperty('--goal',Math.min(1,today.seconds/(goal*60))*100+'%');
       else for(const day of week){const dot=text('i');dot.style.setProperty('--level',day.seconds?Math.max(.18,day.seconds/Math.max(1,...week.map(d=>d.seconds))):.12);graphic.append(dot)}
       b.append(graphic,text('strong',String(value)),text('small',name));
       b.onclick=style==='ring'?()=>{const values=[15,30,45,60,90,120];profilePrefs.set('goal',{minutes:values[(values.indexOf(goal)+1)%values.length]})}:()=>navigate('Statistics');
       grid.append(b)
     }
     box.append(grid)
   },
   goal:box=>box.append(savedBooks.goal()),
   recent(box){
     const all=()=>titles().sort((a,b)=>(b.added||0)-(a.added||0));
     shelf(box,'Recently added',all(),i=>i.author||kinds[i.kind],all)
   },
   next(box){
     const next=[...new Set(startedItems().map(item=>libraryFeatures.next(item,titles())).filter(i=>i&&!savedBooks.isFinished(i)))];
     // A later chapter does not count while the one in between is still missing.
     const owned=next.filter(i=>!i.chapter||startedItems().some(s=>s.chapter?.id===i.chapter.id&&Number(i.chapter.number)<Math.floor(Number(s.chapter.number))+2));
     shelf(box,'Next up',owned,item=>libraryFeatures.series(item)||item.author||kinds[item.kind]);
     missingShelf(box)
   },
   downloads(box){
     const title=text('div','','featureTitle'),open=text('button','Manage','btn');open.onclick=offlineTitles.manager;
     title.append(text('h2','Downloads'),open);box.append(title);
     if(offlineTitles.titles().length)shelf(box,'Available offline',offlineTitles.titles(),item=>kinds[item.kind],()=>offlineTitles.titles());
     else box.append(text('p','No offline downloads yet.','small'))
   },
   collections:box=>libraryFeatures.collectionRow(box),
   wishlist:box=>savedBooks.wishlist(box),
   finished(box){
     if(!savedBooks.finished().length)return;
     const all=()=>{const keys=new Set(savedBooks.finished().map(row=>row.key));return titles().filter(i=>keys.has(savedBooks.completionKey(i.title,i.author||'')))};
     if(all().length)shelf(box,'Finished this year',all(),i=>kinds[i.kind],all);
     else box.append(shelfHeading('Finished this year',savedBooks.finishedList))
   },
   library(box){
     if(!collection.length)return;
     box.append(shelfHeading('Your library',()=>navigate('My Library')));
     const tiles=text('div','','dGrid tiles');
     for(const [kind,filterName] of Object.entries({'':'All',audio:'Audiobooks',ebook:'Books',comic:'Comics',manga:'Manga'})){
       const b=text('button','','dTile glass');b.append(text('strong',String(titles().filter(i=>!kind||i.kind===kind).length)),text('small',filterName));
       b.onclick=async()=>{await window.openLibrary();[...by('libFilters').children].find(x=>x.textContent===filterName)?.click()};tiles.append(b)
     }
     box.append(tiles)
   }
 };
 for(const id of config.order){
   if(config.hidden.includes(id))continue;
   const box=text('section','','overviewSection');box.dataset.section=id;sections[id](box);if(box.children.length)root.append(box)
 }
}
let range='30';
function statisticsView(root){
 const chosen=profilePrefs.get('statsKinds',[]),everything=stats;
 // The page is drawn at once, so it can simply see only the chosen kinds.
 if(chosen.length)stats=Object.fromEntries(Object.entries(everything).map(([day,rows])=>[day,Object.fromEntries(Object.entries(rows).filter(([,r])=>chosen.includes(r.kind)))]).filter(([,rows])=>Object.keys(rows).length));
 try{drawStatistics(root,chosen)}finally{stats=everything}
}
function drawStatistics(root,chosen){
 const head=text('div','','top');
 const history=text('button','History','btn');
 history.onclick=()=>navigate('History');
 const review=text('button','Year in review','btn');review.onclick=()=>libraryFeatures.review(stats,collection);
 const actions=text('div','','actions');actions.append(history,review);head.append(text('h1','Statistics'),actions);
 root.append(head,text('p','All devices','statsScope'));
 const tabs=text('div','','dTabs');
 for(const [key,name] of [['7','7 days'],['30','30 days'],['365','12 months'],['all','All time']]){
   const b=text('button',name);b.type='button';b.setAttribute('aria-pressed',String(range===key));
   b.onclick=()=>{range=key;dashboard()};tabs.append(b)
 }
 root.append(tabs,kindFilter());
 if(savedBooks.available)root.append(savedBooks.goal());
 const oldest=Object.values(stats).flatMap(d=>Object.values(d)).reduce((m,r)=>Math.min(m,r.at),Date.now());
 const length=range==='all'?Math.max(7,Math.min(3650,Math.ceil((Date.now()-oldest)/864e5)+1)):Number(range);
 const days=lastDays(length),sum=totals(days),before=range==='all'?null:totals(lastDays(length,length)),run=streaks();
 const rows=days.flatMap(d=>d.rows),perTitle=new Map();
 for(const r of rows){
   const entry=perTitle.get(r.id)||{id:r.id,title:r.title,kind:r.kind,seconds:0,pages:0};
   entry.seconds+=r.seconds;entry.pages+=r.pages;perTitle.set(r.id,entry)
 }
 const longest=days.reduce((a,d)=>d.seconds>a.seconds?d:a,days.at(-1));
 const tiles=text('div','','dGrid tiles');
 tiles.append(
   tile(duration(sum.seconds),'Total time',before?change(sum.seconds,before.seconds):'Since the beginning'),
   tile(duration(sum.read),'Reading',sum.seconds?Math.round(sum.read/sum.seconds*100)+'% of total':''),
   tile(duration(sum.listen),'Listening',sum.seconds?Math.round(sum.listen/sum.seconds*100)+'% of total':''),
   tile(sum.pages,'Pages viewed',sum.active?Math.round(sum.pages/sum.active)+' per active day':''),
   tile(perTitle.size,'Titles opened',savedBooks.finished().length+' finished this year'),
   tile(sum.active,'Active days','of '+length),
   tile(duration(sum.active?sum.seconds/sum.active:0),'Daily average','on active days'),
   tile(duration(longest.seconds),'Longest day',longest.seconds?shortDate(longest.d):''),
   tile(run.current,'Current streak',run.current===1?'day':'days'),
   tile(run.best,'Best streak',run.best===1?'day':'days'));
 root.append(tiles);
 window.extras?.statistics(root,run.current);
 // Time over the period, grouped so that bars stay readable
 const unit=length<=31?'day':length<=92?'week':'month',groups=new Map();
 for(const d of days){
   const monday=new Date(d.d);monday.setDate(monday.getDate()-(monday.getDay()+6)%7);
   const key=unit==='day'?dayKey(d.d):unit==='week'?dayKey(monday):d.d.getFullYear()+'-'+d.d.getMonth();
   const g=groups.get(key)||{d:unit==='week'?monday:d.d,read:0,listen:0};g.read+=d.read;g.listen+=d.listen;groups.set(key,g)
 }
 const list=[...groups.values()].slice(-36),step=Math.ceil(list.length/8);
 const name=g=>unit==='month'?g.d.toLocaleDateString('en',{month:'short',year:'numeric'}):shortDate(g.d);
 const chart=card('Time per '+unit,'wide');
 chart.append(legend(),bars(list.map((g,i)=>({label:(list.length-1-i)%step?'':unit==='month'?g.d.toLocaleDateString('en',{month:'short'}):shortDate(g.d),
   parts:[[g.read,'read'],[g.listen,'listen']],tip:name(g)+' · Reading '+duration(g.read)+' · Listening '+duration(g.listen)})),duration));
 const details=text('details'),table=text('table','','dTable');details.append(text('summary','Show as table'));
 for(const cells of [['Period','Reading','Listening'],...list.slice().reverse().map(g=>[name(g),duration(g.read),duration(g.listen)])]){
   const tr=table.insertRow();for(const c of cells)tr.append(text('td',c))
 }
 details.append(table);chart.append(details);root.append(chart);
 const pair=text('div','','dGrid two');
 const formats=card('By format'),byKind=Object.entries(kinds).map(([kind,label])=>({label,titles:titles().filter(i=>i.kind===kind).length,seconds:rows.filter(r=>r.kind===kind).reduce((s,r)=>s+r.seconds,0)}));
 const most=Math.max(...byKind.map(k=>k.seconds));
 for(const k of byKind)formats.append(meter(k.label,k.seconds,most,duration(k.seconds)+' · '+k.titles+' in library'));
 const weekdays=card('By weekday'),names=['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'];
 weekdays.append(bars(names.map((n,i)=>{
   const s=days.filter(d=>(d.d.getDay()+6)%7===i).reduce((a,d)=>a+d.seconds,0);
   return {label:n[0],parts:[[s,'one']],tip:n+' · '+duration(s)}
 }),duration));
 const hours=Array(24).fill(0);
 for(const r of rows)for(const [h,s] of Object.entries(r.hours||{}))hours[h]+=s;
 const clockCard=card('Time of day','wide');
 if(hours.some(Boolean))clockCard.append(bars(hours.map((s,h)=>({label:h%6?'':String(h).padStart(2,'0'),parts:[[s,'one']],tip:String(h).padStart(2,'0')+':00 · '+duration(s)})),duration));
 else clockCard.append(text('p','Collected from now on. Read or listen and the pattern appears here.','dNote'));
 pair.append(formats,weekdays);root.append(pair,clockCard);
 const ranked=[...perTitle.values()].sort((a,b)=>b.seconds-a.seconds),authors=new Map();
 for(const t of perTitle.values()){
   const author=collection.find(i=>i.id===t.id)?.author||statTitles[t.id]?.author;
   if(author)authors.set(author,(authors.get(author)||0)+t.seconds)
 }
 if(ranked.length){
   const lists=text('div','','dGrid two'),top=card('Top titles'),people=card('Top authors');
   for(const t of ranked.slice(0,6)){
     const item=collection.find(i=>i.id===t.id);
     const row=meter(t.title,t.seconds,ranked[0].seconds,duration(t.seconds)+(t.pages?' · '+quantity(t.pages,'page'):''),historyArt(t.id));
     if(item)row.onclick=()=>openFromCover(item,row.querySelector('.libArt'));
     const drop=text('button','×','statRemove');drop.type='button';drop.setAttribute('aria-label','Remove '+t.title+' from statistics');drop.onclick=()=>removeFromStats(t.id,t.title);
     const line=text('div','','statLine');line.append(row,drop);top.append(line)
   }
   const best=[...authors].sort((a,b)=>b[1]-a[1]).slice(0,6);
   for(const [author,s] of best)people.append(meter(author,s,best[0][1],duration(s)));
   if(!best.length)people.append(text('p','No author information yet.','dNote'));
   lists.append(top,people);root.append(lists)
 }
 if(savedBooks.available)root.append(ratingCard(chosen));
 const year=card('Last 52 weeks','wide'),scroller=text('div','','dYear'),months=text('div','','dMonths'),heat=text('div','','dHeat');
 const all=lastDays(364+(startOfDay(0).getDay()+6)%7-6);
 const peak=Math.max(1,...all.map(d=>d.seconds));
 all.forEach((d,i)=>{
   const cell=text('button','','l'+(d.seconds?Math.min(4,1+Math.floor(d.seconds/peak*3.99)):0));cell.type='button';
   hover(cell,shortDate(d.d)+' · '+duration(d.seconds)+' · '+quantity(d.rows.length,'title'));heat.append(cell);
   if(i%7===0){const first=d.d.getDate()<=7;months.append(text('span',first?d.d.toLocaleDateString('en',{month:'short'}):''))}
 });
 scroller.append(months,heat);
 const key=text('div','Less','dKey');for(let i=0;i<5;i++)key.append(text('i','','l'+i));key.append(text('span','More'));
 year.append(scroller,key);root.append(year,text('p','Activity on all your devices. Reading pauses after five idle minutes. Pages include repeat views.','small'));
 scroller.scrollLeft=scroller.scrollWidth
}
function historyView(root){
 const back=text('button','‹ Statistics','btn');
 back.onclick=()=>navigate('Statistics');
 const head=text('div','','top');head.append(text('h1','History'),back);
 root.append(head,text('p','All devices','statsScope'));
 for(const [,day] of Object.entries(stats).reverse()){
   root.append(text('h3',new Date(Object.values(day)[0].at).toLocaleDateString('en',{dateStyle:'long'})));
   for(const [id,r] of Object.entries(day).sort((a,b)=>b[1].at-a[1].at)){
     const item=collection.find(i=>i.id===id);
     const label=new Date(r.at).toLocaleTimeString('en',{hour:'numeric',minute:'2-digit'})+' · '+duration(r.seconds)+(r.pages?' · '+quantity(r.pages,'page'):'');
     if(item){
       const b=text('button','','dashRow');paint(b,item);
       const info=text('span');info.append(text('small',label),text('strong',item.title),text('small',item.author));
       b.append(art(item),info,glyph(item.kind==='audio'?'play':'link'));b.onclick=()=>openFromCover(item,b.querySelector('.libArt'));root.append(b)
     }else{
       const row=text('div','','dashRow'),info=text('span');info.append(text('small',label),text('strong',r.title),text('small',statTitles[id]?.author||'No longer in your library'));
       const drop=text('button','×','statRemove');drop.type='button';drop.setAttribute('aria-label','Remove '+r.title+' from statistics');drop.onclick=()=>removeFromStats(id,r.title);
       row.append(historyArt(id),info,drop);root.append(row)
     }
   }
 }
 if(!Object.keys(stats).length){
   const empty=text('div');root.append(empty);emptyState(empty,'Your reading and listening history will appear here.','Back to Statistics',()=>navigate('Statistics'))
 }
}
// The AniList and Hardcover tabs of My Library, and the menu on a title.
window.updateTrackerTabs=updateTrackerTabs;
const TRACKERS={anilist:'AniList',hardcover:'Hardcover'};
const trackerLists=new Map();
function updateTrackerTabs(accounts={}){
 const bar=by('libFilters');
 for(const [service,name] of Object.entries(TRACKERS)){
   let tab=bar.querySelector('[data-service='+service+']');
   if(service in accounts&&!tab){
     tab=text('button',name);tab.dataset.service=service;tab.setAttribute('aria-pressed','false');
     tab.onclick=()=>{filter=service;for(const b of bar.children)b.setAttribute('aria-pressed',String(b===tab));trackerLists.delete(service);drawLibrary()};
     bar.append(tab)
   }else if(!(service in accounts)&&tab){
     tab.remove();trackerLists.delete(service);
     if(filter===service)bar.firstChild.click()
   }
 }
}
const plain=s=>String(s||'').normalize('NFKD').toLowerCase().replace(/\p{M}/gu,'').replace(/\([^)]*\)|\[[^\]]*\]/g,' ').split(/[^\p{L}\p{N}]+/u).filter(Boolean).join(' ');
// The same rule as the server: an exact title or main title, and the author where both are known.
function localCopy(entry){
 const linked=collection.find(i=>entry.local?.includes(i.id));if(linked)return linked;
 const names=new Set(entry.names.map(plain)),words=new Set(entry.authors.flatMap(a=>plain(a).split(' ')));
 return collection.find(i=>entry.kinds.includes(i.kind)&&[i.title,i.title.split(/:| [-–—] /)[0]].some(t=>plain(t)&&names.has(plain(t)))&&
   (!words.size||!i.author||i.author.split(',').some(a=>words.has(plain(a).split(' ').at(-1)))))
}
function openTracked(entry,item,cover){
 // Without a position on this device, continue after the last chapter the tracker knows.
 if(entry.next&&!saved(item).at){
   const wanted=new RegExp('(?<![\\d.])0*'+entry.next+'(?!\\d)');
   const index=item.files.findIndex(f=>wanted.test(f.name.replace(/\.[^.]+$/,'')));
   if(index>=0)save(item,index,0)
 }
 openFromCover(item,cover)
}
async function getTitle(entry){
 if(entry.kinds.includes('manga')){
   by('libStatus').textContent='Looking up “'+entry.title+'” …';
   try{
     const found=(await api('/catalog',{q:entry.title,kind:'manga'})).groups[0].items;
     const book=found.find(b=>entry.names.some(n=>plain(n)===plain(b.title)))||found[0];
     by('libStatus').textContent='';
     if(book)return openDetail(book)
   }catch(e){by('libStatus').textContent=e.message}
 }
 // Books exist as audiobook, e-book or comic, so the search shows each.
 navigate('Search');by('query').value=entry.title;runCatalogSearch()
}
function trackedCard(entry){
 const item=localCopy(entry),card=text('article','','trackCard'),cover=text('span','','libArt');
 card.style.setProperty('--tone',[...entry.title].reduce((n,c)=>n+c.charCodeAt(0),0)%360);
 cover.append(text('b',entry.title));
 if(entry.cover){const img=new Image();img.alt='';img.loading='lazy';img.src=entry.cover;img.onerror=()=>img.remove();cover.append(img)}
 const info=text('div','','trackInfo'),actions=text('div','','trackActions');
 info.append(text('strong',entry.title),text('small',entry.authors.join(', ')),text('span',entry.progress,'trackProgress'));
 if(entry.percent!=null){const track=text('span','','dTrack'),fill=text('i');fill.style.width=Math.min(100,entry.percent*100)+'%';track.append(fill);info.append(track)}
 const add=(label,action,cls='')=>{const b=text('button',label,cls);b.type='button';b.onclick=action;actions.append(b)};
 if(item)add(item.kind==='audio'?'▶ Listen':'Read',()=>openTracked(entry,item,cover),'primary');
 add(entry.kinds.includes('manga')?'Get chapters':'Download',()=>getTitle(entry),item?'':'primary');
 const site=text('a');site.append(glyph('link'));site.href=entry.url;site.target='_blank';site.rel='noopener';site.setAttribute('aria-label','Open on '+TRACKERS[entry.service]);actions.append(site);
 cover.onclick=()=>item?openTracked(entry,item,cover):getTitle(entry);
 if(item)card.dataset.item=item.id;
 info.append(actions);card.append(cover,info);return card
}
// Called by drawLibrary; true when a tracker tab is open.
window.drawTracker=service=>{
 const on=service in TRACKERS;
 for(const el of document.querySelectorAll('.arrange,#libViews'))el.hidden=on;by('libGrid').classList.toggle('tracked',on);
 if(!on)return false;
 by('facet').hidden=true;by('libResume').replaceChildren();
 const grid=by('libGrid'),list=trackerLists.get(service);
 if(!list){
   grid.replaceChildren();by('libStatus').textContent='Loading your '+TRACKERS[service]+' list …';
   const request={loading:true};trackerLists.set(service,request);
   api('/tracking',{action:'list',service}).then(result=>{
     if(trackerLists.get(service)!==request)return;
     trackerLists.set(service,result.entries);
     if(filter===service){drawLibrary();window.spawn?.(grid.querySelectorAll('.trackCard'))}
   }).catch(e=>{trackerLists.delete(service);if(filter===service)by('libStatus').textContent=e.message});
   return true
 }
 if(list.loading)return true;
 const q=by('libSearch').value.toLowerCase().trim();
 const entries=list.filter(e=>[...e.names,...e.authors].join(' ').toLowerCase().includes(q));
 grid.replaceChildren();
 by('libStatus').textContent=!list.length?'Your list is empty.':entries.length+' title'+(entries.length===1?'':'s')+' on '+TRACKERS[service];
 for(const [status,label] of [['reading','In progress'],['planned','Planned'],['completed','Completed'],['paused','Paused and dropped']]){
   const group=entries.filter(e=>e.status===status);
   if(group.length)grid.append(text('h3',label+' · '+group.length),...group.map(trackedCard))
 }
 return true
};

// Menu on a title: right click, or a long press on touch screens.
function forget(item){
 if(active?.id===item.id)by('playerStop').click();
 try{localStorage.removeItem(progressKey(item))}catch{}
 send(item.id,{reset:true,at:Date.now()})
}
function redraw(){if(!by('mediaLibrary').hidden)drawLibrary();window.refreshDashboard?.()}
async function removeTitle(item){
 const several=titleVersions.of(item).length>1;
 if(!await ask(several?'Delete this version of “'+item.title+'”?':'Delete “'+item.title+'”?',(several?titleVersions.label(item)+'. ':'')+'It is removed from your library. Files no other profile has are deleted from the server, and from Audiobookshelf if connected. This cannot be undone.','Delete'))return false;
 try{
   await api('/library/'+item.id+'/delete');
   await offlineTitles.remove(item.id);forget(item);setCollection(collection.filter(i=>i.id!==item.id));redraw();return true
 }catch(e){notify(e.message);return false}
}
window.deleteLibraryItem=removeTitle;
// `at` is the button of the menu, or the point of a right click or long press.
function itemMenu(item,cover,at){
 const finished=savedBooks.isFinished(item),versions=titleVersions.of(item).length,offline=offlineTitles.supported()&&offlineTitles.has(item.id);
 const finish=()=>savedBooks.finish(item,!finished).then(redraw).catch(e=>notify(e.message));
 const unkeep=()=>offlineTitles.remove(item.id).then(redraw).catch(e=>notify(e.message));
 glassMenu.open(at,[
   {title:item.title,items:[
     {label:item.kind==='audio'?'Listen':'Read',icon:item.kind==='audio'?'headphones':'book',action:()=>openFromCover(item,cover)},
     {label:'Versions',icon:'versions',hint:versions>1?versions+' in your library':titleVersions.label(item),action:()=>titleVersions.sheet(item)},
     {label:'Find another version',icon:'search',action:()=>{document.querySelectorAll('dialog[open]').forEach(d=>d.close());navigate('Search');by('query').value=item.title;runCatalogSearch()}},
     ...(item.author?[{label:'View author',icon:'user',hint:item.author,action:()=>libraryFeatures.author(item.author.split(',')[0].trim(),item.language,item.kind)}]:[])]},
   {items:[
     {label:'Add to collection',icon:'folder',action:()=>libraryFeatures.collectionPicker(item)},
     ...(item.chapter&&!item.chapter.custom&&!item.chapter.auto?[]:[{label:item.chapter?.custom||item.chapter?.auto?'Change folder':'Move to folder',icon:'folder',action:()=>folderPicker([item],item.chapter?.title)}]),
     {label:'Rate',icon:'check',hint:savedBooks.rating(item)?'★'.repeat(savedBooks.rating(item)):'',action:()=>ratingMenu(item,at)},
     {label:'Bookmarks',icon:'bookmark',action:()=>openTitleBookmarks(item)},
     {label:finished?'Mark as not finished':'Mark as finished',icon:'check',action:finish},
     ...(saved(item).at?[{label:'Reset progress',icon:'undo',action:()=>{forget(item);redraw()}}]:[]),
     ...(offlineTitles.supported()?[offline?{label:'Remove offline download',icon:'trash',action:unkeep}:{label:'Download for offline use',icon:'down',action:()=>{offlineTitles.download(item);offlineTitles.manager()}}]:[]),
     {label:'Choose cover',icon:'image',action:()=>coverPicker(item)},
     {label:'Edit metadata',icon:'pencil',action:()=>edit(item)}]},
   {items:[{label:versions>1?'Delete this version':'Delete from library',icon:'trash',danger:true,action:()=>removeTitle(item)}]}
 ],{label:'Options for '+item.title})
}
function ratingMenu(book,at){
 const mine=savedBooks.rating(book);
 const give=stars=>savedBooks.rate(book,stars).then(redraw).catch(error=>notify(error.message));
 glassMenu.open(at,[{title:'Your rating',items:[5,4,3,2,1].map(stars=>({label:'★'.repeat(stars)+'☆'.repeat(5-stars),checked:mine===stars,action:()=>give(stars)}))},
   {items:mine?[{label:'Remove rating',icon:'trash',action:()=>give(0)}]:[]}],{label:'Rate '+book.title})
}
window.starRow=book=>{
 const row=text('div','','starRow');row.setAttribute('role','group');row.setAttribute('aria-label','Your rating');
 const draw=()=>{
   const mine=savedBooks.rating(book);
   row.replaceChildren(...[1,2,3,4,5].map(stars=>{
     const star=text('button',stars<=mine?'★':'☆');star.type='button';star.setAttribute('aria-label',stars+' of 5 stars');star.setAttribute('aria-pressed',String(stars===mine));
     star.onclick=()=>savedBooks.rate(book,stars===mine?0:stars).then(draw).catch(error=>notify(error.message));return star
   }))
 };
 draw();return row
};
async function placeInFolder(items,name){
 await api('/folders',{action:'place',items:items.map(item=>item.id),name});
 await window.refreshLibraryFromJobs?.();redraw()
}
async function moveInFolder(folder,chapters,index,step){
 const next=chapters.map(item=>item.id),swap=index+step;
 [next[index],next[swap]]=[next[swap],next[index]];
 await api('/folders',{action:'order',series:folder.id,items:next});
 await window.refreshLibraryFromJobs?.();
 const order=new Map(next.map((id,i)=>[id,i]));
 return [...chapters].sort((a,b)=>order.get(a.id)-order.get(b.id))
}
async function folderPicker(items,chosen){
 const {dialog,body}=libraryFeatures.sheet('Folder');
 const give=async name=>{try{await placeInFolder(items,name);dialog.close()}catch(error){notify(error.message)}};
 const form=text('form','','featureRow'),field=text('input');field.maxLength=80;field.required=true;field.placeholder='New folder';field.setAttribute('aria-label','Folder name');
 form.append(field,text('button','Create','btn primary'));form.onsubmit=event=>{event.preventDefault();give(field.value.trim())};
 try{
   const {folders}=await api('/folders',{});
   const names=[...new Set([...folders,...collection.filter(item=>item.chapter?.custom||item.chapter?.auto).map(item=>item.chapter.title)])].sort((a,b)=>a.localeCompare(b));
   for(const name of names){
     const choice=text('button',name,'featureChoice');choice.type='button';choice.setAttribute('aria-pressed',String(name===chosen));choice.onclick=()=>give(name);body.append(choice)
   }
   if(chosen){const out=text('button','Remove from folder','featureChoice');out.type='button';out.onclick=()=>give('');body.append(out)}
 }catch(error){notify(error.message)}
 body.append(form)
}
function renameFolder(folder){
 const {dialog,body}=libraryFeatures.sheet('Rename folder');
 const form=text('form','','featureRow'),field=text('input');field.maxLength=80;field.required=true;field.value=folder.title;field.setAttribute('aria-label','Folder name');
 form.append(field,text('button','Rename','btn primary'));body.append(form);
 form.onsubmit=async event=>{event.preventDefault();try{await placeInFolder(folder.chapters,field.value.trim());dialog.close()}catch(error){notify(error.message)}}
}
function openTitleBookmarks(item){
 const {dialog,body}=libraryFeatures.sheet('Bookmarks');
 const rows=bookmarks.of(item.id);
 if(!rows.length)body.append(text('p','No bookmarks for '+item.title+'.','notice'));
 for(const row of rows){
   const b=text('button',row.label||(item.kind==='audio'?clock(row.page):'Page '+(row.page+1)),'featureChoice');
   b.onclick=()=>{
     dialog.close();openItem(item);
     if(item.kind==='audio')startTrack(item,row.file,row.page);
     else{const jump=()=>{if(reading===item)window.readerView.go(row.file,count=>Math.min(count-1,Math.floor(row.place*count)))};
       document.addEventListener('readerPage',jump,{once:true})}
   };
   body.append(b);if(row.text)body.append(text('p',row.text,'small'))
 }
}
function menuFor(target,x,y){
 const series=target.closest?.('[data-series]');
 if(series){
   const folder=titles().find(i=>i.id===series.dataset.series);
   if(folder){seriesMenu(folder,{x,y,host:series.closest('dialog[open]')});return true}
 }
 const holder=target.closest?.('[data-item]'),item=holder&&collection.find(i=>i.id===holder.dataset.item);
 if(!item)return false;
 itemMenu(item,holder.querySelector('.libArt'),{x,y,host:holder.closest('dialog[open]')});return true
}
document.addEventListener('contextmenu',e=>{if(menuFor(e.target,e.clientX,e.clientY))e.preventDefault()});
let press=0,held=false,origin;
document.addEventListener('pointerdown',e=>{
 held=false;clearTimeout(press);
 if(e.pointerType!=='touch')return;
 origin=e;press=setTimeout(()=>held=menuFor(e.target,e.clientX,e.clientY),550)
});
document.addEventListener('pointermove',e=>{if(press&&origin&&Math.hypot(e.clientX-origin.clientX,e.clientY-origin.clientY)>10)clearTimeout(press)});
for(const name of ['pointerup','pointercancel'])document.addEventListener(name,()=>clearTimeout(press));
// The tap that ends a long press must not also open the title.
document.addEventListener('click',e=>{if(held){e.preventDefault();e.stopPropagation()}held=false},true);
window.addEventListener('mediaLogout',()=>{glassMenu.close();frontItem=null;updateTrackerTabs()});
if(by('user').textContent)window.mediaHome();
})();
