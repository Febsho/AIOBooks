/* Looks of your own: player designs, and backgrounds that move when the screen is tilted. */
(()=>{
const by=id=>document.getElementById(id);
const PLAYERS=[['classic','Classic'],['spotify','Streaming'],['vinyl','Vinyl'],['cd','Compact disc'],['cassette','Cassette'],['minimal','Minimal']];
const BACKDROPS=[['off','Off'],['stars','Stars'],['aurora','Aurora'],['bubbles','Bubbles']];
const calm=()=>matchMedia('(prefers-reduced-motion: reduce)').matches||document.documentElement.classList.contains('calm');

// ---- settings ----

function preview(kind,key){
 const box=text('span','','lookPreview '+kind+'-'+key);box.append(text('i'),text('i'));return box
}
function picker(label,choices,prefix,current,choose){
 const box=text('div','','lookGrid');box.setAttribute('role','group');box.setAttribute('aria-label',label);
 for(const [key,name] of choices){
   const button=text('button','','lookChoice');button.type='button';
   button.append(preview(prefix,key),text('span',name));button.setAttribute('aria-pressed',String(key===current));
   button.onclick=()=>{
     choose(key);
     for(const other of box.children)other.setAttribute('aria-pressed',String(other===button))
   };
   box.append(button)
 }
 return box
}
window.lookSettings=({pref,group,set,prefs})=>[
 group('Player design',picker('Player design',PLAYERS,'player',prefs.player,key=>set('player',key))),
 group('Moving background',picker('Moving background',BACKDROPS,'backdrop',prefs.backdrop,key=>{
   if(key!=='off')askToTilt();
   set('backdrop',key)
 }),pref('Show on','backdropWhere',[['overview','Overview'],['everywhere','Everywhere']],'Tilt your phone or move the mouse to look around'))
];

// ---- backdrop ----

let canvas=null,context=null,mode='off',frame=0,last=0,parts=[],width=0,height=0,shooting=null;
// Where the viewer looks, from -1 to 1. The drawing follows it gently.
const aim={x:0,y:0},look={x:0,y:0};

function askToTilt(){
 const Orientation=window.DeviceOrientationEvent;
 // Safari gives the sensor only after asking from a tap.
 if(typeof Orientation?.requestPermission==='function')Orientation.requestPermission().catch(()=>{})
}
let rest=null;
addEventListener('deviceorientation',event=>{
 if(mode==='off'||event.gamma==null)return;
 const landscape=Math.abs(screen.orientation?.angle||0)===90;
 const x=landscape?event.beta:event.gamma,y=landscape?event.gamma:event.beta;
 // However the phone is held right now counts as straight ahead.
 rest||={x,y};
 rest.x+=(x-rest.x)*.004;rest.y+=(y-rest.y)*.004;
 aim.x=Math.max(-1,Math.min(1,(x-rest.x)/28));aim.y=Math.max(-1,Math.min(1,(y-rest.y)/28))
},{passive:true});
addEventListener('pointermove',event=>{
 if(mode==='off'||event.pointerType==='touch')return;
 aim.x=event.clientX/innerWidth*2-1;aim.y=event.clientY/innerHeight*2-1
},{passive:true});

const random=(from,to)=>from+Math.random()*(to-from);
function seed(){
 const area=width*height;
 if(mode==='stars')parts=Array.from({length:Math.min(320,Math.round(area/4200))},()=>{
   const depth=random(.15,1);
   return {x:Math.random(),y:Math.random(),depth,size:depth*depth*1.7+.35,phase:random(0,7),speed:random(.4,1.6),
     tint:Math.random()<.14?'#ffd9b0':Math.random()<.2?'#b9d2ff':'#fff'}
 });
 else if(mode==='bubbles')parts=Array.from({length:Math.min(34,Math.round(area/34000))},()=>({
   x:Math.random(),y:Math.random(),depth:random(.2,1),size:random(14,86),speed:random(.004,.018),phase:random(0,7),hue:random(0,360)}));
 else parts=[0,1,2,3].map(i=>({x:.15+i*.24,y:i%2?.25:.55,depth:.4+i*.2,phase:i*1.7,hue:[152,196,268,322][i]}))
}
function resize(){
 if(!canvas)return;
 const scale=Math.min(2,devicePixelRatio||1);
 width=innerWidth;height=innerHeight;
 canvas.width=width*scale;canvas.height=height*scale;
 context.setTransform(scale,0,0,scale,0,0);seed();draw(performance.now())
}
function wrap(value,size){return ((value%size)+size)%size}
function draw(now){
 const t=now/1000;
 look.x+=(aim.x-look.x)*.05;look.y+=(aim.y-look.y)*.05;
 context.clearRect(0,0,width,height);
 const scroll=scrollY;
 if(mode==='stars'){
   for(const star of parts){
     const x=wrap(star.x*width-look.x*star.depth*60+t*star.depth*1.6,width);
     const y=wrap(star.y*height-look.y*star.depth*60-scroll*star.depth*.12,height);
     context.globalAlpha=Math.max(.12,.45+star.depth*.45+Math.sin(t*star.speed+star.phase)*.28);
     context.fillStyle=star.tint;context.beginPath();context.arc(x,y,star.size,0,7);context.fill()
   }
   if(!shooting&&!calm()&&Math.random()<.004)shooting={x:random(0,width),y:random(0,height*.5),age:0};
   if(shooting){
     const s=shooting,head={x:s.x+s.age*520,y:s.y+s.age*210};
     const trail=context.createLinearGradient(head.x-110,head.y-44,head.x,head.y);
     trail.addColorStop(0,'#fff0');trail.addColorStop(1,'#fff');
     context.globalAlpha=Math.max(0,1-s.age);context.strokeStyle=trail;context.lineWidth=1.6;
     context.beginPath();context.moveTo(head.x-110,head.y-44);context.lineTo(head.x,head.y);context.stroke();
     s.age+=1/30;if(s.age>=1)shooting=null
   }
 }else if(mode==='bubbles'){
   for(const bubble of parts){
     const x=bubble.x*width+Math.sin(t*.4+bubble.phase)*26-look.x*bubble.depth*50;
     const y=wrap(bubble.y*height-t*bubble.speed*height-scroll*bubble.depth*.1-look.y*bubble.depth*40,height+bubble.size*2)-bubble.size;
     const glow=context.createRadialGradient(x-bubble.size*.3,y-bubble.size*.3,bubble.size*.1,x,y,bubble.size);
     glow.addColorStop(0,`hsl(${bubble.hue} 80% 76% / .24)`);glow.addColorStop(1,`hsl(${bubble.hue} 70% 55% / .03)`);
     context.globalAlpha=1;context.fillStyle=glow;context.beginPath();context.arc(x,y,bubble.size,0,7);context.fill()
   }
 }else{
   context.globalCompositeOperation='lighter';
   const reach=Math.max(width,height)*.45;
   for(const veil of parts){
     const x=veil.x*width+Math.sin(t*.13+veil.phase)*width*.16-look.x*veil.depth*80;
     const y=veil.y*height+Math.cos(t*.17+veil.phase)*height*.14-look.y*veil.depth*60;
     const glow=context.createRadialGradient(x,y,0,x,y,reach);
     glow.addColorStop(0,`hsl(${veil.hue+Math.sin(t*.07)*24} 78% 55% / .2)`);glow.addColorStop(1,'transparent');
     context.fillStyle=glow;context.fillRect(0,0,width,height)
   }
   context.globalCompositeOperation='source-over'
 }
 context.globalAlpha=1
}
function loop(now){
 frame=requestAnimationFrame(loop);
 // Thirty pictures a second are smooth enough and easy on the battery.
 if(now-last<32||document.querySelector('dialog[open]'))return;
 last=now;draw(now)
}
function run(){
 cancelAnimationFrame(frame);frame=0;
 if(mode==='off'||document.hidden)return;
 if(calm())draw(0);else frame=requestAnimationFrame(loop)
}
function apply(){
 const prefs=window.prefs||{},dashboard=by('dashboard');
 const shown=prefs.backdropWhere==='everywhere'||dashboard&&!dashboard.hidden;
 const next=shown?prefs.backdrop||'off':'off';
 if(next!==mode){
   mode=next;shooting=null;rest=null;
   if(mode==='off'){canvas?.remove();canvas=context=null}
   else{
     if(!canvas){
       canvas=document.createElement('canvas');canvas.id='backdrop';canvas.setAttribute('aria-hidden','true');
       document.body.append(canvas);context=canvas.getContext('2d')
     }
     resize()
   }
   if(mode==='off')delete document.documentElement.dataset.backdrop;
   else document.documentElement.dataset.backdrop=mode
 }
 run()
}
window.applyBackdrop=apply;
addEventListener('resize',resize,{passive:true});
document.addEventListener('visibilitychange',run);
if(by('dashboard'))new MutationObserver(apply).observe(by('dashboard'),{attributes:true,attributeFilter:['hidden']});
document.documentElement.dataset.player=window.prefs?.player||'classic';
apply()
})();
