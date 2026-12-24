/* Playback and reading coverage stays on the device that actually saw/heard it. */
const completion=(()=>{
 const key=item=>'aio.coverage.'+$('user').textContent+'.'+item.id;
 const read=item=>{try{return JSON.parse(localStorage.getItem(key(item)))||{}}catch{return {}}};
 const write=(item,value)=>{try{localStorage.setItem(key(item),JSON.stringify(value))}catch{}};
 function merge(ranges,from,to){
   const parts=[...ranges,[from,to]].sort((a,b)=>a[0]-b[0]),out=[];
   for(const part of parts){
     const last=out.at(-1);
     if(last&&part[0]<=last[1]+1e-8)last[1]=Math.max(last[1],part[1]);else out.push([...part])
   }
   return out
 }
 const covered=ranges=>ranges.reduce((n,[a,b])=>n+b-a,0);
 function reading(item,file,page,count,shown){
   const data=read(item),files=data.read??={},ranges=files[file]||[];
   files[file]=merge(ranges,page/count,Math.min(1,(page+shown)/count));write(item,data)
 }
 function readEnough(item,counts){
   const files=read(item).read||{},total=counts.reduce((sum,n)=>sum+n,0);
   return total<5||counts.reduce((sum,n,i)=>sum+Math.round(n*covered(files[i]||[])),0)>=total*.6
 }
 function audio(item,file,from,to,length){
   if(!(to>from&&length>0))return;
   const data=read(item),files=data.audio??={},entry=files[file]??={length,ranges:[]};
   entry.length=length;entry.ranges=merge(entry.ranges,Math.max(0,from),Math.min(length,to));write(item,data)
 }
 function listened(item,total){
   const rows=Object.values(read(item).audio||{}),known=rows.reduce((n,r)=>n+r.length,0);
   return (total>0||rows.length===item.files.length)&&rows.reduce((n,r)=>n+covered(r.ranges),0)>=(total||known)*.5
 }
 return {reading,readEnough,audio,listened}
})();
const readerExtras=(()=>{
 const sheet=$('readSheet'),paper=$('paper'),status=$('translationStatus'),toggle=$('translationToggle');
 const view=()=>window.readerView;
 const languages=[['de','German'],['en','English'],['fr','French'],['es','Spanish'],['it','Italian'],['pt','Portuguese'],['nl','Dutch'],['pl','Polish'],
   ['tr','Turkish'],['ru','Russian'],['uk','Ukrainian'],['ar','Arabic'],['ja','Japanese'],['ko','Korean'],['zh','Chinese']];
 let enabled=false,controller,originals=new Map(),unavailable=false;
 const selected=()=>$('translationLang').value;
 const readerKey=()=>{const v=view();return [v.item?.id,v.file,v.page,v.layout].join('/')};
 const wait=(ms,signal)=>new Promise(resolve=>{
   const done=()=>{clearTimeout(timer);signal.removeEventListener('abort',done);resolve()};
   const timer=setTimeout(done,ms);signal.addEventListener('abort',done,{once:true})
 });
 for(const [code,label] of languages)$('translationLang').add(new Option(label,code));
 $('translationLang').onchange=()=>{
   const v=view();if(!v.item)return;
   profilePrefs.set('reader.'+v.item.kind,{...profilePrefs.reader(v.item.kind),translateTo:selected()});
   if(enabled)translate()
 };
 function configure(item){$('translationLang').value=profilePrefs.reader(item.kind).translateTo;if(!$('translationLang').value)$('translationLang').value='de'}
 function state(){
   toggle.setAttribute('aria-pressed',String(enabled));toggle.setAttribute('aria-label',enabled?'Show original':'Translate page');toggle.title=toggle.getAttribute('aria-label');
 $('translationSetting').checked=enabled
 }
 function cancel(){controller?.abort();controller=null;status.hidden=true}
 function restore(){
   for(const [node,original] of originals)if(node.isConnected)node.replaceWith(original);
   originals.clear()
 }
 function stop(){enabled=false;cancel();restore();state();document.dispatchEvent(new Event('readerArtwork'))}
 function start(){
   if(!view().total||unavailable){state();return}
   enabled=true;state();translate()
 }
 toggle.onclick=$('translationSetting').onchange=()=>enabled?stop():start();
 async function translate(){
   cancel();restore();if(!enabled||!view().total||!sheet.open)return;
   const v=view(),key=readerKey(),lang=selected(),run=new AbortController();controller=run;
   status.hidden=false;status.textContent='Translating page …';
   try{
     const nodes=v.nodes();
     await Promise.all(nodes.map(async original=>{
       const page=Number(original.dataset.page),query=new URLSearchParams({lang,w:v.width});
       if(v.layout)query.set('layout',v.layout);
       const url='/reader/'+v.item.id+'/'+v.file+'/'+page+'/translated?'+query;
       while(!run.signal.aborted){
         const response=await fetch(url,{signal:run.signal});
         if(response.status===404){unavailable=true;stop();return}
         const result=await response.json().catch(()=>({}));
         if(response.status===202){
           status.textContent='Downloading language model … '+Math.round((result.preparing||0)*100)+'%';
           await wait(2000,run.signal);continue
         }
         if(!response.ok)throw Error(result.error||'This page could not be translated.');
         if(result.translated===false)return;
         const replacement=original.cloneNode(false);
         if(result.image&&replacement instanceof HTMLImageElement){
           replacement.src=result.image;await replacement.decode()
         }else if(result.text&&replacement.tagName==='ARTICLE')replacement.textContent=result.text;
         else return;
         if(readerKey()===key&&!run.signal.aborted&&original.isConnected){
           originals.set(replacement,original);original.replaceWith(replacement)
         }
         return
       }
     }));
     if(run.signal.aborted)return;
     status.hidden=true;document.dispatchEvent(new Event('readerArtwork'))
   }catch(error){
     if(!run.signal.aborted){run.abort();status.hidden=false;status.textContent=error.message}
   }
 }
 document.addEventListener('readerPage',()=>{originals.clear();if(enabled)translate()});
 document.addEventListener('readerClosed',()=>{stop();unavailable=false});
 function search(body,go){
   const v=view(),item=v.item,file=v.file,layout=v.layout,form=text('form','','toolActions'),input=text('input'),results=text('div','','toolList');
   input.type='search';input.minLength=2;input.maxLength=100;input.required=true;input.placeholder='Find on a page';input.setAttribute('aria-label','Search in book');
   const submit=text('button','Search','toolButton primary');form.append(input,submit);body.append(form,results);
   let request;
   form.onsubmit=async e=>{
     e.preventDefault();request?.abort();const run=new AbortController();request=run;
     const q=input.value.trim();if(q.length<2)return;
     results.replaceChildren(text('p','Searching …','toolNote'));
     try{
       let response;
       if(navigator.onLine&&!offlineTitles.locked()){
         const params=new URLSearchParams({q,layout});
         response=await fetch('/reader/'+item.id+'/'+file+'/search?'+params,{signal:run.signal})
       }
       if(!form.isConnected)return;
       const imageOnly=['comic','manga'].includes(item.kind)&&item.files[file]?.ext==='cbz';
       if(response?.status===415||!response&&imageOnly){results.replaceChildren(text('p','This file has no searchable text.','toolNote'));return}
       if(response&&!response.ok&&response.status!==404)throw Error('Could not search this book. Try again.');
       const {hits,more}=response?.ok?await response.json():await v.searchLocal(q,run.signal);
       if(run.signal.aborted||!form.isConnected)return;
       results.replaceChildren(...hits.map(hit=>{
         const row=text('button','','toolRow searchHit');row.type='button';
         const snippet=text('span',hit.before);snippet.append(text('mark',hit.match),document.createTextNode(hit.after));
         row.append(text('strong','Page '+(hit.page+1)),snippet);row.onclick=()=>go(file,hit.page);return row
       }));
       if(!hits.length||more)results.append(text('p',more?'Refine your query to see more results.':'No matches.','toolNote'))
     }catch(error){if(!run.signal.aborted)results.replaceChildren(text('p',error.message,'toolNote'))}
   };
   input.focus()
 }
 function grab(handle,close,open){
   let down,skip=false;
   handle.addEventListener('pointerdown',e=>{down={y:e.clientY,id:e.pointerId};skip=false;handle.setPointerCapture?.(e.pointerId)});
   handle.addEventListener('pointerup',e=>{
     if(down?.id!==e.pointerId)return;
     const distance=e.clientY-down.y;down=null;
     if(distance>24){skip=true;close()}else if(distance< -24&&open){skip=true;open()}
   });
   handle.addEventListener('pointercancel',()=>{down=null});
   handle.addEventListener('click',e=>{if(skip){e.preventDefault();e.stopImmediatePropagation();skip=false}},true)
 }
 function flag(container,percent,label,action,note,bookmark=false){
   const b=text('button','','timelineTick'+(bookmark?' saved':''));
   b.type='button';b.style.left=Math.max(0,Math.min(100,percent))+'%';b.title=label;b.setAttribute('aria-label',label);
   b.onclick=()=>{action();if(note)bubble(container,note,percent)};container.append(b);return b
 }
 function bubble(container,note,percent){
   container.querySelector('.timelineBubble')?.remove();
   const b=text('span',note,'timelineBubble glass');b.style.left=Math.max(13,Math.min(87,percent))+'%';b.setAttribute('role','status');
   container.append(b);setTimeout(()=>b.remove(),4500)
 }
 function noteForm(value,save,cancel){
   const form=text('form','','noteForm'),input=text('textarea'),actions=text('div','','actions');
   input.value=value;input.placeholder='Add a note (optional)';input.setAttribute('aria-label','Note');input.maxLength=4000;
   const back=text('button','Cancel','btn');back.type='button';back.onclick=cancel;
   actions.append(back,text('button','Save','btn primary'));form.append(input,actions);
   form.onsubmit=e=>{e.preventDefault();save(input.value.trim())};return form
 }
 function canvasFor(node,box,tone){
   const image=node instanceof HTMLImageElement;
   const source=text('canvas');
   if(image){
     const iw=node.naturalWidth,ih=node.naturalHeight,area=box||{x:0,y:0,width:1,height:1};
     source.width=Math.max(1,Math.round(iw*area.width));source.height=Math.max(1,Math.round(ih*area.height));
     source.getContext('2d').drawImage(node,iw*area.x,ih*area.y,source.width,source.height,0,0,source.width,source.height)
   }else{
     const font=Number($('textSize').value)||17,style=getComputedStyle(node),width=Math.max(280,Math.round(node.clientWidth||420)),scale=2;
     const g=source.getContext('2d'),lines=[];
     g.font=font+'px '+style.fontFamily;
     for(const line of node.textContent.split('\n')){
       let row='';
       for(const word of line.split(/\s+/)){
         if(row&&g.measureText(row+' '+word).width>width-36){lines.push(row);row=word}else row+=(row?' ':'')+word
       }
       lines.push(row)
     }
     const height=Math.max(220,lines.length*font*1.6+36);
     source.width=width*scale;source.height=height*scale;g.scale(scale,scale);
     g.fillStyle=tone==='night'?'#16161a':tone==='warm'?'#f2dfb6':'#f6f2e9';g.fillRect(0,0,width,height);
     g.fillStyle=tone==='night'?'#e4ded5':'#25221d';g.font=font+'px '+style.fontFamily;
     lines.forEach((line,i)=>g.fillText(line,18,24+i*font*1.6,width-36))
   }
   return source
 }
 function emptyBubbles(canvas){
   const out=text('canvas'),ratio=Math.min(1,1000/Math.max(canvas.width,canvas.height)),w=Math.round(canvas.width*ratio),h=Math.round(canvas.height*ratio);
   out.width=w;out.height=h;
   const g=out.getContext('2d',{willReadFrequently:true});g.drawImage(canvas,0,0,w,h);
   const pixels=g.getImageData(0,0,w,h),a=pixels.data,visited=new Uint8Array(w*h),queue=new Int32Array(w*h);
   const light=i=>a[i*4]>226&&a[i*4+1]>226&&a[i*4+2]>226&&a[i*4+3]>230;
   const include=(i,tail)=>{if(!visited[i]&&light(i)){visited[i]=1;queue[tail++]=i}return tail};
   let hits=0;
   for(let i=0;i<visited.length;i++){
     if(visited[i]||!light(i))continue;
     let front=0,tail=include(i,0),l=w,r=0,t=h,b=0;
     while(front<tail){
       const pixel=queue[front++],x=pixel%w,y=Math.floor(pixel/w);
       l=Math.min(l,x);r=Math.max(r,x);t=Math.min(t,y);b=Math.max(b,y);
       if(x>0)tail=include(pixel-1,tail);if(x+1<w)tail=include(pixel+1,tail);
       if(y>0)tail=include(pixel-w,tail);if(y+1<h)tail=include(pixel+w,tail)
     }
     const rw=r-l+1,rh=b-t+1;
     if(tail<100||rw<19||rh<12||l===0||t===0||r===w-1||b===h-1||rw>w*.7||rh>h*.38||tail/(rw*rh)<.48)continue;
     const boundary=new Uint8Array(rw*rh);
     for(let q=0;q<tail;q++){const p=queue[q];boundary[(Math.floor(p/w)-t)*rw+p%w-l]=1}
     const open=new Uint8Array(rw*rh),voids=new Int32Array(rw*rh);
     let n=0,pos=0;
     const push=i=>{if(!boundary[i]&&!open[i]){open[i]=1;voids[n++]=i}};
     for(let x=0;x<rw;x++){push(x);push((rh-1)*rw+x)}
     for(let y=0;y<rh;y++){push(y*rw);push(y*rw+rw-1)}
     while(pos<n){
       const p=voids[pos++],x=p%rw,y=Math.floor(p/rw);
       if(x)push(p-1);if(x+1<rw)push(p+1);if(y)push(p-rw);if(y+1<rh)push(p+rw)
     }
     let ink=0;
     for(let p=0;p<open.length;p++)if(!open[p]&&!boundary[p])ink++;
     if(ink<5||ink>tail*.38)continue;
     for(let p=0;p<open.length;p++)if(!open[p]){
       const j=((t+Math.floor(p/rw))*w+l+p%rw)*4;a[j]=a[j+1]=a[j+2]=255;a[j+3]=255
     }
     hits++
   }
   if(!hits)return null;
   g.putImageData(pixels,0,0);return out
 }
 // `guided` is the panel on screen in panel by panel; `at` the point that was pressed on the page.
 function share(body,detector,{guided=-1,guidedPage,at}={}){
   const v=view(),nodes=v.nodes().sort((a,b)=>Number(a.dataset.page)-Number(b.dataset.page));
   if(!nodes.length){body.append(text('p','The page is still loading.','toolNote'));return}
   const pages=text('div','','segments'),panels=text('div','','chipRow'),label=text('label','','switchRow'),empty=text('input'),preview=text('canvas','','sharePreview'),message=text('p','','toolNote'),actions=text('div');
   pages.setAttribute('role','group');pages.setAttribute('aria-label','Page');panels.setAttribute('role','group');panels.setAttribute('aria-label','Panel');
   preview.setAttribute('aria-label','Export preview');preview.setAttribute('role','img');message.setAttribute('role','status');
   empty.type='checkbox';empty.setAttribute('role','switch');label.append(text('span','Empty speech bubbles'),empty);
   const inside=(box,x,y)=>x>=box.left&&x<=box.right&&y>=box.top&&y<=box.bottom;
   let page=Math.max(0,nodes.findIndex(node=>at?inside(node.getBoundingClientRect(),at.x,at.y):Number(node.dataset.page)===guidedPage)),chosen=-1;
   const choice=(root,label,on,action)=>{const b=text('button',label);b.type='button';b.setAttribute('aria-pressed',String(on));b.onclick=action;root.append(b)};
   let boxes=[];
   // The detected panel below a point of the page, else the whole page.
   function panelAt(node){
     const box=node.getBoundingClientRect(),x=(at.x-box.left)/box.width,y=(at.y-box.top)/box.height;
     return boxes.findIndex(p=>x>=p.x&&x<=p.x+p.width&&y>=p.y&&y<=p.y+p.height)
   }
   function options(first){
     const node=nodes[page];boxes=detector(node);
     chosen=!first?-1:at?panelAt(node):guided<boxes.length?guided:-1;
     pages.hidden=nodes.length===1;pages.replaceChildren();
     nodes.forEach((node,i)=>choice(pages,'Page '+(Number(node.dataset.page)+1),i===page,()=>{page=i;options()}));
     draw()
   }
   function draw(){
     const node=nodes[page],tone=paper.dataset.tone;
     panels.hidden=!boxes.length;panels.replaceChildren();
     choice(panels,'Full page',chosen<0,()=>{chosen=-1;draw()});
     boxes.forEach((_,i)=>choice(panels,'Panel '+(i+1),i===chosen,()=>{chosen=i;draw()}));
     try{
       const src=canvasFor(node,boxes[chosen],tone),image=node instanceof HTMLImageElement,edited=empty.checked&&image?emptyBubbles(src):null;
       label.hidden=!image;message.textContent=empty.checked&&image&&!edited?'No enclosed speech bubbles were detected.':'';
       const output=edited||src,g=preview.getContext('2d');
       preview.width=output.width;preview.height=output.height;
       if(image&&tone==='night')g.filter='invert(.91) hue-rotate(180deg)';
       if(image&&tone==='warm'){g.fillStyle='#f4ead5';g.fillRect(0,0,preview.width,preview.height);g.globalCompositeOperation='multiply'}
       g.drawImage(output,0,0);g.filter='none';g.globalCompositeOperation='source-over';
       const name=(v.item.title.replace(/[^\p{L}\p{N}]+/gu,' ').trim().slice(0,80)||'AIOBooks')+' – '+(Number(node.dataset.page)+1)+'.png';
       actions.replaceChildren(libraryFeatures.exportButtons(preview,name,message))
     }catch{message.textContent='Couldn’t load the full page.';actions.replaceChildren()}
   }
   empty.onchange=draw;
   body.append(pages,preview,panels,label,actions,message);options(true)
 }
 return {start,stop,configure,search,share,grab,flag,bubble,noteForm,get translated(){return enabled}}
})();
