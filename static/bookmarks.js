// Bookmarks with notes. Kept on this device, so they work offline, and synced for each profile.
window.bookmarks=(()=>{
 let rows={},owner='',timer=0,running=null;
 const user=()=>window.activeProfileKey||'';
 const key=()=>'aio.bookmarks.'+owner;
 function load(){
   if(owner===user())return;
   owner=user();rows={};
   if(owner)try{rows=JSON.parse(localStorage.getItem(key()))||{}}catch{}
 }
 function keep(){
   try{localStorage.setItem(key(),JSON.stringify(rows))}catch{}
   document.dispatchEvent(new Event('bookmarksChanged'))
 }
 // `unsent` marks changes the server does not have yet; it stays on this device.
 const plain=({unsent,...row})=>row;
 async function sync(){
   load();clearTimeout(timer);timer=0;
   if(!owner)return;
   if(running){await running;if(!Object.values(rows).some(r=>r.unsent))return}
   const name=owner;
   running=(async()=>{
     let changes;
     do{
       changes=Object.values(rows).filter(r=>r.unsent).slice(0,3).map(plain); // Stays below the request limit, however long the notes are.
       const {bookmarks:remote}=await api('/bookmarks',{changes});
       if(owner!==name||user()!==name)return;
       const sent=new Map(changes.map(r=>[r.id,r.at])),next={};
       for(const row of remote)next[row.id]=row;
       // Edited again while the request was running.
       for(const row of Object.values(rows))if(row.unsent&&sent.get(row.id)!==row.at)next[row.id]=row;
       rows=next;keep()
     }while(changes.length===3)
   })();
   try{await running}finally{running=null}
 }
 const later=()=>{clearTimeout(timer);timer=setTimeout(()=>sync().catch(()=>{}),800)};
 function put(row){
   load();
   if(!owner)return;
   rows[row.id]={...row,at:Math.max(Date.now(),(rows[row.id]?.at||0)+1),unsent:true};keep();later()
 }
 document.addEventListener('visibilitychange',()=>{if(user())sync().catch(()=>{})});
 setInterval(()=>{if(user()&&!document.hidden)sync().catch(()=>{})},60000);
 window.addEventListener('mediaLogout',()=>{clearTimeout(timer);rows={};owner=''});
 return {
   sync,
   of(item){load();return Object.values(rows).filter(r=>!r.deleted&&r.item===item).sort((a,b)=>a.file-b.file||a.place-b.place||a.created-b.created)},
   quotes(){load();return Object.values(rows).filter(r=>!r.deleted&&r.quote).sort((a,b)=>b.created-a.created)},
   add(mark){
     const id=Array.from(crypto.getRandomValues(new Uint8Array(16)),b=>b.toString(16).padStart(2,'0')).join('');
     put({id,created:Date.now(),label:'',text:'',...mark});return id
   },
   edit(id,text){load();if(rows[id])put({...rows[id],text})},
   remove(id){load();if(rows[id])put({id,deleted:true,at:rows[id].at})}
 }
})();
