/* Comics and manga as one long strip, for webtoons. The paged reader underneath keeps the place. */
(()=>{
const by=id=>document.getElementById(id);
const REACH=4;
let strip=null,observer=null,timer=0,current=0,item=null,file=0,close=()=>{};
const view=()=>window.readerView;

async function fill(cell,n){
 if(cell.dataset.state)return;
 cell.dataset.state='loading';
 const own=strip;
 try{
   const node=await view().thumbnail(n);
   if(strip!==own||cell.dataset.state!=='loading')return;
   node.style.visibility='';node.removeAttribute('style');
   cell.replaceChildren(node);cell.dataset.state='ready';cell.style.minHeight=''
 }catch{
   if(strip!==own)return;
   delete cell.dataset.state;
   const retry=text('button','Page '+(n+1)+' did not load · Retry','btn');retry.type='button';
   retry.onclick=()=>fill(cell,n);cell.replaceChildren(retry)
 }
}
// Pages far away give their memory back and keep their height.
function drop(cell){
 if(!cell.dataset.state)return;
 cell.style.minHeight=cell.offsetHeight+'px';delete cell.dataset.state;cell.replaceChildren()
}
function arrive(n){
 if(n===current)return;
 current=n;
 [...strip.querySelectorAll('.stripPage')].forEach((cell,i)=>Math.abs(i-n)<=REACH?i>=n-1&&fill(cell,i):drop(cell));
 by('stripCount').textContent=(n+1)+' / '+view().total;
 clearTimeout(timer);
 timer=setTimeout(()=>{if(strip&&view().item===item)view().go(file,current)},700)
}
function open(){
 const v=view();
 if(strip||!v.total||v.item.kind==='ebook')return;
 item=v.item;file=v.file;const start=v.page,total=v.total;
 const layer=text('div','','webtoon'),bar=text('div','','stripBar'),back=text('button','Pages','btn'),count=text('span',(start+1)+' / '+total,'small');
 count.id='stripCount';back.type='button';bar.append(back,count);
 strip=text('div','','strip');strip.tabIndex=0;
 for(let i=0;i<total;i++){const cell=text('div','','stripPage');cell.dataset.page=i;strip.append(cell)}
 if(item.files[file+1]){
   const next=text('button','Next chapter','btn primary stripNext');next.type='button';
   next.onclick=async()=>{const to=file+1;close();await view().go(to,0);open()};strip.append(next)
 }
 layer.append(bar,strip);by('readSheet').append(layer);
 current=-1;
 observer=new IntersectionObserver(entries=>{
   // The page across the middle of the screen is the one being read.
   for(const entry of entries)if(entry.isIntersecting)arrive(+entry.target.dataset.page)
 },{root:strip,rootMargin:'-49% 0px -49% 0px'});
 strip.querySelectorAll('.stripPage').forEach(cell=>observer.observe(cell));
 for(let i=Math.max(0,start-1);i<Math.min(total,start+REACH);i++)fill(strip.children[i],i);
 strip.children[start].scrollIntoView();
 close=(stay=false)=>{
   observer?.disconnect();clearTimeout(timer);
   const at=Math.max(0,current);layer.remove();strip=observer=null;close=()=>{};
   if(!stay&&view().item===item)view().go(file,at)
 };
 back.onclick=()=>{profilePrefs.title(item,{scroll:false});close()};
 profilePrefs.title(item,{scroll:true});strip.focus()
}
window.webtoon={open,close:stay=>close(stay),get on(){return !!strip}};

// A title read this way opens this way again.
let opened='';
document.addEventListener('readerPage',()=>{
 const v=view();
 if(!v.item||strip||opened===v.item.id)return;
 opened=v.item.id;
 if(v.item.kind!=='ebook'&&profilePrefs.title(v.item).scroll)open()
});
by('readSheet').addEventListener('close',()=>{close(true);opened=''})
})();
