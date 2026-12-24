// The turning circle of covers from the apps: one cover in front, the others behind it.
window.coverRing=(stage,nodes,{index=0,change,open}={})=>{
 const count=nodes.length;
 let turn=index,front=index,frame=0,drag=null,dragged=false,stopped=null;
 const wrap=n=>((Math.round(n)%count)+count)%count;
 const calm=()=>!motionOK();
 stage.classList.add('coverRing');stage.replaceChildren(...nodes);
 for(const node of nodes)node.classList.add('ringCover');
 function sizes(){
   const width=nodes[0]?.offsetWidth||160,room=stage.clientWidth||width*3;
   return {width,radius:Math.max(width*.45,Math.min(width*(count>5?1.55:1.2),room/2-width*.28))}
 }
 function render(){
   const {radius}=sizes();
   nodes.forEach((node,i)=>{
     const angle=(i-turn)/count*2*Math.PI,sin=Math.sin(angle),cos=Math.cos(angle),depth=(cos+1)/2;
     // Two covers would hide each other, so the one behind steps aside.
     const shift=count===2?(1-cos)*.25:0;
     node.style.transform='translate(-50%,-50%) translateX('+((sin+shift)*radius).toFixed(2)+'px) scale('+(.5+.5*depth).toFixed(4)+
       ') rotateY('+(-sin*28).toFixed(2)+'deg) rotateZ('+(sin*7).toFixed(2)+'deg)';
     node.style.zIndex=String(Math.round(depth*100));
     node.style.filter='brightness('+(.4+.6*depth).toFixed(3)+')'
   });
   const now=wrap(turn);
   if(now!==front){front=now;change?.(front)}
   nodes.forEach((node,i)=>node.classList.toggle('front',i===front))
 }
 function halt(){cancelAnimationFrame(frame);frame=0;stopped?.(false);stopped=null}
 function settle(target,velocity=0){
   halt();
   if(calm()){turn=target;render();return}
   let last=performance.now();
   const step=now=>{
     // A lightly damped spring, integrated in small steps so that it is the same at every frame rate.
     let time=Math.min(.05,(now-last)/1000);last=now;
     for(;time>0;time-=.004){
       const dt=Math.min(.004,time);
       velocity+=((target-turn)*130-velocity*18)*dt;turn+=velocity*dt
     }
     if(Math.abs(target-turn)<.001&&Math.abs(velocity)<.01){turn=wrap(target);frame=0;render();return}
     render();frame=requestAnimationFrame(step)
   };
   frame=requestAnimationFrame(step)
 }
 // The shortest way round to cover `i`.
 function select(i){
   let delta=(i-turn)%count;
   if(delta>count/2)delta-=count;else if(delta<-count/2)delta+=count;
   settle(Math.round(turn+delta))
 }
 // Whole rounds that slow down and stop with cover `i` in front.
 function spin(i,milliseconds=2000,rounds=2){
   halt();
   const from=wrap(turn);turn=from;
   if(calm()||count<2){turn=i;render();return Promise.resolve(true)}
   const distance=rounds*count+((i-from)%count+count)%count,began=performance.now();
   return new Promise(resolve=>{
     stopped=resolve;
     const step=now=>{
       const part=Math.min(1,(now-began)/milliseconds);
       turn=from+distance*(1-(1-part)**3);render();
       if(part<1)frame=requestAnimationFrame(step);
       else{turn=wrap(i);frame=0;stopped=null;render();resolve(true)}
     };
     frame=requestAnimationFrame(step)
   })
 }
 const spacing=()=>sizes().width*.7;
 stage.addEventListener('pointerdown',e=>{
   if(e.button||!e.isPrimary||count<2||stopped)return;
   dragged=false;drag={id:e.pointerId,x:e.clientX,y:e.clientY,from:turn,last:e.clientX,at:e.timeStamp,speed:0}
 });
 stage.addEventListener('pointermove',e=>{
   if(drag?.id!==e.pointerId)return;
   const dx=e.clientX-drag.x;
   if(!dragged){
     if(Math.abs(dx)<6||Math.abs(dx)<Math.abs(e.clientY-drag.y))return;
     // Capture only once it is a drag, so that a plain click still reaches the cover.
     dragged=true;halt();drag.from=turn;drag.x=e.clientX;stage.setPointerCapture(e.pointerId);stage.classList.add('dragging')
   }
   const time=Math.max(1,e.timeStamp-drag.at);
   drag.speed=.6*drag.speed+.4*(e.clientX-drag.last)/time;drag.last=e.clientX;drag.at=e.timeStamp;
   turn=drag.from-(e.clientX-drag.x)/spacing();render()
 });
 const release=e=>{
   if(drag?.id!==e.pointerId)return;
   const {speed,at}=drag;drag=null;stage.classList.remove('dragging');
   if(!dragged)return;
   const velocity=e.type==='pointercancel'||e.timeStamp-at>90?0:-speed*1000/spacing();
   settle(Math.round(turn+Math.max(-2,Math.min(2,velocity*.18))),velocity)
 };
 stage.addEventListener('pointerup',release);stage.addEventListener('pointercancel',release);
 stage.addEventListener('dragstart',e=>e.preventDefault());
 stage.addEventListener('click',e=>{
   if(dragged&&e.detail){e.preventDefault();e.stopPropagation();dragged=false;return}
   const i=nodes.findIndex(node=>node.contains(e.target));
   if(i<0||stopped)return;
   if(i===front)open?.(i,nodes[i]);else select(i)
 },true);
 stage.addEventListener('keydown',e=>{
   if(e.key!=='ArrowLeft'&&e.key!=='ArrowRight'||count<2)return;
   e.preventDefault();select(wrap(front+(e.key==='ArrowRight'?1:-1)))
 });
 const watcher=new ResizeObserver(render);watcher.observe(stage);
 render();change?.(front);
 return {select,spin,step:delta=>select(wrap(front+delta)),stop(){halt();watcher.disconnect()},get front(){return front}}
};
