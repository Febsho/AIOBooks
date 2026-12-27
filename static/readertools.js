// Reader tools of the apps: contents, bookmarks, panel by panel, translation, recap, book club.
(()=>{
const by=id=>document.getElementById(id),sheet=by('readSheet'),view=()=>window.readerView;
const drawer=by('readTools'),head=by('readToolsTitle'),body=by('readToolsBody');
let mode='',contents=[],contentsKey='',job=0;
function button(label,action,cls='toolButton'){const b=text('button',label,cls);b.type='button';b.onclick=action;return b}
const note=(message,cls='toolNote')=>text('p',message,cls);
const quick=()=>{drawer.hidden=true;mode='';++job;by('readMore').setAttribute('aria-expanded','false')};
window.closeReadTools=()=>{const open=!drawer.hidden;quick();return open};
function openTool(name,title){
 by('readSettings').hidden=true;by('readOptions').setAttribute('aria-expanded','false');
 mode=name;++job;head.textContent=title;body.replaceChildren();drawer.hidden=false;body.scrollTop=0;return job
}
by('readToolsClose').onclick=quick;

// ---- Where we are ----
const pageLabel=n=>'Page '+(n+1);
function chapterAt(page){return contents.filter(c=>c.page<=page).at(-1)}
let contentsStatus='';
async function loadContents(){
 const v=view(),item=v.item,key=item?[item.id,v.file,v.layout].join('/'):'';
 if(!key||key===contentsKey)return;
 contentsKey=key;contents=[];contentsStatus='Loading chapters …';
 try{
   const url='/reader/'+item.id+'/'+v.file+'/contents'+(v.layout?'?layout='+v.layout:'');
   const response=await offlineTitles.asset(item,url);
   const result=response.ok?(await response.json()).chapters:[];
   if(contentsKey!==key)return;
   contents=result;contentsStatus=response.ok||response.status===404?'':'Could not load chapters.'
 }catch{if(contentsKey===key){contentsKey='';contentsStatus='Could not load chapters.'}}
 marks();if(mode==='contents'&&view().total)showContents(false)
}
// The page a bookmark stands for in the current layout.
const pageOf=(row,total)=>row.count===total?Math.min(total-1,row.page):Math.max(0,Math.min(total-1,Math.floor(row.place*total+1e-6)));
const here=()=>{const v=view();return v.item?bookmarks.of(v.item.id).filter(r=>r.file===v.file).filter(r=>{
 const page=pageOf(r,v.total);return page>=v.page&&page<v.page+v.shown}):[]};
function marks(){
 const v=view();if(!v.item||!v.total)return;
 const line=by('pageMarks'),at=n=>v.total>1?100*n/(v.total-1):0;
 const chapter=chapterAt(v.page)?.title||'';by('readChapter').textContent=chapter===v.item.title?'':chapter;
 const on=here().length>0;
 by('readBookmark').setAttribute('aria-pressed',String(on));
 by('readBookmark').setAttribute('aria-label',on?'Bookmarks on this page':'Add bookmark');
 const bubble=line.querySelector('.timelineBubble');line.replaceChildren();if(bubble)line.append(bubble);
 for(const c of contents)if(c.page)readerExtras.flag(line,at(c.page),c.title,()=>v.go(v.file,c.page));
 for(const row of bookmarks.of(v.item.id))if(row.file===v.file){
   const page=pageOf(row,v.total),go=()=>v.go(v.file,page);
   readerExtras.flag(line,at(page),row.label||pageLabel(page),go,row.text,true)
 }
}
document.addEventListener('readerPage',()=>{
 loadContents();marks();panels.moved();
 if(mode==='pages')showPages();
 else if(mode==='bookmarks'&&!body.querySelector('textarea'))showBookmarks();
 else if(mode==='contents')showContents(false);
 else if(mode==='share')quick()
});
document.addEventListener('readerArtwork',()=>panels.moved(true));
document.addEventListener('readerClosed',()=>{quick();panels.stop();contentsKey='';contents=[];contentsStatus=''});
document.addEventListener('bookmarksChanged',()=>{if(sheet.open){marks();if(mode==='bookmarks'&&!body.querySelector('textarea'))showBookmarks()}});

const tabs=active=>{
 const row=text('div','','segments');
 for(const [name,label,open] of [['contents','Chapters',showContents],['bookmarks','Bookmarks',showBookmarks],['pages','Pages',showPages]]){
   const b=button(label,()=>open(),'');b.setAttribute('aria-pressed',String(name===active));row.append(b)
 }
 return row
};
function showContents(fetchList=true){
 const v=view();if(!v.total)return;
 openTool('contents','Timeline');body.append(tabs('contents'),button('Add bookmark',()=>showBookmarks(true),'toolButton primary'));
 if(fetchList)loadContents();
 if(v.item.files.length>1){
   const files=text('div','','toolList');
   v.item.files.forEach((file,i)=>{const b=button('',()=>{quick();v.go(i,0)},'toolRow');b.append(text('strong',file.name.replace(/\.[^.]+$/,'')));
     if(i===v.file)b.setAttribute('aria-current','true');files.append(b)});
   const more=text('details');more.append(text('summary','Files · '+v.item.files.length),files);body.append(more)
 }
 if(!contents.length){body.append(note(contentsStatus||'This file has no chapter list.'));return}
 const list=text('div','','toolList'),current=chapterAt(v.page);
 for(const chapter of contents){
   const b=button('',()=>{quick();v.go(v.file,chapter.page)},'toolRow');
   b.style.paddingLeft=12+Math.max(0,Math.min(4,(chapter.level||1)-1))*14+'px';
   b.append(text('strong',chapter.title),text('small',String(chapter.page+1)));
   if(chapter===current)b.setAttribute('aria-current','true');
   list.append(b)
 }
 body.append(list)
}
function showPages(start){
 const v=view();if(!v.total)return;
 const run=openTool('pages','Timeline'),grid=text('div','','thumbnailGrid'),size=18,startPage=start??Math.floor(v.page/size)*size;
 const controls=text('div','','toolActions'),end=Math.min(startPage+size,v.total);
 const back=button('Previous pages',()=>showPages(startPage-size)),next=button('More pages',()=>showPages(startPage+size));
 back.disabled=startPage===0;next.disabled=end>=v.total;controls.append(back,next);
 body.append(tabs('pages'),button('Add bookmark',()=>showBookmarks(true),'toolButton primary'),grid,controls);
 for(let n=startPage;n<end;n++){
   const b=button('',()=>{quick();v.go(v.file,n)},'pageThumb'),label=text('span',pageLabel(n));b.append(label);
   if(n>=v.page&&n<v.page+v.shown)b.setAttribute('aria-current','true');
   grid.append(b);v.thumbnail(n).then(node=>{
     if(run!==job)return;
     if(node.tagName==='IMG'){node.alt='';b.prepend(node)}
     else{const page=text('span',node.textContent.slice(0,160),'thumbText');page.setAttribute('aria-hidden','true');b.prepend(page)}
   }).catch(()=>{if(run===job)b.prepend(text('span','Preview unavailable','thumbText'))})
 }
}
by('readerTimelineHandle').onclick=()=>drawer.hidden?showContents():quick();
by('readerPanelHandle').onclick=quick;
readerExtras.grab(by('readerTimelineHandle'),quick,()=>showContents());
readerExtras.grab(by('readerPanelHandle'),quick);
function editor(value,save,cancel){
 const form=text('form','','noteForm'),input=text('textarea');
 input.value=value;input.maxLength=4000;input.rows=4;input.placeholder='Add a note (optional)';input.setAttribute('aria-label','Note');
 const row=text('div','','toolActions'),ok=text('button','Save','toolButton primary');
 row.append(button('Cancel',cancel),ok);form.append(input,row);
 form.onsubmit=e=>{e.preventDefault();document.activeElement?.blur();save(input.value.trim())};
 input.onkeydown=e=>{e.stopPropagation();if(e.key==='Enter'&&(e.metaKey||e.ctrlKey))form.requestSubmit()};
 setTimeout(()=>input.focus());return form
}
function showBookmarks(adding=false){
 const v=view(),item=v.item;if(!v.total)return;openTool('bookmarks','Timeline');body.append(tabs('bookmarks'));
 if(adding===true){
   const chapter=chapterAt(v.page),label=[chapter?.title,pageLabel(v.page)].filter(Boolean).join(' · ');
   const mark={item:item.id,file:v.file,page:v.page,count:v.total,place:v.total?v.page/v.total:0,label};
   const box=text('div','','toolCard');
   box.append(text('strong',label),editor('',value=>{bookmarks.add({...mark,text:value});showBookmarks()},()=>showBookmarks()));body.append(box)
 }else body.append(button('Add bookmark on this page',()=>showBookmarks(true),'toolButton primary wide'));
 const rows=bookmarks.of(item.id);
 if(!rows.length&&adding!==true)body.append(note('No bookmarks yet. Add as many as you like, each with its own note. They appear on all your devices.'));
 for(const row of rows){
   const card=text('div','','toolCard'),open=button('',async()=>{
     quick();await v.go(row.file,total=>pageOf(row,total));
     if(row.text)readerExtras.bubble(by('pageMarks'),row.text,100*v.page/Math.max(1,v.total-1))
   },'bookmarkOpen');
   open.append(text('strong',row.label||pageLabel(row.page)),text('small',
     [item.files.length>1?item.files[row.file]?.name.replace(/\.[^.]+$/,''):'',new Date(row.created).toLocaleDateString()].filter(Boolean).join(' · ')));
   card.append(open);if(row.quote)card.append(text('p','“'+row.quote+'”','bookmarkText'));if(row.text)card.append(text('p',row.text,'bookmarkText'));
   const actions=text('div','','toolActions');
   actions.append(button(row.text?'Edit note':'Add note',()=>actions.replaceWith(editor(row.text,value=>{bookmarks.edit(row.id,value);showBookmarks()},()=>showBookmarks()))),
     button('Delete',async()=>{if(!row.text||await ask('Delete this bookmark?','The note is deleted on all your devices.','Delete')){bookmarks.remove(row.id);showBookmarks()}},'toolButton danger'));
   card.append(actions);body.append(card)
 }
}
by('readBookmark').onclick=()=>{if(view().total){if(mode==='bookmarks')quick();else showBookmarks()}};

// ---- Panel by panel (the same detection as in the apps) ----
function findPanels(pixels,width,height,rtl){
 const result=[],dark=(x,y)=>pixels[y*width+x]<235;
 function scan(x0,x1,y0,y1,depth){
   if(depth>=8||result.length>=16)return false;
   const rows=new Uint32Array(height),columns=new Uint32Array(width);let ink=0;
   for(let y=y0;y<y1;y++)for(let x=x0;x<x1;x++)if(dark(x,y)){columns[x]++;rows[y]++;ink++}
   const bounds=(lines,length)=>{
     let first=-1,last=-1;
     for(let i=0;i<lines.length;i++)if(lines[i]*100>length){if(first<0)first=i;last=i}
     return first<0?null:[first,last+1]
   };
   const x=bounds(columns,y1-y0),y=bounds(rows,x1-x0);
   if(!x||!y||x[1]-x[0]<Math.floor(width/8)||y[1]-y[0]<Math.floor(height/10)||ink*50<(x[1]-x[0])*(y[1]-y[0]))return true;
   const split=(lines,[from,to],length)=>{
     let run=0;const minimum=Math.max(2,Math.floor(lines.length/120));
     for(let i=from;i<to;i++){run=lines[i]*200<=length?run+1:0;if(run===minimum)return i}
     return 0
   };
   let cut=split(rows,y,x[1]-x[0]);
   if(cut)return scan(...x,y[0],cut,depth+1)&&scan(...x,cut,y[1],depth+1);
   cut=split(columns,x,y[1]-y[0]);
   if(cut){
     const halves=[[x[0],cut],[cut,x[1]]];if(rtl)halves.reverse();
     return scan(...halves[0],...y,depth+1)&&scan(...halves[1],...y,depth+1)
   }
   // A frame around the whole area hides the gutters inside it: look within the frame once.
   const solid=(a,b,c,d)=>{let n=0;for(let j=c;j<d;j++)for(let i=a;i<b;i++)if(dark(i,j))n++;return n*5>=(b-a)*(d-c)*4};
   let [a,b]=x,[c,d]=y;
   while(b-a>width/4&&d-c>height/4&&solid(a,b,c,c+1)&&solid(a,b,d-1,d)&&solid(a,a+1,c,d)&&solid(b-1,b,c,d)){a++;b--;c++;d--}
   if(a!==x[0]){
     const count=result.length;
     if(scan(a,b,c,d,depth+1)&&result.length>=count+2)return true;
     result.length=count
   }
   result.push({x:x[0]/width,y:y[0]/height,width:(x[1]-x[0])/width,height:(y[1]-y[0])/height});return true
 }
 return scan(0,width,0,height,0)&&result.length>=2?result:[]
}
window.findPanels=findPanels;
const panels=(()=>{
 const stage=by('panelStage'),canvas=stage.querySelector('canvas'),count=stage.querySelector('span');
 let on=false,list=[],index=0,backwards=false,seen='';
 const whole=image=>({image,x:0,y:0,width:1,height:1});
 function detect(image){
   const scale=Math.min(1,512/Math.max(image.naturalWidth,image.naturalHeight)),w=Math.round(image.naturalWidth*scale),h=Math.round(image.naturalHeight*scale);
   if(w<64||h<64)return [whole(image)];
   const small=Object.assign(document.createElement('canvas'),{width:w,height:h}),g=small.getContext('2d',{willReadFrequently:true});
   g.drawImage(image,0,0,w,h);
   const rgba=g.getImageData(0,0,w,h).data,grey=new Uint8Array(w*h);
   for(let i=0;i<grey.length;i++)grey[i]=(rgba[i*4]*299+rgba[i*4+1]*587+rgba[i*4+2]*114)/1000;
   const found=findPanels(grey,w,h,view().rtl);
   return found.length?found.map(p=>({image,...p})):[whole(image)]
 }
 function draw(){
   const p=list[index];if(!p)return;
   const {naturalWidth:w,naturalHeight:h}=p.image,pad=.008;
   const x=Math.max(0,p.x-pad)*w,y=Math.max(0,p.y-pad)*h,right=Math.min(1,p.x+p.width+pad)*w,bottom=Math.min(1,p.y+p.height+pad)*h;
   canvas.width=Math.round(right-x);canvas.height=Math.round(bottom-y);
   canvas.getContext('2d').drawImage(p.image,x,y,right-x,bottom-y,0,0,canvas.width,canvas.height);
   count.textContent=(index+1)+' / '+list.length;
   if(motionOK())canvas.animate([{opacity:.3},{opacity:1}],{duration:180})
 }
 function moved(force=false){
   if(!on)return;
   const v=view(),key=[v.item?.id,v.file,v.page,v.shown].join('/');
   if(!force&&key===seen)return;seen=key;
   const images=v.images();
   if(!images.length){stop();return}
   list=images.flatMap(detect);index=force?Math.min(index,list.length-1):backwards?list.length-1:0;backwards=false;draw()
 }
 function step(delta){
   if(list[index+delta]){index+=delta;draw();return}
   const v=view();if(!v.canTurn(delta))return;
   backwards=delta<0;v.turn(delta)
 }
 function start(){on=true;seen='';stage.hidden=false;by('guidedToggle').checked=true;moved()}
 function stop(){on=false;stage.hidden=true;list=[];by('guidedToggle').checked=false}
 let from=null;
 stage.onpointerdown=e=>from={x:e.clientX,y:e.clientY};
 stage.onclick=e=>{
   if(e.target.closest('button'))return;
   const dx=from?e.clientX-from.x:0;
   const forward=Math.abs(dx)>40?dx<0:e.clientX>innerWidth/2;step(forward!==view().rtl?1:-1)
 };
 stage.querySelector('button').onclick=()=>stop();
 stage.ondblclick=()=>stop();
 return {moved,start,stop,step,get on(){return on},get canvas(){return canvas},get panelIndex(){return index},get panelPage(){return Number(list[index]?.image.dataset.page)}}
})();
sheet.addEventListener('keydown',e=>{
 if(e.target.matches('input,textarea,select'))return;
 if(panels.on&&(e.key==='ArrowLeft'||e.key==='ArrowRight')){
   e.preventDefault();e.stopImmediatePropagation();panels.step((e.key==='ArrowRight')!==view().rtl?1:-1)
 }else if(!e.metaKey&&!e.ctrlKey&&e.key==='b'&&view().total){e.preventDefault();showBookmarks(!here().length)}
},true);
by('guidedToggle').onchange=()=>{if(by('guidedToggle').checked){by('readSettingsClose').click();panels.start()}else panels.stop()};
window.stopPanels=()=>{const on=panels.on;panels.stop();return on};

// ---- Save or share ----
function sharePage(at){
 openTool('share','Save or share panel');
 const detect=node=>{
   if(!(node instanceof HTMLImageElement)||view().item.kind==='ebook')return [];
   const scale=Math.min(1,512/Math.max(node.naturalWidth,node.naturalHeight)),w=Math.round(node.naturalWidth*scale),h=Math.round(node.naturalHeight*scale);
   if(w<64||h<64)return [];
   const canvas=Object.assign(text('canvas'),{width:w,height:h}),g=canvas.getContext('2d',{willReadFrequently:true});
   g.drawImage(node,0,0,w,h);
   const rgba=g.getImageData(0,0,w,h).data,grey=new Uint8Array(w*h);
   for(let i=0;i<grey.length;i++)grey[i]=(rgba[i*4]*299+rgba[i*4+1]*587+rgba[i*4+2]*114)/1000;
   return findPanels(grey,w,h,view().rtl)
 };
 readerExtras.share(body,detect,panels.on?{guided:panels.panelIndex,guidedPage:panels.panelPage}:{at})
}
by('readShare').onclick=()=>{if(view().total)mode==='share'?quick():sharePage()};
// A right click or a long press on a page of a comic opens it for the panel below the pointer.
{
 let timer=0,start=null,opened=0;
 const target=e=>sheet.open&&e.target.closest?.('#paperView,#panelStage')&&view().total&&view().images().length;
 const open=e=>{opened=Date.now();view().release();sharePage({x:e.clientX,y:e.clientY})};
 document.addEventListener('contextmenu',e=>{
   if(!target(e))return;
   e.preventDefault();clearTimeout(timer);
   if(Date.now()-opened>900)open(e)
 },true);
 document.addEventListener('pointerdown',e=>{
   clearTimeout(timer);start=null;
   if(e.pointerType==='mouse'||!e.isPrimary||!target(e))return;
   start=e;timer=setTimeout(()=>{navigator.vibrate?.(12);open(e)},480)
 },true);
 document.addEventListener('pointermove',e=>{if(start&&Math.hypot(e.clientX-start.clientX,e.clientY-start.clientY)>10)clearTimeout(timer)},true);
 for(const name of ['pointerup','pointercancel'])document.addEventListener(name,()=>clearTimeout(timer),true);
 // The finger that is lifted after a long press must not turn the page or close the panel.
 document.addEventListener('click',e=>{if(start&&opened>0&&Date.now()-opened<1500&&e.target.closest?.('#paperView,#panelStage')){e.preventDefault();e.stopPropagation()}},true);
}
// ---- Text of pages, translation and recap ----
async function pageText(page){
 const v=view(),base='/reader/'+v.item.id+'/'+v.file+'/'+page+'?'+(v.layout?'layout='+v.layout:'');
 let result=await fetch(base).then(r=>{if(!r.ok)throw Error('Unable to read this page.');return r.json()});
 // Comics hold no text, so the server recognises it.
 if(result.text.trim().length<8&&v.item.kind!=='ebook')result=await fetch(base+'&ocr=1').then(r=>r.ok?r.json():result);
 return result.text.trim()
}
async function recap(){
 const run=openTool('recap','Previously on'),v=view(),last=v.page;
 if(!('Summarizer' in window)){body.append(note('Recaps are written on your device and need Chrome or Edge on a computer.'));return}
 const out=note('Gathering recent pages …','pageText');body.append(note('Recent events through page '+(last+1)),out);
 try{
   // Created within the click, as the browser asks for it before a first download.
   const options={type:'tldr',length:'long',format:'plain-text',sharedContext:'Summarize only what the excerpt states. Do not add later events.'};
   if(await Summarizer.availability(options)==='unavailable'){out.textContent='On-device recaps are unavailable on this computer.';return}
   const writer=await Summarizer.create({...options,monitor:m=>m.addEventListener('downloadprogress',e=>{if(run===job)out.textContent='Downloading … '+Math.round(e.loaded*100)+'%'})});
   const parts=[];
   for(let n=last;n>=Math.max(0,last-23)&&parts.join('').length<12000;n--){if(run!==job)return;parts.unshift(await pageText(n))}
   const source=parts.join('\n').slice(-12000);
   if(source.replace(/[^\p{L}]/gu,'').length<40){out.textContent='There is too little text on these pages for a recap.';return}
   if(run===job)out.textContent='Writing recap …';
   const result=await writer.summarize(source);if(run===job)out.textContent=result
 }catch{if(run===job)out.textContent='Could not create a recap from these pages. Try again later.'}
}

// ---- Other format of the same title ----
const words=s=>(s||'').normalize('NFKD').replace(/\p{M}/gu,'').toLowerCase().match(/[\p{L}\p{N}]+/gu)?.join(' ')||'';
function counterpart(item){
 if(!['audio','ebook'].includes(item?.kind)||['','unknown','unknown author','various artists'].includes(words(item.author)))return null;
 const found=view().library().filter(o=>o.kind===(item.kind==='audio'?'ebook':'audio')&&words(o.title)===words(item.title)&&words(o.author)===words(item.author));
 return found.length===1?found[0]:null
}
window.switchFormat=async item=>{
 const other=counterpart(item);if(!other)return;
 const done=view().done(item),name=other.kind==='audio'?'audiobook':'book';
 if(await ask('Switch to the '+name+'?','It opens at about '+Math.round(done*100)+'%, estimated from your progress. The exact passage may be slightly before or after.','Switch'))view().openAt(other,done)
};
window.hasOtherFormat=item=>!!counterpart(item);

// ---- Book club: notes to exchange as a file, hidden until you reach them ----
const club=(()=>{
 const key=()=>'aio.club.'+by('user').textContent;
 const read=()=>{try{return JSON.parse(localStorage.getItem(key()))||{name:'',books:{}}}catch{return {name:'',books:{}}}};
 const write=data=>localStorage.setItem(key(),JSON.stringify(data));
 const id=item=>[item.kind,words(item.title),words(item.author)].join('|');
 const valid=(s,limit)=>typeof s==='string'&&s.trim()&&s.length<=limit&&!/[\u0000-\u0009\u000b-\u001f\u007f]/.test(s);
 function open(audioItem,audioLabel,elapsed,length,host){
   const v=view(),item=audioItem?.kind?audioItem:v.item;if(!item)return;
   const data=read(),book=data.books[id(item)]??={furthest:0,notes:[]};
   const progress=Math.min(1,host?(elapsed/(length||1)):(v.file+(v.total?v.page/v.total:0))/item.files.length);
   const place=host?audioLabel:pageLabel(v.page);
   book.furthest=Math.max(book.furthest,progress,v.done(item));write(data);
   if(host)host.replaceChildren();else openTool('club','Book club');
   const root=host||body,redraw=()=>open(audioItem,audioLabel,elapsed,length,host);
   const input=text('textarea');input.rows=3;input.maxLength=500;input.placeholder='Write a note for your friends';input.setAttribute('aria-label','Note');input.onkeydown=e=>e.stopPropagation();
   const add=button('Add note · '+place,()=>{
     if(!valid(input.value,500))return;
     if(book.notes.filter(n=>!n.sender).length>=100)return notify('Note limit reached. Delete some notes first.');
     book.notes.push({id:crypto.randomUUID?.().toUpperCase()||'',progress,label:place,text:input.value.trim()});write(data);redraw()
   },'toolButton primary wide');
   root.append(input,add);
   for(const entry of [...book.notes].sort((a,b)=>a.progress-b.progress)){
     const card=text('div','','toolCard'),visible=!entry.sender||book.furthest>=entry.progress;
     card.append(text('strong',entry.sender||'You'),text('small',visible?entry.label:'Unlocks at '+Math.ceil(entry.progress*100)+'%'));
     if(visible)card.append(text('p',entry.text,'bookmarkText'));
     card.append(button('Delete',()=>{book.notes=book.notes.filter(n=>n!==entry);write(data);redraw()},'toolButton danger'));root.append(card)
   }
   const file=text('input');file.type='file';file.accept='.aioclub';file.hidden=true;
   file.onchange=async()=>{
     try{
       if(file.files[0].size>262144)throw Error('Book club files must be 256 KB or smaller.');
       const data_=JSON.parse(await file.files[0].text());
       if(data_.version!==1||!valid(data_.name,40)||!Array.isArray(data_.notes)||!data_.notes.length||data_.notes.length>100||
         !data_.notes.every(n=>typeof n.id==='string'&&n.progress>=0&&n.progress<=1&&valid(n.label,80)&&valid(n.text,500)))throw Error('Invalid Book club file.');
       if(id(data_.book)!==id(item))throw Error('These notes belong to a different title, author or format.');
       const known=new Set(book.notes.map(n=>n.id));
       book.notes.push(...data_.notes.filter(n=>!known.has(n.id)).map(({id,progress,label,text})=>({id,progress,label,text,sender:data_.name})));write(data);redraw()
     }catch(e){notify(e instanceof SyntaxError?'Invalid Book club file.':e.message)}
   };
   const name=text('input');name.value=data.name;name.placeholder='Your name for friends';name.maxLength=40;name.setAttribute('aria-label','Your name for friends');
   name.onkeydown=e=>e.stopPropagation();name.onchange=()=>{data.name=name.value.trim();write(data)};
   const actions=text('div','','toolActions');
   actions.append(button('Import notes',()=>file.click()),button('Share my notes',()=>{
     const notes=book.notes.filter(n=>!n.sender);
     if(!notes.length)return notify('Write a note first.');
     if(!valid(name.value,40))return notify('Enter your name first. Friends see it on your notes.');
     data.name=name.value.trim();write(data);
     const link=text('a');link.href=URL.createObjectURL(new Blob([JSON.stringify({version:1,book:{title:item.title,author:item.author||'',kind:item.kind},name:data.name,notes})]));
     link.download='Book club.aioclub';link.click();setTimeout(()=>URL.revokeObjectURL(link.href),1000)
   }));
   root.append(note('Exchange notes'),name,actions,file)
 }
 return open
})();

window.showAudioClub=(item,label,elapsed,length)=>{
 const {body}=libraryFeatures.sheet('Book club');club(item,label,elapsed,length,body)
};
// ---- More ----
function more(){
 if(mode==='more')return quick();
 openTool('more','More');by('readMore').setAttribute('aria-expanded','true');
 const v=view(),comic=v.item.kind!=='ebook',list=text('div','','toolList');
 const row=(label,hint,action)=>{const b=button('',action,'toolRow');b.append(text('strong',label),text('small',hint));list.append(b)};
 row('Contents','Chapters and files',showContents);
 row('Bookmarks',quantity(bookmarks.of(v.item.id).length,'bookmark'),showBookmarks);
 if(comic&&v.images().length){
   row('Panel by panel',panels.on?'On':'One panel at a time',()=>{panels.on?panels.stop():panels.start();quick()});

 }
 if(comic&&v.images().length)row('Scroll view','One long strip, for webtoons',()=>{quick();webtoon.open()});
 row('Save or share panel','Full page or detected panel',()=>sharePage());
 row('Search in book','Find text on a page',()=>{openTool('search','Search in book');readerExtras.search(body,(file,page)=>{quick();v.go(file,page)})});
 row(readerExtras.translated?'Show original':'Translate page','In place',()=>{quick();readerExtras.translated?readerExtras.stop():readerExtras.start()});
 row('Previously on','A recap of the recent pages',recap);
 row('Book club','Exchange notes with friends',club);
 row('Quotes','Keep and share favourite lines',()=>{quick();extras.showQuotes(extras.readerMark())});
 if(counterpart(v.item))row('Switch to the audiobook','At about the same place',()=>{quick();switchFormat(v.item)});
 body.append(list)
}
by('readMore').onclick=()=>{if(view().total)more()};
})();
