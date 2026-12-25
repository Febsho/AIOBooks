// Achievements, quotes, reading together, celebrations and the newer animations.
window.extras=(()=>{
const by=id=>document.getElementById(id);
const reader=by('readSheet'),player=by('listenSheet'),mini=by('miniAudio'),audio=by('localAudio');
const owner=()=>window.activeProfileKey||'';
const still=()=>window.matchMedia('(prefers-reduced-motion: reduce)').matches||document.documentElement.classList.contains('calm');
const node=(tag,cls,label)=>{const el=text(tag,label??'',cls);return el};
const press=(label,action,cls='btn')=>{const b=node('button',cls,label);b.type='button';b.onclick=action;return b};
const stored=key=>{try{return JSON.parse(localStorage.getItem('aio.'+key+'.'+owner()))}catch{return null}};
const store=(key,value)=>{try{localStorage.setItem('aio.'+key+'.'+owner(),JSON.stringify(value))}catch{}};
const buzz=ms=>{if(!still()&&navigator.userActivation?.hasBeenActive!==false)navigator.vibrate?.(ms)};

// ---- Celebrations ----
// A short line that leaves by itself; `notify` is the dialog for errors.
function toast(message){
 const line=node('p','toast',message);line.setAttribute('role','status');
 (document.querySelector('dialog[open]')||document.body).append(line);setTimeout(()=>line.remove(),2600)
}
function celebrate(message){
 toast(message);buzz([20,40,30]);
 if(still())return;
 const host=document.querySelector('dialog[open]')||document.body,canvas=node('canvas','confetti'),g=canvas.getContext('2d');
 canvas.width=innerWidth;canvas.height=innerHeight;canvas.setAttribute('aria-hidden','true');host.append(canvas);
 const colors=['#f7bd83','#f37c8f','#8fd3c1','#9db4ff','#ffe27a'];
 const bits=Array.from({length:140},(_,i)=>({x:innerWidth/2,y:innerHeight*.4,vx:(Math.random()-.5)*14,vy:-Math.random()*13-3,
   size:5+Math.random()*6,turn:Math.random()*6,color:colors[i%colors.length]}));
 const start=performance.now();
 (function frame(now){
   g.clearRect(0,0,canvas.width,canvas.height);
   for(const b of bits){
     b.vy+=.35;b.vx*=.99;b.x+=b.vx;b.y+=b.vy;b.turn+=.2;
     g.save();g.translate(b.x,b.y);g.rotate(b.turn);g.fillStyle=b.color;g.fillRect(-b.size/2,-b.size/4,b.size,b.size/2);g.restore()
   }
   if(now-start<2200&&canvas.isConnected)requestAnimationFrame(frame);else canvas.remove()
 })(start)
}

// ---- Achievements ----
let badges=[],pending=null;
// A second caller waits for the request that is already running.
const check=()=>pending||=look().finally(()=>pending=null);
async function look(){
 const user=owner();if(!user||!navigator.onLine)return badges;
 try{
   const data=await api('/achievements');if(user!==owner())return badges;
   badges=data.achievements;
   const seen=stored('badges'),earned=badges.filter(b=>b.earned).map(b=>b.id);
   const fresh=seen?badges.filter(b=>b.earned&&!seen.ids.includes(b.id)):[];
   // The first look only remembers what was already there.
   if(seen&&data.finished>seen.finished)celebrate('Finished. Well done!');
   else if(fresh.length)celebrate('New achievement: '+fresh[0].name);
   store('badges',{ids:earned,finished:data.finished});
 }catch{}
 return badges
}
function goal(seconds,minutes){
 const today=new Date().toDateString();
 if(seconds<minutes*60||stored('goalDay')===today)return;
 store('goalDay',today);celebrate('Daily goal reached')
}
function badgeCard(streak){
 const box=node('section','dCard wide badgeCard'),head=node('div','badgeHead');
 const flame=node('span','flame','🔥');flame.style.setProperty('--size',Math.min(2.6,1+streak/12));flame.hidden=!streak;
 flame.setAttribute('aria-hidden','true');
 head.append(node('h3','','Achievements'),flame);
 const grid=node('div','achievementGrid');box.append(head,grid);
 const draw=()=>{
   grid.replaceChildren(...badges.map(b=>{
     const tile=node('div','achievement'+(b.earned?' earned':''));
     const bar=node('progress','achievementBar');bar.max=b.goal;bar.value=b.earned?b.goal:b.value;bar.setAttribute('aria-label',b.name);
     tile.append(node('strong','',b.name),node('small','',b.about),bar,node('span','achievementValue',b.earned?'Earned':b.value+' / '+b.goal));
     return tile
   }));
   if(!badges.length)grid.append(node('p','dNote','Achievements appear when the server is reachable.'))
 };
 draw();check().then(draw);
 return box
}
function statistics(root,streak){
 const actions=node('div','actions extraActions');
 actions.append(press('Quotes ('+bookmarks.quotes().length+')',()=>showQuotes()));
 const share=press('',async()=>{try{together((await api('/together',{share:!sharing})).share)}catch(e){notify(e.message)}});
 const together=value=>{sharing=value;share.textContent='Reading together: '+(value?'On':'Off')};
 together(sharing);api('/together').then(d=>together(d.share)).catch(()=>{});
 share.title='Others who also turn this on see how far you are in shared titles, and you see them.';
 actions.append(share);
 root.append(actions,badgeCard(streak))
}

// ---- Quotes ----
function addQuote(words,mark){
 bookmarks.add({...mark,quote:words.slice(0,2000)});buzz(15);toast('Quote saved')
}
function wrap(g,words,width){
 const lines=[];let line='';
 for(const word of words.split(/\s+/)){
   const next=line?line+' '+word:word;
   if(g.measureText(next).width>width&&line){lines.push(line);line=word}else line=next
 }
 return line?[...lines,line]:lines
}
async function shareQuote(row){
 const canvas=node('canvas'),g=canvas.getContext('2d');canvas.width=1080;canvas.height=1350;
 const fill=g.createLinearGradient(0,0,1080,1350);fill.addColorStop(0,'#2b1d33');fill.addColorStop(1,'#0e0e11');
 g.fillStyle=fill;g.fillRect(0,0,1080,1350);g.fillStyle='#f7bd83';g.font='220px Georgia,serif';g.fillText('“',90,260);
 let size=64,lines;
 do{g.font=size+'px Georgia,serif';lines=wrap(g,row.quote,880);size-=4}while(lines.length*size*1.45>760&&size>22);
 g.fillStyle='#f5f5f5';lines.forEach((line,i)=>g.fillText(line,100,360+i*(size+4)*1.4));
 g.font='600 36px system-ui';g.fillText(row.title||'',100,1210,880);
 g.font='32px system-ui';g.fillStyle='#aaa9b2';g.fillText(row.author||'',100,1260,880);
 const blob=await new Promise(done=>canvas.toBlob(done,'image/png')),file=new File([blob],'quote.png',{type:'image/png'});
 if(navigator.canShare?.({files:[file]})){await navigator.share({files:[file]}).catch(()=>{});return}
 const link=node('a');link.href=URL.createObjectURL(blob);link.download=file.name;link.click();setTimeout(()=>URL.revokeObjectURL(link.href),1000)
}
function quoteCard(row,redraw){
 const card=node('figure','quoteCard'),actions=node('div','actions');
 actions.append(press('Share',()=>shareQuote(row)),press('Delete',()=>{bookmarks.remove(row.id);redraw()}));
 card.append(node('blockquote','',row.quote),node('figcaption','',[row.title,row.author].filter(Boolean).join(' · ')),actions);
 return card
}
// Every quote, or those of one title with a field to type one in (for comics and audiobooks).
function showQuotes(mark){
 const {body}=libraryFeatures.sheet('Quotes');
 const list=node('div','quoteList');
 const redraw=()=>{
   const rows=bookmarks.quotes().filter(r=>!mark||r.item===mark.item);
   list.replaceChildren(...rows.map(r=>quoteCard(r,redraw)));
   if(!rows.length)list.append(node('p','dNote','No quotes yet. Select text in a book, or type one in.'))
 };
 if(mark){
   const field=node('textarea','quoteField');field.maxLength=2000;field.rows=3;field.placeholder='Type a quote';
   body.append(field,press('Save quote',()=>{const words=field.value.trim();if(words){addQuote(words,mark);field.value='';redraw()}},'btn primary'))
 }
 body.append(list);redraw();bookmarks.sync().then(redraw).catch(()=>{})
}
function readerMark(){
 const v=window.readerView;
 return {item:v.item.id,title:v.item.title,author:v.item.author||'',file:v.file,page:v.page,count:v.total,place:v.total?v.page/v.total:0,label:'Page '+(v.page+1)}
}
const saveSelection=press('Save quote',()=>{
 const words=String(getSelection()).trim();
 if(words&&window.readerView?.item){addQuote(words,readerMark());getSelection().removeAllRanges()}
},'btn primary quoteFloat');
saveSelection.hidden=true;saveSelection.onpointerdown=e=>e.preventDefault();reader.append(saveSelection);
document.addEventListener('selectionchange',()=>{
 const selection=getSelection();
 saveSelection.hidden=!reader.open||selection.isCollapsed||!by('paper').contains(selection.anchorNode)||!String(selection).trim()
});

// ---- Reading together ----
let sharing=false,shownItem='',shownAt=0;
function dots(dialog,before,readers){
 let line=dialog.querySelector('.togetherLine');
 if(!readers.length){line?.remove();return}
 if(!line){line=node('div','togetherLine');before.before(line)}
 line.replaceChildren(...readers.map(r=>{
   const dot=node('span','togetherDot',r.name.slice(0,1).toUpperCase());
   dot.style.left=r.done*100+'%';dot.title=r.name+' · '+Math.round(r.done*100)+'%';dot.setAttribute('aria-label',dot.title);dot.setAttribute('role','img');
   return dot
 }))
}
async function companions(){
 const book=reader.open?window.readerView?.item:player.open?window.playingItem?.():null;
 if(!book){shownItem='';return}
 if(book.id===shownItem&&Date.now()-shownAt<30000)return;
 shownItem=book.id;shownAt=Date.now();
 try{
   const data=await api('/together',{item:book.id});sharing=data.share;
   if(reader.open)dots(reader,reader.querySelector('.dockBar'),data.readers);else dots(player,by('trackPosition'),data.readers)
 }catch{}
}

// ---- A book that opens ----
// The cover swings open, a few pages turn, and only then the reader shows. Manga turns the other way.
// Pages show what is inside: black and white panels for manga, colored ones for comics, lines for books.
const svg=body=>'url("data:image/svg+xml,'+encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 150" preserveAspectRatio="none">'+body+'</svg>')+'")';
const panel=(x,y,w,h,fill)=>'<rect x="'+x+'" y="'+y+'" width="'+w+'" height="'+h+'" fill="'+fill+'" stroke="#151515" stroke-width="1.4"/>';
const figure=(x,y,r,fill)=>'<circle cx="'+x+'" cy="'+y+'" r="'+r+'" fill="'+fill+'" stroke="#151515"/><path d="M'+(x-r*1.7)+' '+(y+r*3)+'q'+r*1.7+' -'+r*3+' '+r*3.4+' 0z" fill="'+fill+'" stroke="#151515"/>';
const bubble=(x,y)=>'<ellipse cx="'+x+'" cy="'+y+'" rx="13" ry="8" fill="#fff" stroke="#151515"/><path d="M'+(x-7)+' '+(y-3)+'h14M'+(x-9)+' '+y+'h18M'+(x-6)+' '+(y+3)+'h12" stroke="#555" stroke-width=".8"/>';
const speed=(x,y,w)=>Array.from({length:9},(_,i)=>'<path d="M'+x+' '+(y+i*4)+'l'+(w-i%3*7)+' '+(i%2)+'" stroke="#333" stroke-width=".5"/>').join('');
const art={
 manga:svg(panel(6,6,88,52,'#fff')+speed(8,12,62)+figure(72,28,9,'#fff')+bubble(30,24)+panel(6,62,40,40,'#d8d8d8')+figure(26,78,7,'#fff')+panel(50,62,44,40,'#fff')+bubble(72,74)+figure(70,88,4,'#222')+panel(6,106,88,38,'#fff')+figure(24,118,8,'#444')+speed(40,110,50)+bubble(72,126)),
 comic:svg(panel(6,6,88,52,'#4ea3e8')+'<path d="M50 10l7 14 15-6-6 14 14 8-15 3 4 15-13-9-9 12-2-15-15 2 10-11-11-11 15 2z" fill="#ffd33d" stroke="#151515"/>'+figure(50,28,7,'#e8483f')+bubble(20,16)+panel(6,62,40,40,'#ef5b4c')+figure(26,78,7,'#2f66c9')+panel(50,62,44,40,'#ffd33d')+figure(72,78,7,'#3f9b57')+bubble(70,95)+panel(6,106,88,38,'#8c5bc7')+figure(28,118,8,'#ffb03a')+bubble(66,120))
};
function leaves(from){
 const {rect,image,rtl,kind}=from,stage=node('div','bookOpen'),book=node('div','bookLeaf'+(rtl?' rtl':''));
 const sheets=()=>node('div','bookPaper page'+(art[kind]?' drawn':''));
 const paper=sheets(),pages=[0,1,2,3].map(sheets),front=image.cloneNode();
 paper.classList.remove('page');
 if(art[kind])for(const sheet of [paper,...pages])sheet.style.backgroundImage=art[kind];
 stage.setAttribute('aria-hidden','true');book.append(paper,...pages.reverse(),front);pages.reverse();stage.append(book);
 Object.assign(book.style,{left:rect.left+'px',top:rect.top+'px',width:rect.width+'px',height:rect.height+'px'});
 // The open book is two pages wide with the spine in the middle: all of it stays on the screen.
 const scale=Math.min(innerWidth*(innerWidth<700?.46:.3)/rect.width,innerHeight*.66/rect.height);
 const x=innerWidth/2-rect.left-rect.width/2+(rtl?-1:1)*rect.width*scale/2,y=innerHeight/2-rect.top-rect.height/2;
 return {stage,book,pages,front,middle:'translate('+x+'px,'+y+'px) scale('+scale+')',turned:'rotateY('+(rtl?'':'-')+'168deg)'}
}
function openBook(cover,rtl,kind){
 const rect=cover?.getBoundingClientRect?.(),image=cover?.querySelector?.('img');
 if(still()||!rect?.width||!image)return;
 const {stage,book,pages,front,middle,turned}=leaves({rect,image,rtl,kind});
 reader.append(stage);
 book.animate([{transform:'none'},{transform:middle}],{duration:320,easing:'cubic-bezier(.2,.7,.2,1)',fill:'forwards'});
 [front,...pages].forEach((leaf,n)=>leaf.animate([{transform:'rotateY(0)'},{transform:turned}],
   {delay:340+n*170,duration:460,easing:'cubic-bezier(.45,0,.3,1)',fill:'forwards'}));
 // Turned pages lie on top of each other in the order they arrived.
 [front,...pages].forEach((leaf,n)=>setTimeout(()=>leaf.style.zIndex=n+1,340+n*170+230));
 stage.animate([{opacity:1},{opacity:1,offset:.84},{opacity:0}],{duration:1750,fill:'forwards'}).onfinish=()=>stage.remove();
 setTimeout(()=>stage.remove(),2100)
}

// ---- The mini player grows into the player ----
function fly(from){
 const art=by('albumArt'),target=art.getBoundingClientRect();
 if(still()||!from?.width||!target.width)return;
 art.animate([{transformOrigin:'top left',transform:'translate('+(from.left-target.left)+'px,'+(from.top-target.top)+'px) scale('+from.width/target.width+')'},
   {transformOrigin:'top left',transform:'none'}],{duration:320,easing:'cubic-bezier(.18,.79,.25,1)'})
}
function drag(handle,move,far,done){
 let start=null;
 handle.addEventListener('pointerdown',e=>{if(!e.target.closest('button,input,select'))start={y:e.clientY,id:e.pointerId}});
 addEventListener('pointermove',e=>{if(start&&e.pointerId===start.id)move(e.clientY-start.y)});
 const end=e=>{if(!start||e.pointerId!==start.id)return;const y=e.clientY-start.y;start=null;move(0);if(e.type==='pointerup'&&far(y))done()};
 addEventListener('pointerup',end);addEventListener('pointercancel',end)
}
drag(mini,y=>mini.style.translate=y<0?'0 '+Math.max(-60,y*.5)+'px':'',y=>y<-50,()=>by('expandAudio').click());
const top=player.querySelector('.mRow'),stage=by('albumStage');
for(const handle of [top,stage])drag(handle,y=>player.style.translate=y>0?'0 '+y+'px':'',y=>y>110,()=>player.querySelector('[data-dismiss]').click());
by('expandAudio').addEventListener('click',()=>{const from=by('miniArt').getBoundingClientRect();requestAnimationFrame(()=>fly(from))},{capture:true});

// ---- Sound wave and the ring of the sleep timer ----
const wave=node('div','soundWave');wave.setAttribute('aria-hidden','true');
for(let i=0;i<36;i++){const bar=node('i');bar.style.setProperty('--delay',-(Math.random()*1.2).toFixed(2)+'s');bar.style.setProperty('--high',(.3+Math.random()*.7).toFixed(2));wave.append(bar)}
by('playerInfo').before(wave);
const moving=()=>wave.classList.toggle('moving',!audio.paused);
for(const name of ['play','pause','ended','emptied'])audio.addEventListener(name,moving);
let ringMinutes='',ringFull=0;
function ring(){
 const [minutes,left]=window.sleepLeft?.()||['0',0],button=by('toggleAudio');
 if(minutes!==ringMinutes||left>ringFull){ringMinutes=minutes;ringFull=left}
 button.classList.toggle('sleeping',left>0);
 if(left>0)button.style.setProperty('--sleep',left/ringFull*360+'deg')
}

// ---- Touch feedback ----
document.addEventListener('click',e=>{
 const b=e.target.closest?.('#readBookmark,#playerBookmarks,.starRow button');
 if(!b)return;
 buzz(10);
 if(!still())b.animate([{scale:1},{scale:1.35},{scale:1}],{duration:260,easing:'ease-out'})
});

setInterval(()=>{if(!document.hidden&&owner()){companions();ring()}},1000);
reader.addEventListener('close',()=>{saveSelection.hidden=true;setTimeout(check,1500)});
player.addEventListener('close',()=>setTimeout(check,1500));
addEventListener('mediaLogout',()=>{badges=[];sharing=false;shownItem=''});
return {downloaded(){toast('Download finished');buzz([15,40,15])},statistics,goal,openBook,showQuotes,readerMark,check}
})();
