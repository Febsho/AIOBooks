/* Paper-like page turn. Geometry is computed in the coordinates of the turning leaf:
   the grabbed point of the outer edge follows the pointer and the paper folds along
   the perpendicular bisector between where it was and where it is. */
window.PageTurn=(()=>{
'use strict';
// Where an image drawn with object-fit:contain really ends up inside its cell.
function fit(node,cell,align){
 if(node.tagName!=='IMG'||!node.naturalWidth)return cell;
 const s=Math.min(cell.w/node.naturalWidth,cell.h/node.naturalHeight),w=node.naturalWidth*s,h=node.naturalHeight*s;
 return {x:align==='right'?cell.x+cell.w-w:align==='left'?cell.x:cell.x+(cell.w-w)/2,y:cell.y+(cell.h-h)/2,w,h}
}
function layout(nodes,W,H){
 if(nodes.length<2)return [fit(nodes[0],{x:0,y:0,w:W,h:H})];
 return [fit(nodes[0],{x:0,y:0,w:W/2,h:H},'right'),fit(nodes[1],{x:W/2,y:0,w:W/2,h:H},'left')]
}
const el=(cls,box)=>{
 const d=document.createElement('div');d.className=cls;
 if(box)Object.assign(d.style,{left:box.x+'px',top:box.y+'px',width:box.w+'px',height:box.h+'px'});
 return d
};
const face=(node,box)=>{
 const d=el('turnPage',box);
 if(node){const copy=node.cloneNode(true);copy.style.visibility='';d.append(copy)}
 return d
};
// Keep the part of the polygon on one side of the fold line.
function cut(points,m,n,keep){
 const side=p=>keep*((p[0]-m[0])*n[0]+(p[1]-m[1])*n[1]),out=[];
 points.forEach((a,i)=>{
   const b=points[(i+1)%points.length],da=side(a),db=side(b);
   if(da>=0)out.push(a);
   if(da*db<0){const t=da/(da-db);out.push([a[0]+(b[0]-a[0])*t,a[1]+(b[1]-a[1])*t])}
 });
 return out
}
const clip=points=>points.length<3?'polygon(0 0,0 0,0 0)':'polygon('+points.map(p=>p[0].toFixed(2)+'px '+p[1].toFixed(2)+'px').join(',')+')';
/* old/next: DOM nodes of the visible and the target spread in screen order.
   side: which leaf moves ('right' or 'left'); spineSide: binding edge of a single page. */
function create(paper,{old,next,side,unfold}){
 const W=paper.clientWidth,H=paper.clientHeight,from=layout(old,W,H),to=layout(next,W,H);
 const stage=el('turnStage'),paired=old.length===2&&next.length===2,right=side==='right';
 let box,front,under,back;
 if(paired){
   const i=right?1:0,j=1-i;
   stage.append(face(old[j],from[j]));
   box=from[i];under=face(next[i],to[i]);front=face(old[i],from[i]);back=face(next[j],{x:0,y:0,w:box.w,h:box.h})
 }else{
   // A single page unfolding back onto the stack plays the forward turn in reverse.
   const top=unfold?next:old,below=unfold?old:next,tr=unfold?to:from,br=unfold?from:to;
   box=tr[0];under=face(below[0],br[0]);front=face(top[0],box);back=face(top[0],{x:0,y:0,w:box.w,h:box.h});
   back.classList.add('bleed')
 }
 const w=box.w,h=box.h,spine=right?0:w,edge=w-spine,sign=right?1:-1;
 const leaf=el('turnLeaf',box),flapWrap=el('turnFlap'),frontShade=el('turnShade cast'),backShade=el('turnShade curve');
 front.style.left=front.style.top='0';
 const bleed=back.classList.contains('bleed');
 back.append(backShade);flapWrap.append(back);leaf.append(front,flapWrap);
 under.append(frontShade);stage.append(under,leaf);
 for(const child of paper.children)child.style.visibility='hidden';
 paper.append(stage);
 let grabY=h*.8,point=[edge,h*.8],finishTurn;
 const rect=[[0,0],[w,0],[w,h],[0,h]];
 function strip(node,m,n,ox,oy,width){
   node.style.width=width+'px';node.style.height=(w+h)*2+'px';
   node.style.left=(m[0]-ox)+'px';node.style.top=(m[1]-oy-(w+h))+'px';
   node.style.transform='rotate('+Math.atan2(n[1],n[0])+'rad)'
 }
 function draw(p){
   // The paper is bound at the spine, so the edge cannot travel further than its length.
   for(const cy of [0,h]){
     const dx=p[0]-spine,dy=p[1]-cy,max=Math.hypot(w,grabY-cy),d=Math.hypot(dx,dy);
     if(d>max)p=[spine+dx*max/d,cy+dy*max/d]
   }
   point=p;
   const c=[edge,grabY],len=Math.hypot(c[0]-p[0],c[1]-p[1]);
   const flat=len<.5,n=flat?[sign,0]:[(c[0]-p[0])/len,(c[1]-p[1])/len],m=flat?[edge+sign*2,grabY]:[(c[0]+p[0])/2,(c[1]+p[1])/2];
   front.style.clipPath=clip(cut(rect,m,n,-1));
   const folded=cut(rect,m,n,1),a11=1-2*n[0]*n[0],a12=-2*n[0]*n[1],a22=1-2*n[1]*n[1],k=2*(m[0]*n[0]+m[1]*n[1]);
   // Back face: mirror horizontally, then reflect across the fold. Bleed-through only reflects.
   if(bleed){
     back.style.clipPath=clip(folded);
     back.style.transform=`matrix(${a11},${a12},${a12},${a22},${k*n[0]},${k*n[1]})`;
     strip(backShade,m,n,0,0,w*.22)
   }else{
     back.style.clipPath=clip(folded.map(q=>[w-q[0],q[1]]));
     back.style.transform=`matrix(${-a11},${-a12},${a12},${a22},${a11*w+k*n[0]},${a12*w+k*n[1]})`;
     strip(backShade,[w-m[0],m[1]],[-n[0],n[1]],0,0,w*.22)
   }
   const lift=Math.sin(Math.min(1,len/(2*w))*Math.PI);
   strip(frontShade,[m[0]+(box.x-parseFloat(under.style.left)),m[1]+(box.y-parseFloat(under.style.top))],n,0,0,w*.16*lift+1);
   flapWrap.style.filter=flat?'none':'drop-shadow(0 0 '+(6+18*lift)+'px rgba(0,0,0,'+(.18+.22*lift)+'))';
   flapWrap.hidden=flat
 }
 const home=()=>[edge,grabY],away=()=>[2*spine-edge,grabY];
 return {
   width:w,
   grab(clientY){grabY=Math.max(0,Math.min(h,clientY-paper.getBoundingClientRect().top-box.y));point=home()},
   // dx/dy: pointer movement since the grab. Forward starts flat, unfolding starts turned.
   drag(dx,dy){
     const start=unfold&&!paired?away():home(),x=start[0]+2*dx;
     const progress=Math.min(1,Math.abs(x-edge)/(2*w));
     draw([x,grabY+dy-Math.sin(progress*Math.PI)*h*.09*Math.sign(grabY-h/2+.1)])
   },
   progress:()=>Math.min(1,Math.abs(point[0]-edge)/(2*w)),
   rest(){draw(unfold&&!paired?away():home())},
   settle(complete,ms=320){
     const turned=unfold&&!paired?!complete:complete,end=turned?away():home(),begin=point.slice();
     const arc=Math.abs(end[0]-begin[0])/(2*w)*h*.14*(grabY>h/2?-1:1),duration=Math.max(160,ms*Math.abs(end[0]-begin[0])/(2*w));
     return new Promise(done=>{
       const t0=performance.now();
       let finished=false;
       let frame,timer;
       const finish=(drawEnd=true)=>{
         if(finished)return;
         finished=true;clearTimeout(timer);cancelAnimationFrame(frame);finishTurn=null;
         if(drawEnd)draw(end);
         done()
       };
       finishTurn=finish;
       timer=setTimeout(finish,duration+120); // Hidden tabs do not run animation frames.
       (function step(now){
         if(finished)return;
         const t=Math.min(1,Math.max(0,(now-t0)/duration)),e=1-Math.pow(1-t,3);
         draw([begin[0]+(end[0]-begin[0])*e,begin[1]+(end[1]-begin[1])*e+Math.sin(e*Math.PI)*arc]);
         if(t<1)frame=requestAnimationFrame(step);else finish()
       })(t0)
     })
   },
   remove(){finishTurn?.(false);stage.remove();for(const child of paper.children)child.style.visibility=''}
 }
}
// A still copy of what is on screen, to fade out above the next spread.
function ghost(paper){
 const old=[...paper.children].filter(n=>!n.classList.contains('turnStage'));
 if(!old.length)return null;
 const stage=el('turnStage');
 layout(old,paper.clientWidth,paper.clientHeight).forEach((box,i)=>stage.append(face(old[i],box)));
 return stage
}
return {create,ghost}
})();
