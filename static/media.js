(() => {
'use strict';
const by=id=>document.getElementById(id);
const library=by('mediaLibrary'), player=by('listenSheet'), reader=by('readSheet'), audio=by('localAudio'), mini=by('miniAudio');
const kinds={audio:'Audiobook',ebook:'Book',comic:'Comic',manga:'Manga'};
const icons={
 close:'M6 6l12 12M6 18L18 6',down:'M5 9l7 7 7-7',left:'M15 5l-7 7 7 7',right:'M9 5l7 7-7 7',
 play:'M7 4L20 12 7 20Z',pause:'M6 5h4v14H6zM14 5h4v14h-4z',
 prev:'M5 5v14M19 5L8 12l11 7z',next:'M19 5v14M5 5l11 7-11 7z',
 refresh:'M20 5v5h-5M20 10a8 8 0 1 0-1 7',
 settings:'M3 7h4m4 0h10M3 17h10m4 0h4M7 7a2 2 0 1 0 4 0 2 2 0 1 0-4 0M13 17a2 2 0 1 0 4 0 2 2 0 1 0-4 0',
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
   label.textContent='15';label.setAttribute('x','12');label.setAttribute('y','15.6');
   label.setAttribute('style','fill:currentColor;stroke:none;text-anchor:middle;font:bold 8px system-ui');svg.append(label)
 }
 el.replaceChildren(svg)
}
document.querySelectorAll('[data-symbol]').forEach(el=>icon(el,el.dataset.symbol));
function animate(el,frames,duration=360){
 if(!motionOK()||!el.animate)return;
 return el.animate(frames,{duration,easing:'cubic-bezier(.18,.79,.25,1)'})
}
function show(sheet){
 if(sheet.open)return;
 sheet.showModal();
 animate(sheet,[{opacity:.15,transform:'translateY(38px) scale(.96)'},{opacity:1,transform:'none'}])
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
for(const sheet of [library,reader,player]){
 sheet.querySelector('[data-dismiss]').onclick=()=>dismiss(sheet);
 sheet.oncancel=e=>{e.preventDefault();dismiss(sheet)}
}
function art(item){
 const node=text('span','','libArt'+(item.kind==='audio'?' square':''));
 node.setAttribute('aria-hidden','true');node.append(text('b',item.title));
 if(item.cover){
   const img=new Image();img.alt='';img.loading='lazy';img.src=item.cover;
   img.onerror=()=>img.remove();node.append(img)
 }
 return node
}
function paint(el,item){
 const hue=Array.from(item.title).reduce((v,c)=>(v*31+c.codePointAt(0))%360,11);
 el.style.setProperty('--tone',hue)
}
function clock(value){
 const t=Math.max(0,Math.floor(value||0)),hours=Math.floor(t/3600);
 return (hours?hours+':':'')+String(Math.floor(t/60)%60).padStart(hours?2:1,'0')+':'+String(t%60).padStart(2,'0')
}
function progressKey(item){return 'aio.media.'+by('user').textContent+'.'+(item.progressKey||item.id)}
function saved(item){
 try{return JSON.parse(localStorage.getItem(progressKey(item)))||{}}catch{return {}}
}
function save(item,file,value){
 if(!item||!Number.isFinite(value))return;
 try{localStorage.setItem(progressKey(item),JSON.stringify({file,value,at:Date.now()}))}catch{}
}
function slider(el,value,max){
 el.max=Math.max(1,max||1);el.value=value||0;
 el.style.setProperty('--played',(100*el.value/el.max)+'%')
}
let collection=[],filter='',loadId=0;
function drawLibrary(){
 const q=by('libSearch').value.toLowerCase().trim();
 const items=collection.filter(b=>(!filter||b.kind===filter)&&[b.title,b.author,b.folder].join(' ').toLowerCase().includes(q));
 const grid=by('libGrid'),resume=by('libResume');grid.replaceChildren();resume.replaceChildren();
 by('libStatus').textContent=!collection.length?'Your library is empty. Imported titles will appear here.':items.length?items.length+' title'+(items.length===1?'':'s'):'No matching titles.';
 const ordered=items.map(b=>[b,saved(b)]).sort((a,b)=>(b[1].at||0)-(a[1].at||0));
 for(const [item,mark] of ordered){
   const card=text('button');paint(card,item);
   const detail=mark.at?(item.kind==='audio'?clock(mark.value):'Page '+(mark.value+1)):'';
   card.append(art(item),text('strong',item.title),text('small',item.author||'Unknown author'),
      text('span',[kinds[item.kind],detail].filter(Boolean).join(' · '),'mKicker'));
   card.onclick=()=>openItem(item);grid.append(card);
   if(!resume.children.length&&mark.at&&!q){
     const ribbon=text('button'),copy=text('span','','resumeCopy'),arrow=text('span');paint(ribbon,item);
     copy.append(text('span',item.kind==='audio'?'Continue listening':'Continue reading','mKicker'),text('strong',item.title),
       text('small',(item.files.length>1?'Part '+(mark.file+1)+' · ':'')+detail));
     icon(arrow,item.kind==='audio'?'play':'right');
     ribbon.append(art(item),copy,arrow);ribbon.onclick=card.onclick;resume.append(ribbon)
   }
 }
}
for(const [kind,label] of Object.entries({'':'All',audio:'Audiobooks',ebook:'Books',comic:'Comics',manga:'Manga'})){
 const b=text('button',label);b.setAttribute('aria-pressed',String(!kind));
 b.onclick=()=>{filter=kind;for(const btn of by('libFilters').children)btn.setAttribute('aria-pressed',String(btn===b));drawLibrary();by('libBody').scrollTop=0};
 by('libFilters').append(b)
}
window.openLibrary=async function(folder){
 const id=++loadId;
 show(library);by('libStatus').textContent='Loading library …';
 by('libResume').replaceChildren();by('libGrid').replaceChildren();
 try{
   const result=await api('/library');
   if(loadId!==id||!library.open)return;
   collection=result.items;
   if(folder){
     const item=collection.find(b=>b.folder===folder);
     if(item){drawLibrary();openItem(item);return}
   }
   drawLibrary()
 }catch(e){if(id===loadId)by('libStatus').textContent=e.message}
};
by('myLibrary').onclick=()=>{by('libSearch').value='';window.openLibrary()};
by('libReload').onclick=()=>window.openLibrary();
by('libSearch').oninput=drawLibrary;
function openItem(item){
 const mark=saved(item),part=item.files[mark.file]?mark.file:0;
 if(item.kind==='audio'){
   show(player);mini.hidden=true;
   if(active?.id!==item.id)startTrack(item,part,mark.value||0);
   else play()
 }else{
   audio.pause();openReader(item,part,mark.value||0)
 }
}
function rates(el){
 for(const n of [.65,.8,1,1.15,1.25,1.5,1.75,2,2.5])el.add(new Option(n+'×',n));
 el.value='1'
}
rates(by('listenRate'));rates(by('readRate'));
let active=null,track=0,sleep=0,lastSaved=0;
function syncAudio(){
 const playing=active&&!audio.paused;
 player.classList.toggle('playing',!!playing);
 for(const id of ['toggleAudio','miniToggle']){
   icon(by(id),playing?'pause':'play');by(id).setAttribute('aria-label',playing?'Pause':'Play')
 }
 if('mediaSession' in navigator)navigator.mediaSession.playbackState=!active?'none':playing?'playing':'paused'
}
function rememberAudio(){
 if(active&&audio.readyState>0)save(active,track,audio.currentTime)
}
function play(){
 if(!active)return;
 audio.play().catch(e=>{if(e.name!=='AbortError')by('playerStatus').textContent='Tap play or check the audio format.'})
}
function toggle(){if(audio.paused)play();else audio.pause()}
function startTrack(item,n,offset=0){
 if(!item?.files[n])return;
 rememberAudio();audio.pause();
 active=item;track=n;lastSaved=0;
 const file=item.files[n];
 paint(player,item);paint(mini,item);
 by('albumArt').replaceChildren(art(item));by('miniArt').replaceChildren(art(item));
 by('miniLabel').textContent=item.title;by('playerTitle').textContent=item.title;by('playerAuthor').textContent=item.author;
 const tracks=by('trackSelect');tracks.replaceChildren(...item.files.map((f,i)=>new Option((i+1)+' · '+f.name,i)));tracks.value=String(n);tracks.hidden=item.files.length===1;
 by('previousTrack').disabled=n===0;by('nextTrack').disabled=n===item.files.length-1;
 by('playerStatus').textContent='Loading …';by('trackTime').textContent=clock(offset);by('trackLeft').textContent='';
 slider(by('trackPosition'),0,1);
 audio.onloadedmetadata=()=>{
   if(offset>0&&offset<audio.duration-1)audio.currentTime=offset;
   audio.playbackRate=Number(by('listenRate').value);
   by('playerStatus').textContent=''
 };
 audio.src=file.url;audio.playbackRate=Number(by('listenRate').value);play();
 if('mediaSession' in navigator&&window.MediaMetadata){
   navigator.mediaSession.metadata=new MediaMetadata({title:item.title,artist:item.author,album:file.name,artwork:item.cover?[{src:item.cover}]:[]})
 }
 animate(by('albumArt').firstChild,[{opacity:.3,transform:'translateX(15px) rotate(3deg)'},{opacity:1,transform:'none'}])
}
function setTimer(){
 clearTimeout(sleep);const minutes=Number(by('sleepTimer').value);
 if(minutes>0)sleep=setTimeout(()=>{audio.pause();by('sleepTimer').value='0';by('playerStatus').textContent='Sleep timer ended'},minutes*60000)
}
function stop(){
 rememberAudio();audio.pause();active=null;audio.onloadedmetadata=null;
 audio.removeAttribute('src');audio.load();mini.hidden=true;by('sleepTimer').value='0';setTimer();
 if('mediaSession' in navigator)navigator.mediaSession.metadata=null;
 syncAudio();dismiss(player)
}
function seek(delta){if(active&&Number.isFinite(audio.duration))audio.currentTime=Math.max(0,Math.min(audio.duration,audio.currentTime+delta))}
audio.ontimeupdate=()=>{
 if(!active||!Number.isFinite(audio.duration))return;
 slider(by('trackPosition'),audio.currentTime,audio.duration);
 mini.style.setProperty('--played',by('trackPosition').style.getPropertyValue('--played'));
 by('trackTime').textContent=clock(audio.currentTime);
 by('trackLeft').textContent='−'+clock(audio.duration-audio.currentTime);
 if(Date.now()-lastSaved>3000){rememberAudio();lastSaved=Date.now()}
};
audio.onplaying=()=>{syncAudio();by('playerStatus').textContent=''};
audio.onpause=()=>{syncAudio();rememberAudio()};
audio.onended=()=>{
 if(by('sleepTimer').value==='-1'){by('sleepTimer').value='0';return}
 if(active?.files[track+1])startTrack(active,track+1);
 else by('playerStatus').textContent='Finished'
};
audio.onerror=()=>{if(active)by('playerStatus').textContent='Audio unavailable. Check your session or file format.'};
by('toggleAudio').onclick=by('miniToggle').onclick=toggle;
by('miniStop').onclick=by('playerStop').onclick=stop;
by('trackSelect').onchange=e=>startTrack(active,Number(e.target.value));
by('trackPosition').oninput=e=>{if(audio.readyState)audio.currentTime=Number(e.target.value)};
by('listenRate').onchange=e=>audio.playbackRate=Number(e.target.value);
by('sleepTimer').onchange=setTimer;
by('previousTrack').onclick=()=>startTrack(active,track-1);
by('nextTrack').onclick=()=>startTrack(active,track+1);
by('back15').onclick=()=>seek(-15);by('forward15').onclick=()=>seek(15);
by('expandAudio').onclick=()=>{mini.hidden=true;show(player)};
player.onclose=()=>{
 if(library.open)drawLibrary();
 if(!active)return;
 if(library.open)library.close();
 if(by('activityDialog').open)by('activityDialog').close();
 mini.hidden=false;animate(mini,[{opacity:0,translate:'0 14px'},{opacity:1,translate:'0 0'}])
};
if('mediaSession' in navigator){
 for(const [key,fn] of Object.entries({play,pause:()=>audio.pause(),nexttrack:by('nextTrack').onclick,
   previoustrack:by('previousTrack').onclick,seekbackward:()=>seek(-15),seekforward:()=>seek(15),
   seekto:e=>{if(active&&Number.isFinite(e.seekTime))audio.currentTime=e.seekTime}})){
   try{navigator.mediaSession.setActionHandler(key,fn)}catch{}
 }
}

const paper=by('paper'),position=by('pageSlider'),status=by('readerStatus'),voice=by('speakPage');
let reading,part,page,total,data,revision=0,speech=0,speaking=false;
const rtl=()=>by('readDirection').value==='rtl';
function stopSpeech(){
 speech++;
 if(speaking)window.speechSynthesis?.cancel();
 speaking=false;voice.lastElementChild.textContent='Read aloud';status.textContent=''
}
function controls(){
 const backwards=rtl();
 for(const [id,delta] of [['pageLeft',backwards?1:-1],['pageRight',backwards?-1:1]]){
   const b=by(id);
   b.disabled=!data||page+delta<0||page+delta>=total;
   b.setAttribute('aria-label',delta>0?'Next page':'Previous page');
   b.onclick=()=>loadPage(page+delta)
 }
 position.dir=backwards?'rtl':'ltr';position.disabled=voice.disabled=!data;
 slider(position,page+1,total);
 by('pageCount').textContent=data?(page+1)+' / '+total:'—'
}
function openReader(item,index,n){
 reading=item;part=index;page=total=0;
 by('readTitle').textContent=item.title;
 by('readFiles').replaceChildren(...item.files.map((file,i)=>new Option(file.name,i)));
 by('readFiles').value=String(index);
 by('readDirection').value=item.kind==='manga'?'rtl':'ltr';
 by('readLanguage').value='auto';
 by('readZoom').value=paper.dataset.zoom='fit';
 by('readSettings').hidden=true;by('readOptions').setAttribute('aria-expanded','false');
 paper.replaceChildren();show(reader);loadPage(n)
}
const pageUrl=n=>'/reader/'+reading.id+'/'+part+'/'+n;
async function getPage(url){
 const response=await fetch(url);
 if(!response.ok)throw Error(response.status===401?'Sign in again.':'Unable to read this page.');
 return response.json()
}
async function loadPage(n,continueVoice=false){
 const rev=++revision,dir=(n>=page?1:-1)*(rtl()?-1:1);
 stopSpeech();data=null;controls();status.textContent='Loading page …';
 try{
   const result=await getPage(pageUrl(n));
   if(rev!==revision)return;
   let node;
   if(result.image){
     node=new Image();node.alt='Page '+(n+1);node.src=result.image;await node.decode()
   }else node=text('article',result.text);
   if(rev!==revision)return;
   data=result;total=data.count;page=n;controls();save(reading,part,page);
   paper.replaceChildren(node);by('paperView').scrollTo(0,0);
   animate(node,[{opacity:.35,transform:'perspective(900px) translateX('+dir*16+'px) rotateY('+dir*9+'deg)'},{opacity:1,transform:'none'}],290);
   status.textContent='';
   if(continueVoice)readAloud()
 }catch(e){
   if(rev!==revision)return;
   if(n>0&&!paper.childElementCount)return loadPage(0);
   paper.replaceChildren();status.textContent='';const link=text('a','Download file');
   link.href=reading.files[part].url;link.download=reading.files[part].name;
   const box=text('div','Page unavailable. ');box.append(link);paper.append(box)
 }
}
async function readAloud(){
 if(speaking)return stopSpeech();
 if(!data)return;
 if(!window.speechSynthesis){status.textContent='Read aloud is unavailable in this browser.';return}
 const id=++speech;
 speaking=true;voice.lastElementChild.textContent='Stop';
 let lang=by('readLanguage').value;
 if(lang==='auto')lang=reading.language||navigator.language;
 lang=({eng:'en',deu:'de',jpn:'ja',fra:'fr',spa:'es',ita:'it'})[lang]||lang;
 try{
   let content=data.text;
   if(!content.trim()&&data.image){
     status.textContent='Recognizing text …';
     content=(await getPage(pageUrl(page)+'?ocr=1&lang='+encodeURIComponent(lang))).text
   }
   if(id!==speech)return;
   if(!content.trim())throw Error('No readable text on this page.');
   status.textContent='Reading aloud';
   const chunks=content.match(/[\s\S]{1,190}(?:[.?!。\s]|$)|[\s\S]{1,190}/gu);
   let i=0;
   function next(){
     if(id!==speech)return;
     if(i===chunks.length){
       if(page+1<total)loadPage(page+1,true);
       else stopSpeech();
       return
     }
     const line=new SpeechSynthesisUtterance(chunks[i++]);
     line.lang=lang;line.rate=Number(by('readRate').value);
     line.onend=next;
     line.onerror=()=>{if(id===speech){stopSpeech();status.textContent='Check your device’s speech voices.'}};
     window.speechSynthesis.speak(line)
   }
   next()
 }catch(e){if(id===speech){stopSpeech();status.textContent=e.message}}
}
voice.onclick=readAloud;
by('readLanguage').onchange=stopSpeech;
by('readDirection').onchange=controls;
by('readZoom').onchange=e=>paper.dataset.zoom=e.target.value;
by('readOptions').onclick=()=>{
 const settings=by('readSettings');settings.hidden=!settings.hidden;
 by('readOptions').setAttribute('aria-expanded',String(!settings.hidden))
};
by('readFiles').onchange=e=>{part=Number(e.target.value);paper.replaceChildren();loadPage(0)};
position.oninput=()=>{slider(position,position.value,total);by('pageCount').textContent=position.value+' / '+total};
position.onchange=()=>loadPage(Number(position.value)-1);
reader.onkeydown=e=>{
 if(e.target.matches('select,input'))return;
 if(e.key==='ArrowRight'||e.key==='ArrowLeft'){e.preventDefault();by('page'+e.key.slice(5)).click()}
};
let touch;
paper.ontouchstart=e=>touch=e.touches.length===1?e.touches[0]:null;
paper.ontouchend=e=>{
 if(!touch||paper.dataset.zoom!=='fit')return;
 const p=e.changedTouches[0],x=p.clientX-touch.clientX;
 if(Math.abs(x)>Math.max(48,2*Math.abs(p.clientY-touch.clientY)))by(x<0?'pageRight':'pageLeft').click();
 touch=null
};
reader.onclose=()=>{revision++;stopSpeech();paper.replaceChildren();reading=data=null;drawLibrary()};
window.addEventListener('pagehide',()=>{rememberAudio();stopSpeech()});
window.addEventListener('mediaLogout',()=>{
 ++loadId;++revision;stopSpeech();stop();collection=[];
 for(const sheet of [reader,player,library])if(sheet.open)sheet.close();
 by('libSearch').value='';by('libFilters').firstChild.click()
});
})();
