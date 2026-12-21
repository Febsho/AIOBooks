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
for(const sheet of [by('editBook'),reader,player]){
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
// Pick the dominant colours of the poster; dark enough for white text on top.
const palettes=new Map();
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
 let items=collection.filter(b=>(!filter||b.kind===filter)&&[b.title,b.author,b.folder].join(' ').toLowerCase().includes(q));
 const sort=by('libSort').value,facet=by('facet'),old=facet.value;
 const groups=b=>(sort==='author'?b.author:b.facets?.[sort]||'').split(',').map(x=>x.trim()).filter(Boolean);
 const options=[...new Set(items.flatMap(groups))].sort((a,b)=>a.localeCompare(b));
 facet.hidden=!options.length;
 facet.replaceChildren(new Option('All groups',''),...options.map(x=>new Option(x,x)));
 if(options.includes(old)){facet.value=old;items=items.filter(i=>groups(i).includes(old))}
 const grid=by('libGrid'),resume=by('libResume');grid.replaceChildren();resume.replaceChildren();
 by('libStatus').textContent=!collection.length?'Your library is empty. Imported titles will appear here.':items.length?items.length+' title'+(items.length===1?'':'s'):'No matching titles.';
 const ordered=items.map(b=>[b,saved(b)]).sort((a,b)=>sort?(groups(a[0])[0]||'').localeCompare(groups(b[0])[0]||'')||a[0].title.localeCompare(b[0].title,undefined,{numeric:true}):(b[1].at||0)-(a[1].at||0));
 for(const [item,mark] of ordered){
   const card=text('button');paint(card,item);
   const detail=mark.at?(item.kind==='audio'?clock(mark.value):'Page '+(mark.value+1)):'';
   card.append(art(item),text('strong',item.title),text('small',(sort&&groups(item)[0])||item.author||'Unknown author'),
      text('span',[kinds[item.kind],detail].filter(Boolean).join(' · '),'mKicker'));
   card.onclick=()=>openItem(item);
   card.oncontextmenu=e=>{e.preventDefault();edit(item)};
   const wrapper=text('div','','libItem'),more=text('button','•••','editItem');
   more.setAttribute('aria-label','Edit metadata for '+item.title);more.onclick=()=>edit(item);
   wrapper.append(card,more);grid.append(wrapper);
   if(!resume.children.length&&mark.at&&!q&&!sort){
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
 if(by('activityDialog').open)by('activityDialog').close();
 setView('My Library');by('libStatus').textContent='Loading library …';
 by('libResume').replaceChildren();by('libGrid').replaceChildren();
 try{
   const result=await api('/library');
   if(loadId!==id||library.hidden)return;
   collection=result.items;
   if(folder){
     const item=collection.find(b=>b.folder===folder);
     if(item){drawLibrary();openItem(item);return}
   }
   drawLibrary()
 }catch(e){if(id===loadId)by('libStatus').textContent=e.message}
};
by('libSort').onchange=by('facet').onchange=drawLibrary;
by('libReload').onclick=()=>window.openLibrary();
by('libSearch').oninput=drawLibrary;
function openItem(item){
 tick();record(item);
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
rates(by('listenRate'));rates(by('readRate'));rates(by('miniRate'));
by('miniSleep').replaceChildren(...[...by('sleepTimer').options].map(o=>o.cloneNode(true)));
let active=null,track=0,sleep=0,lastSaved=0;
function syncAudio(){
 const playing=active&&!audio.paused;
 player.classList.toggle('playing',!!playing);
 by('miniPrevious').disabled=by('previousTrack').disabled;by('miniNext').disabled=by('nextTrack').disabled;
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
function startTrack(item,n,offset=0,autoplay=true){
 if(!item?.files[n])return;
 rememberAudio();audio.pause();
 if(active!==item)inspectAudio(item);
 active=item;track=n;lastSaved=0;
 const file=item.files[n];
 paint(player,item);paint(mini,item);tintFrom(player,item.cover);tintFrom(mini,item.cover);
 by('albumArt').replaceChildren(art(item));by('miniArt').replaceChildren(art(item));
 by('miniLabel').textContent=item.title;by('playerTitle').textContent=item.title;by('playerAuthor').textContent=item.author;
 if(!timeline)by('trackSelect').value=String(n);
 by('previousTrack').disabled=n===0;by('nextTrack').disabled=n===item.files.length-1;
 by('playerStatus').textContent='Loading …';if(!timeline)by('chapterName').textContent='Part '+(n+1);by('bookLeft').textContent='';by('trackTime').textContent=clock(offset);by('trackLeft').textContent='';
 slider(by('trackPosition'),0,1);
 audio.onloadedmetadata=()=>{
   if(offset>0&&offset<audio.duration)audio.currentTime=offset;
   audio.playbackRate=Number(by('listenRate').value);
   by('playerStatus').textContent=''
 };
 audio.src=file.url;audio.playbackRate=Number(by('listenRate').value);if(autoplay)play();
 if('mediaSession' in navigator&&window.MediaMetadata){
   navigator.mediaSession.metadata=new MediaMetadata({title:item.title,artist:item.author,album:file.name,artwork:item.cover?[{src:item.cover}]:[]})
 }
 animate(by('albumArt').firstChild,[{opacity:.3,transform:'translateX(15px) rotate(3deg)'},{opacity:1,transform:'none'}])
}
function setTimer(){
 clearTimeout(sleep);const minutes=Number(by('sleepTimer').value);
 if(minutes>0)sleep=setTimeout(()=>{audio.pause();by('sleepTimer').value=by('miniSleep').value='0';by('playerStatus').textContent='Sleep timer ended'},minutes*60000)
}
function stop(){
 tick();rememberAudio();audio.pause();active=null;audio.onloadedmetadata=null;
 audio.removeAttribute('src');audio.load();mini.hidden=true;by('sleepTimer').value=by('miniSleep').value='0';setTimer();
 if('mediaSession' in navigator)navigator.mediaSession.metadata=null;
 syncAudio();dismiss(player)
}
let timeline=null;
function chapterTitle(title,i){
 let name=(title||'').replace(/\.[a-z0-9]{2,4}$/i,'').replace(/_/g,' ').replace(/^(?:(?:chapter|part|track|kapitel|disc)\s*)?\d+[\s.:-]*/i,'').trim();
 if(name.length>55||name.toLowerCase()===active.title.toLowerCase())name='';
 return 'Chapter '+(i+1)+(name?' · '+name:'')
}
let scrubbing=null;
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
function drawChapterList(){
 const list=by('chapterSheetList'),select=by('trackSelect'),now=+select.value;
 list.replaceChildren(...[...select.options].map((option,i)=>{
   const row=text('button'),label=option.textContent.replace(/^Chapter \d+ · /,'');
   row.type='button';row.setAttribute('aria-current',String(i===now));
   row.append(text('span',i+1),text('strong',label),text('small',timeline?clock(section(i).length):''));
   row.onclick=()=>{by('chapterSheet').hidden=true;changeChapter(i)};
   return row
 }));
 list.children[now]?.scrollIntoView({block:'center'})
}
by('chapterButton').onclick=()=>{by('chapterSheet').hidden=false;drawChapterList()};
by('chapterSheetClose').onclick=()=>by('chapterSheet').hidden=true;
async function inspectAudio(item){
 timeline=null;by('chapterSheet').hidden=true;const tracks=by('trackSelect');
 tracks.replaceChildren(...item.files.map((f,i)=>new Option('Part '+(i+1),i)));by('chapterButton').hidden=item.files.length===1;
 try{
   const r=await fetch('/timeline/'+item.id);if(!r.ok)return;
   const {tracks:parts}=await r.json();if(active!==item)return;
   if(!parts.length||parts.some(p=>!p)){by('playerStatus').textContent='Using individual tracks';return}
   const cuts=[],offsets=[];let length=0;
   parts.forEach((p,file)=>{
     offsets.push(length);
     for(const c of p.chapters)cuts.push({file,offset:c.start,at:length+c.start,title:c.title});
     length+=p.duration
   });
   timeline={length,cuts,offsets};
   tracks.replaceChildren(...cuts.map((c,i)=>new Option(chapterTitle(c.title,i),i)));by('chapterButton').hidden=cuts.length<2;
   audio.ontimeupdate()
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
audio.ontimeupdate=()=>{
 if(!active||!Number.isFinite(audio.duration))return;
 const t=(timeline?.offsets[track]||0)+audio.currentTime,max=timeline?.length||audio.duration;
 const index=timeline?timeline.cuts.findLastIndex(c=>c.at<=t):track;
 const shown=scrubbing??index,part=section(shown),inside=Math.max(0,Math.min(part.length,t-part.start));
 slider(by('trackPosition'),inside,part.length);
 by('trackSelect').value=String(index);
 by('chapterName').textContent=by('trackSelect').selectedOptions[0]?.textContent||'';
 by('previousTrack').disabled=index<=0;by('nextTrack').disabled=index>=by('trackSelect').length-1;
 slider(by('miniPosition'),inside,part.length);
 by('miniChapter').textContent=by('chapterName').textContent+' · −'+clock(part.length-inside);
 by('miniPrevious').disabled=by('previousTrack').disabled;by('miniNext').disabled=by('nextTrack').disabled;
 by('trackTime').textContent=clock(inside);
 by('trackLeft').textContent='−'+clock(part.length-inside);
 by('bookLeft').textContent=timeline?span(max-t)+' left':'';
 if(Date.now()-lastSaved>3000){rememberAudio();lastSaved=Date.now()}
};
audio.onplaying=()=>{lastTick=Date.now();syncAudio();by('playerStatus').textContent=''};
audio.onpause=()=>{if(active&&audio.readyState)record(active,Math.max(0,Math.min(5,(Date.now()-lastTick)/1000)));lastTick=Date.now();syncAudio();rememberAudio()};
audio.onended=()=>{
 if(by('sleepTimer').value==='-1'){by('sleepTimer').value=by('miniSleep').value='0';return}
 if(active?.files[track+1])startTrack(active,track+1);
 else by('playerStatus').textContent='Finished'
};
audio.onerror=()=>{if(active)by('playerStatus').textContent='Audio unavailable. Check your session or file format.'};
by('toggleAudio').onclick=by('miniToggle').onclick=toggle;
by('miniStop').onclick=by('playerStop').onclick=stop;
by('trackSelect').onchange=e=>changeChapter(Number(e.target.value));
by('trackPosition').oninput=by('miniPosition').oninput=e=>{
 if(!active)return;
 scrubbing??=+by('trackSelect').value;
 const part=section(scrubbing);
 slider(e.target,+e.target.value,part.length);
 jumpTo(part.start+Math.min(+e.target.value,Math.max(0,part.length-.3)))
};
for(const id of ['trackPosition','miniPosition'])for(const name of ['change','pointerup','pointercancel','blur'])by(id).addEventListener(name,()=>scrubbing=null);
by('listenRate').onchange=by('miniRate').onchange=e=>{
 by('listenRate').value=by('miniRate').value=e.target.value;audio.playbackRate=Number(e.target.value)
};
by('sleepTimer').onchange=by('miniSleep').onchange=e=>{by('sleepTimer').value=by('miniSleep').value=e.target.value;setTimer()};
function setVolume(value){
 audio.volume=value;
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
by('back15').onclick=by('miniBack').onclick=()=>seek(-15);by('forward15').onclick=by('miniForward').onclick=()=>seek(15);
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
   previoustrack:by('previousTrack').onclick,seekbackward:()=>seek(-15),seekforward:()=>seek(15),
   seekto:e=>{if(active&&Number.isFinite(e.seekTime))audio.currentTime=e.seekTime}})){
   try{navigator.mediaSession.setActionHandler(key,fn)}catch{}
 }
}

const paper=by('paper'),position=by('pageSlider'),status=by('readerStatus'),voice=by('speakPage');
let reading,part,page,total,data,revision=0,speech=0,speaking=false;
const rtl=()=>by('readDirection').value==='rtl';
const synth=window.speechSynthesis,speaker=new Audio();
const SILENCE='data:audio/wav;base64,UklGRiYAAABXQVZFZm10IBAAAAABAAEAQB8AAIA+AAACABAAZGF0YQIAAAAAAA==';
let utterance=null,speakerUrl='';
function speakingState(on){
 speaking=on;voice.lastElementChild.textContent=on?'Stop':'Read aloud';
 voice.setAttribute('aria-pressed',String(on));voice.setAttribute('aria-label',on?'Stop reading':'Read aloud')
}
function stopSpeech(){
 speech++;
 if(speaking){synth?.cancel();speaker.pause()}
 speakingState(false);status.textContent=''
}
const voiceList=()=>synth?.getVoices()||[];
function fillVoices(){
 const select=by('readVoice'),old=select.value||localStorage.getItem(accountKey('reader.voice'))||'';
 select.replaceChildren(new Option('Automatic',''),...voiceList().map(v=>new Option(v.name+' · '+v.lang,v.voiceURI)),new Option('Server voice','server'));
 select.value=[...select.options].some(o=>o.value===old)?old:''
}
synth?.addEventListener?.('voiceschanged',fillVoices);
by('readVoice').onchange=e=>{localStorage.setItem(accountKey('reader.voice'),e.target.value);stopSpeech()};
// Some browsers deliver their voice list late.
async function loadVoices(){
 for(let i=0;i<10&&synth&&!voiceList().length;i++)await new Promise(done=>setTimeout(done,100));
 return voiceList()
}
function spokenLanguage(){
 let lang=by('readLanguage').value;
 if(lang==='auto')lang=reading.language||navigator.language||'en';
 lang=lang.toLowerCase();
 const names={english:'en',german:'de',deutsch:'de',japanese:'ja',french:'fr',spanish:'es',italian:'it',eng:'en',deu:'de',ger:'de',jpn:'ja',fra:'fr',fre:'fr',spa:'es',ita:'it'};
 return names[lang]||lang.split(/[-_]/)[0]
}
function controls(){
 const backwards=rtl();
 for(const [id,delta] of [['pageLeft',backwards?1:-1],['pageRight',backwards?-1:1]]){
   const b=by(id);
   b.disabled=!data||page+delta<0||page+delta*widthAt(page)>=total;
   b.setAttribute('aria-label',delta>0?'Next page':'Previous page');
   b.onclick=()=>turnPage(delta>0?1:-1)
 }
 position.dir='ltr';position.disabled=voice.disabled=!data;
 slider(position,page+1,total);position.style.setProperty('--played',(total>1?100*page/(total-1):0)+'%');
 by('pageCount').textContent=data?(page+1)+(data.spread.length>1?'–'+(page+2):'')+' / '+total:'—'
}
function openReader(item,index,n){
 reader.classList.remove('focusMode');
 by('miniReader').hidden=true;cancelTurn();cache.clear();raw.clear();rawBytes=0;reading=item;part=index;page=total=0;data=null;controls();
 by('readTitle').textContent=item.title;tintFrom(reader,item.cover);
 by('readFiles').replaceChildren(...item.files.map((file,i)=>new Option(file.name,i)));
 by('readFiles').value=String(index);
 by('readDirection').value=item.kind==='manga'?'rtl':'ltr';
 by('readLanguage').value='auto';
 by('readZoom').value=paper.dataset.zoom='fit';
 by('readSettings').hidden=true;by('readOptions').setAttribute('aria-expanded','false');
 for(const el of by('readSettings').querySelectorAll('select:not(#readFiles):not(#readVoice)')){
   const key=accountKey('reader.'+item.kind+'.'+el.id),value=localStorage.getItem(key);
   if(value)el.value=value;
   el.oninput=()=>localStorage.setItem(key,el.value)
 }
 paper.dataset.zoom=by('readZoom').value;paper.dataset.tone=by('paperTone').value;
 syncSettings();fillVoices();
 paper.replaceChildren();show(reader);loadPage(n)
}
const pageUrl=n=>'/reader/'+reading.id+'/'+part+'/'+n;
async function getPage(url){
 const response=await fetch(url);
 if(!response.ok)throw Error(response.status===401?'Sign in again.':'Unable to read this page.');
 return response.json()
}
const cache=new Map(),raw=new Map();
let rawBytes=0,prerendering=0;
const RAW_LIMIT=350e6;
function fetchPage(n){
 const url=pageUrl(n);
 if(raw.has(url))return raw.get(url);
 const task=getPage(url+'?inline=1').then(result=>{rawBytes+=(result.image||'').length;return result})
   .catch(e=>{raw.delete(url);throw e});
 raw.set(url,task);return task
}
// Render the whole file in the background, one page at a time, nearest pages first.
async function prerender(){
 const run=++prerendering,item=reading,file=part;
 if(by('preload').value!=='on')return;
 const order=[];
 for(let i=page;i<total;i++)order.push(i);
 for(let i=page-1;i>=0;i--)order.push(i);
 for(const n of order){
   if(run!==prerendering||reading!==item||part!==file||rawBytes>RAW_LIMIT)return;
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
     node=new Image();node.alt='Page '+(n+1);node.draggable=false;node.src=result.image;await node.decode();delete result.image;result.scanned=true
   }else node=text('article',result.text);
   return {node,result,n}
 }).catch(e=>{cache.delete(url);throw e});
 cache.set(url,task);return task
}
let turn=null,turning=false,turnRun=0;
function cancelTurn(){++turnRun;turn?.remove();turn=null;turning=false}
const curl=()=>by('turn').value==='flip'&&paper.dataset.zoom==='fit'&&motionOK();
const target=delta=>delta>0?page+widthAt(page):firstPage(Math.max(0,page-1));
const canTurn=delta=>data&&(delta>0?page+widthAt(page)<total:page>0);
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
 if(complete)await loadPage(n,false,true);
 cancelTurn()
}
async function turnPage(delta,clientY){
 if(turning||!canTurn(delta))return;
 if(!curl())return loadPage(target(delta));
 turning=true;
 try{if(await startTurn(delta,clientY))await endTurn(delta,true);else turning=false}
 catch{cancelTurn();loadPage(target(delta))}
}
async function loadPage(n,continueVoice=false,turned=false){
 n=firstPage(n);
 const samePage=data&&page===n&&data.file===part;
 const rev=++revision,forward=n>=page;
 if(!turned)cancelTurn();
 stopSpeech();
 const loading=setTimeout(()=>{if(rev===revision)status.textContent='Loading page …'},180);
 try{
   const first=await prepare(n);if(rev!==revision)return;
   const count=first.result.count,spread=[first];
   if(widthAt(n)===2&&n+1<count)spread.push(await prepare(n+1));
   if(rev!==revision)return;
   const fresh=data?.file!==part;
   const viewed=spread.filter(p=>!samePage||!data.spread.some(old=>old.n===p.n));
   total=count;page=n;data={spread,file:part};controls();save(reading,part,page);
   lastRead=Date.now();record(reading,0,viewed.length);
   paper.classList.toggle('paired',spread.length===2);
   const nodes=spread.map(v=>v.node);if(rtl())nodes.reverse();
   for(const node of nodes)node.style.visibility='';
   paper.replaceChildren(...nodes);by('paperView').scrollTo(0,0);
   if(!turned&&by('turn').value==='fade')animate(paper,[{opacity:.55},{opacity:1}],100);
   status.textContent='';
   // Keep the neighbouring spreads decoded so a turn starts without delay.
   const nearby=[];
   for(let i=n-4;i<n+spread.length+4;i++)if(i>=0&&i<count)nearby.push(i);
   const keep=new Set(nearby.map(pageUrl));
   for(const key of cache.keys())if(!keep.has(key))cache.delete(key);
   if(by('preload').value==='on')for(const i of nearby.sort((a,b)=>Math.abs(a-n-(forward?1:-1))-Math.abs(b-n-(forward?1:-1))))prepare(i).catch(()=>{});
   if(fresh||!samePage)prerender();
   if(continueVoice)readAloud(true)
 }catch(e){
   if(rev!==revision)return;
   if(n>0&&!paper.childElementCount)return loadPage(0);
   status.textContent='Page unavailable. ';
   const link=text('a','Download file');link.href=reading.files[part].url;link.download=reading.files[part].name;status.append(link)
 }finally{clearTimeout(loading)}
}
// Resolves when the browser finished the line; rejects when it cannot speak at all.
function browserLine(line,lang,chosen){
 return new Promise((done,fail)=>{
   utterance=new SpeechSynthesisUtterance(line); // kept referenced, or Chrome may never report the end
   utterance.voice=chosen;utterance.lang=chosen.lang||lang;utterance.rate=Number(by('readRate').value);
   let started=false;
   const watchdog=setTimeout(()=>{if(!started){synth.cancel();fail(Error('silent'))}},4000);
   utterance.onstart=()=>started=true;
   utterance.onend=()=>{clearTimeout(watchdog);done()};
   utterance.onerror=e=>{clearTimeout(watchdog);if(e.error==='interrupted'||e.error==='canceled')done();else fail(Error(e.error))};
   synth.resume();synth.speak(utterance)
 })
}
async function serverLine(line,lang,id){
 const response=await fetch('/speech',{method:'POST',headers:{'Content-Type':'application/json'},
   body:JSON.stringify({text:line,lang,rate:Number(by('readRate').value)})});
 if(!response.ok)throw Error((await response.json().catch(()=>({}))).error||'Reading aloud is unavailable.');
 const blob=await response.blob();
 if(id!==speech)return;
 URL.revokeObjectURL(speakerUrl);speaker.src=speakerUrl=URL.createObjectURL(blob);
 await new Promise((done,fail)=>{speaker.onended=done;speaker.onpause=()=>{if(id!==speech)done()};speaker.onerror=()=>fail(Error('Audio could not be played.'));speaker.play().catch(fail)})
}
async function readAloud(continued=false){
 if(speaking&&continued!==true)return stopSpeech();
 if(!data)return;
 const id=++speech;
 speakingState(true);
 if(continued!==true){
   // Unlock audio output while still inside the click; iOS requires this.
   audio.pause();speaker.src=SILENCE;speaker.play().catch(()=>{});
   if(synth){synth.cancel();synth.speak(new SpeechSynthesisUtterance(''))}
 }
 const lang=spokenLanguage();
 try{
   const pieces=[];
   for(const {result,n} of data.spread){
     if(id!==speech)return;
     if(!result.text.trim()&&result.scanned){
       status.textContent='Recognizing text …';
       pieces.push((await getPage(pageUrl(n)+'?ocr=1&lang='+encodeURIComponent(lang))).text)
     }else pieces.push(result.text)
   }
   const content=pieces.join(' ').replace(/(\p{L})-\n(\p{L})/gu,'$1$2').replace(/\s+/g,' ').trim();
   if(id!==speech)return;
   const chunks=content.match(/.{1,190}(?:[.?!。]|\s|$)|.{1,190}/gu);
   if(!chunks){
     if(continued===true&&page+widthAt(page)<total)return loadPage(page+widthAt(page),true);
     throw Error('No readable text on this page.')
   }
   const preferred=by('readVoice').value,voices=preferred==='server'?[]:await loadVoices();
   let chosen=voices.find(v=>v.voiceURI===preferred)||voices.find(v=>v.lang.toLowerCase().startsWith(lang)&&v.default)||voices.find(v=>v.lang.toLowerCase().startsWith(lang));
   status.textContent='Reading aloud';
   for(const line of chunks){
     if(id!==speech)return;
     if(chosen){
       try{await browserLine(line,lang,chosen);continue}
       catch{chosen=null;if(id!==speech)return}
     }
     await serverLine(line,lang,id)
   }
   if(id!==speech)return;
   if(page+widthAt(page)<total)loadPage(page+widthAt(page),true);
   else stopSpeech()
 }catch(e){if(id===speech){stopSpeech();status.textContent=e.message}}
}
voice.onclick=()=>readAloud();
by('readLanguage').onchange=stopSpeech;
by('spread').onchange=by('readDirection').onchange=()=>loadPage(page);
by('preload').addEventListener('change',prerender);
by('paperTone').onchange=e=>paper.dataset.tone=e.target.value;
by('readZoom').onchange=e=>paper.dataset.zoom=e.target.value;
// The sidebar shows the hidden selects as segmented controls and switches.
const settings=by('readSettings');
function setSettings(open){
 settings.hidden=!open;by('readOptions').setAttribute('aria-expanded',String(open))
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
by('readOptions').onclick=()=>setSettings(settings.hidden);
by('readSettingsClose').onclick=()=>setSettings(false);
paper.parentElement.addEventListener('pointerdown',e=>{if(!settings.hidden){setSettings(false);e.stopImmediatePropagation()}},true);
reader.oncancel=e=>{e.preventDefault();if(!settings.hidden)setSettings(false);else dismiss(reader)};
by('readFiles').onchange=e=>{cancelTurn();part=Number(e.target.value);paper.replaceChildren();data=null;controls();loadPage(0)};
position.oninput=()=>{slider(position,position.value,total);position.style.setProperty('--played',(total>1?100*(position.value-1)/(total-1):0)+'%');by('pageCount').textContent=position.value+' / '+total};
position.onchange=()=>loadPage(Number(position.value)-1);
reader.onkeydown=e=>{
 if(e.target.matches('select,input'))return;
 if(e.key==='ArrowRight'||e.key==='ArrowLeft'){e.preventDefault();by('page'+e.key.slice(5)).click()}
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
   if(curl())d.ready=startTurn(delta,d.y).then(t=>{if(t&&drag===d)t.drag(d.now.dx,d.now.dy);return t}).catch(()=>null);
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
     if(!await d.ready){turning=false;return}
     turn.drag(dx,e.clientY-d.y);
     turning=false;
     endTurn(d.delta,!cancelled&&!back&&(flung||Math.abs(dx)>turn.width*.3))
   }else if(!cancelled&&!back&&(flung||Math.abs(dx)>48))loadPage(target(d.delta));
   return
 }
 if(cancelled||Math.hypot(dx,e.clientY-d.y)>8)return;
 if(reader.classList.contains('focusMode')){reader.classList.remove('focusMode');return}
 if(by('tapEdges').value==='no'||paper.dataset.zoom!=='fit'||window.getSelection()?.toString())return;
 const x=e.clientX/window.innerWidth;
 if(x<.3||x>.7)turnPage((x>.5)!==rtl()?1:-1,e.clientY);
 else reader.classList.toggle('focusMode')
};
window.addEventListener('resize',()=>{if(turn)cancelTurn()});
reader.onclose=()=>{
 tick();
 revision++;++prerendering;cancelTurn();stopSpeech();cache.clear();raw.clear();rawBytes=0;paper.replaceChildren();reader.classList.remove('focusMode');
 if(reading&&collection.length){
   const item=reading,b=by('backReader');
   b.replaceChildren(art(item),text('strong',item.title),text('small','Page '+(page+1)+' ↗'));
   paint(by('miniReader'),item);tintFrom(by('miniReader'),item.cover);by('miniReader').hidden=false;b.onclick=()=>openItem(item)
 }
 reading=data=null;if(!library.hidden)drawLibrary();dashboard()
};
by('dropReader').onclick=()=>by('miniReader').hidden=true;
window.addEventListener('pagehide',()=>{tick();rememberAudio();stopSpeech()});
window.addEventListener('mediaLogout',()=>{
 ++loadId;++revision;++editId;stopSpeech();stop();reading=null;stats={};by('miniReader').hidden=true;by('dashboard').replaceChildren();collection=[];
 for(const sheet of [reader,player,editor])if(sheet.open)sheet.close();
 by('libSearch').value='';by('libFilters').firstChild.click()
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
 msg.textContent='Changes apply to the shared library.';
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
let view='Overview',stats={},lastTick=Date.now(),lastRead=0;
const accountKey=key=>'aio.'+key+'.'+by('user').textContent;
const dayKey=date=>[date.getFullYear(),date.getMonth()+1,date.getDate()].join('-');
function record(item,seconds=0,pages=0){
 if(!item||!by('user').textContent)return;
 const day=stats[dayKey(new Date())]??={};
 const entry=day[item.id]??={seconds:0,pages:0,kind:item.kind,title:item.title};
 entry.seconds+=seconds;entry.pages+=pages;entry.at=Date.now();
 try{localStorage.setItem(accountKey('history'),JSON.stringify(stats))}catch{}
}
function tick(){
 const now=Date.now(),seconds=Math.min(60,(now-lastTick)/1000);lastTick=now;
 if(active&&!audio.paused&&!audio.seeking&&audio.readyState>=3)record(active,seconds);
 if(reading&&data&&(!document.hidden||speaking)&&(speaking||now-lastRead<300000))record(reading,seconds)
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
 by('dashboard').hidden=['Discovery','My Library'].includes(name);
 by('discovery').hidden=name!=='Discovery';
 document.querySelector('.tabs').hidden=name!=='Discovery';
 library.hidden=name!=='My Library';
 for(const b of by('sections').children)b.setAttribute('aria-current',b.dataset.view===view?'page':'false');
 window.scrollTo(0,0)
}
function navigate(name){
 if(name==='My Library')return window.openLibrary();
 setView(name);
 if(name==='Discovery')loadShelves();else dashboard()
}
for(const btn of by('sections').children)btn.onclick=()=>navigate(btn.dataset.view);
library.querySelector('[data-dismiss]').onclick=()=>navigate('Overview');
window.mediaHome=async()=>{
 try{stats=JSON.parse(localStorage.getItem(accountKey('history')))||{}}catch{stats={}}
 setView('Overview');dashboard();
 const id=++loadId;
 try{
   const result=await api('/library');
   if(loadId===id){collection=result.items;dashboard()}
 }catch(e){if(id===loadId)by('dashboard').append(text('p',e.message))}
};
function dashboard(){
 const root=by('dashboard');if(root.hidden)return;
 const entries=Object.values(stats).flatMap(d=>Object.values(d));
 const recent=collection.filter(i=>saved(i).at).sort((a,b)=>saved(b).at-saved(a).at);
 const sum=(rows,key)=>rows.reduce((s,r)=>s+r[key],0);
 const total=kind=>sum(entries.filter(e=>kind==='audio'?e.kind==='audio':e.kind!=='audio'),'seconds');
 const days=Array.from({length:364},(_,i)=>{const d=new Date();d.setDate(d.getDate()+i-363);return d});
 let streak=0,best=0;
 const daily=days.map(d=>{
   const rows=Object.values(stats[dayKey(d)]||{});
   streak=rows.length?streak+1:0;best=Math.max(best,streak);
   return {d,rows,seconds:sum(rows,'seconds')}
 });
 root.replaceChildren(text('div','AIOBooks  /  '+by('user').textContent,'mKicker'),text('h1',view));
 function row(item,label,hero=false){
   const b=text('button','','dashRow'+(hero?' dashHero':''));paint(b,item);
   const info=text('span');info.append(text('small',label),text('strong',item.title),text('small',item.author));
   const arrow=text('span',item.kind==='audio'?'▶':'↗');b.append(art(item),info,arrow);b.onclick=()=>openItem(item);root.append(b)
 }
 if(view==='History'){
   for(const [key,day] of Object.entries(stats).reverse()){
     root.append(text('h3',new Date(Object.values(day)[0].at).toLocaleDateString('en',{dateStyle:'long'})));
     for(const [id,r] of Object.entries(day).sort((a,b)=>b[1].at-a[1].at)){
       const item=collection.find(i=>i.id===id);
       const label=new Date(r.at).toLocaleTimeString('en',{hour:'numeric',minute:'2-digit'})+' · '+duration(r.seconds)+(r.pages?' · '+r.pages+' pages':'');
       if(item)row(item,label);else root.append(text('p',r.title+' · '+label))
     }
   }
   if(!entries.length)root.append(text('p','Your reading and listening history will appear here.'));
   return
 }
 if(view==='Overview'){
   if(recent.length){
     const item=recent[0],mark=saved(item);
     row(item,item.kind==='audio'?'Continue listening · Track '+(mark.file+1)+' · '+clock(mark.value):'Continue reading · Page '+(mark.value+1),true)
   }else{
     const b=text('button','','dashHero dashRow');
     b.append(text('strong',collection.length?'Explore your library →':'Find your first title in Discovery →'));
     if(collection.length){
       const stack=text('span','','dashStack');
       for(const item of collection.slice(0,3)){const cover=art(item);paint(cover,item);stack.append(cover)}
       b.append(stack)
     }
     b.onclick=()=>navigate(collection.length?'My Library':'Discovery');root.append(b)
   }
 }
 const grid=text('div','','metrics');
 const metrics=[[duration(total('read')),'Reading'],[duration(total('audio')),'Listening'],[sum(entries,'pages'),'Pages viewed'],[collection.length,'Library titles']];
 if(view==='Statistics')metrics.push([Object.keys(stats).length,'Active days'],[streak,'Current streak'],[best,'Best streak · 52 weeks'],[duration(daily.slice(-7).reduce((a,d)=>a+d.seconds,0)),'Past 7 days']);
 for(const [value,name] of metrics){const tile=text('div');tile.append(text('strong',value),text('small',name));grid.append(tile)}
 root.append(grid);
 if(view==='Statistics'){
   const graph=text('div','','heat'),label=text('p','Select a day to see its activity.','small');
   for(const {d,seconds,rows} of daily){
     const cell=text('button'),title=d.toLocaleDateString('en',{dateStyle:'medium'})+' · '+duration(seconds)+' · '+rows.length+' titles';
     cell.title=title;cell.setAttribute('aria-label',title);cell.onclick=()=>label.textContent=title;
     if(rows.length)cell.style.background='hsl(160 60% '+(24+Math.min(50,seconds/60))+'%)';
     graph.append(cell)
   }
   root.append(text('h2','Last 52 weeks'),graph,label,text('h2','By format'));
   graph.scrollLeft=graph.scrollWidth;
   for(const [kind,name] of Object.entries(kinds)){
     const part=entries.filter(e=>e.kind===kind);
     const line=text('div','','statLine');line.append(text('strong',name),text('span',collection.filter(i=>i.kind===kind).length+' titles · '+duration(sum(part,'seconds'))));root.append(line)
   }
   const leaders=new Map();
   for(const day of Object.values(stats))for(const [id,r] of Object.entries(day))leaders.set(id,(leaders.get(id)||0)+r.seconds);
   const titles=collection.filter(i=>leaders.has(i.id)).sort((a,b)=>leaders.get(b.id)-leaders.get(a.id));
   if(titles.length)root.append(text('h2','Most time spent'));
   for(const i of titles.slice(0,5))row(i,duration(leaders.get(i.id)));
   root.append(text('p','Activity on this device. Reading pauses after five idle minutes. Pages include repeat views.','small'));
   return
 }
 const list=recent.length?recent.slice(1,6):collection.slice(0,5);
 if(list.length)root.append(text('h2',recent.length?'Recently opened':'From your library'));
 for(const item of list)row(item,kinds[item.kind]);
 const cta=text('button','Browse Discovery →','dashLink');cta.onclick=()=>navigate('Discovery');root.append(cta)
}
if(by('user').textContent)window.mediaHome();
})();
