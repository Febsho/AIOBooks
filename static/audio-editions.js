/* Audible chapter metadata used by the native player. Media always comes from My Library. */
const audioEditions=(()=>{
 const key=item=>'aio.audioChapters.'+$('user').textContent+'.'+item.id;
 const read=item=>{try{return JSON.parse(localStorage.getItem(key(item)))}catch{return null}};
 function store(item,value){try{if(value)localStorage.setItem(key(item),JSON.stringify(value));else localStorage.removeItem(key(item))}catch{}}
 const tolerance=duration=>Math.max(180,duration*.035);
 const compact=s=>String(s||'').normalize('NFKD').toLowerCase().replace(/\p{M}/gu,'').replace(/[^\p{L}\p{N}]+/gu,' ').trim();
 const main=s=>String(s||'').split(/\s*(?::|\(|\[|\s+[—–]\s+)\s*/u)[0].trim();
 async function find(query,signal){
   const {stores}=await api('/edition',{query:query.slice(0,200)});
   const outcomes=await Promise.allSettled([['com','us'],['de','de']].map(async ([store,region])=>{
     const products=stores[store];
     return (products||[]).slice(0,10).filter(p=>/^[A-Z0-9]{10}$/.test(p.asin)&&p.title&&Number(p.runtime_length_min)>0)
       .map(p=>({asin:p.asin,title:p.title,subtitle:p.subtitle,authors:(p.authors||[]).map(a=>a.name).filter(Boolean),
         narrator:(p.narrators||[]).map(n=>n.name).filter(Boolean).join(', '),duration:p.runtime_length_min*60,region,store}))
   }));
   if(outcomes.every(row=>row.status==='rejected'))throw Error('Audible cannot be reached right now. File chapters are available.');
   return outcomes.flatMap(row=>row.status==='fulfilled'?row.value:[])
 }
 async function chapters(edition,duration,signal,manual){
   const result=await api('/edition',{asin:edition.asin,region:edition.region});
   const length=result.runtimeLengthMs/1000,intro=(result.brandIntroDurationMs||0)/1000,gap=Math.abs(length-duration);
   if(result.asin!==edition.asin||result.region!==edition.region||!(length>0)||intro<0||intro>=length||
       (!manual&&gap>tolerance(duration))||!Array.isArray(result.chapters)||result.chapters.length<2||result.chapters.length>2000)
     throw Error('This edition has no matching chapter list.');
   let end=0;
   for(const chapter of result.chapters){
     const start=chapter.startOffsetMs/1000,len=chapter.lengthMs/1000;
     if(!(start>=0&&start<length&&start>=end-.001&&len>0)||typeof chapter.title!=='string')throw Error('This edition has an invalid chapter list.');
     end=start+len
   }
   if(end>length+.001||Math.abs(end-length)>tolerance(duration))throw Error('The chapter lengths do not match this edition.');
   const shift=result.chapters[0].startOffsetMs===0&&end+intro<=length+.001?intro:0;
   const cuts=result.chapters.map(row=>({at:gap>tolerance(duration)?row.startOffsetMs/1000:(row.startOffsetMs/1000+shift)*duration/length,title:row.title}))
     .filter(cut=>cut.at<duration);
   if(cuts.length<2)throw Error('The chapters do not fit this audiobook.');
   const source='Official chapters · '+[edition.title,edition.narrator].filter(Boolean).join(', ')+(gap>tolerance(duration)?' · Chapters may be shifted.':'');
   return {cuts,source,duration}
 }
 async function automatic(item,duration){
   if(!window.prefs?.onlineChapters||!navigator.onLine||offlineTitles.locked()||!item.author)return null;
   const controller=new AbortController(),timer=setTimeout(()=>controller.abort(),9000),signal=controller.signal;
   try{
     const matches=(await find(main(item.title)+' '+item.author,signal)).filter(row=>compact(main(row.title))===compact(main(item.title))&&
       row.authors.some(name=>compact(item.author).includes(compact(name)))&&Math.abs(row.duration-duration)<=tolerance(duration));
     matches.sort((a,b)=>Math.abs(a.duration-duration)-Math.abs(b.duration-duration));
     if(matches.length){const match=await chapters(matches[0],duration,signal,false);store(item,match);return match}
   }catch{}finally{clearTimeout(timer)}
   return null
 }
 function picker(item,duration,apply){
   const {body,dialog}=libraryFeatures.sheet('Choose edition'),form=text('form','','featureRow'),query=text('input'),status=text('p','','small'),results=text('div','','editionResults');
   const file=text('button','Use file chapters','btn');file.onclick=()=>{store(item,null);apply(null);dialog.close()};
   query.type='search';query.value=main(item.title)+' '+item.author;query.setAttribute('aria-label','Title or author');query.maxLength=200;
   form.append(query,text('button','Search','btn'));status.setAttribute('role','status');body.append(file,form,status,results);
   let request,timer;
   dialog.addEventListener('close',()=>{request?.abort();clearTimeout(timer)});
   function lookup(){
     request?.abort();clearTimeout(timer);request=new AbortController();
     const term=query.value.trim(),run=request;
     results.replaceChildren();
     if(!navigator.onLine||offlineTitles.locked()||!window.prefs?.onlineChapters){
       status.textContent='Go online and enable “Look up chapters online” in Settings to search.';return
     }
     if(term.length<2){status.textContent='Enter a title or author.';return}
     status.textContent='Searching editions …';
     const time=setTimeout(()=>run.abort(),10000);
     find(term,run.signal).then(editions=>{
       if(run!==request||!dialog.open)return;
       status.textContent=editions.length?'':'No editions found.';
       editions.sort((a,b)=>Math.abs(a.duration-duration)-Math.abs(b.duration-duration));
       for(const edition of editions){
         const row=text('button','','featureChoice');
         row.append(text('strong',edition.title),text('small',[edition.subtitle,edition.authors.join(', '),edition.narrator,'Audible.'+edition.store,
           Math.round(edition.duration/60)+' min'].filter(Boolean).join(' · ')));
         if(Math.abs(edition.duration-duration)>tolerance(duration))row.append(text('small','Chapters may be shifted.'));
         row.onclick=async()=>{
           if(form.inert)return;form.inert=results.inert=true;status.textContent='Loading chapters …';
           const stop=setTimeout(()=>run.abort(),10000);
           try{const entry=await chapters(edition,duration,run.signal,true);if(dialog.open){store(item,entry);apply(entry);dialog.close()}}
           catch(error){if(dialog.open)status.textContent=error.name==='AbortError'?'Chapter lookup timed out. Search again.':error.message}
           finally{clearTimeout(stop);form.inert=results.inert=false}
         };
         results.append(row)
       }
     }).catch(error=>{if(run===request&&dialog.open)status.textContent=error.message}).finally(()=>clearTimeout(time))
   }
   form.onsubmit=e=>{e.preventDefault();lookup()};query.oninput=()=>{clearTimeout(timer);timer=setTimeout(lookup,350)};lookup()
 }
 return {read,picker,automatic}
})();
