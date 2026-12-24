/* Profile-scoped saved catalog state. Device preferences stay local. */
const savedBooks=(()=>{
 const empty=()=>({wishlist:[],authors:[],hidden:[],yearGoal:0,finished:[]});
 let state=empty(),available=false,session=0,queue=Promise.resolve(),newsRequest;
 let owner='',outbox=[];
 const store=()=>{if(owner)try{localStorage.setItem('aio.saved.'+owner,JSON.stringify({state,outbox}))}catch{}};
 const yearOf=row=>new Date(row.at).getFullYear();
 const finished=(year=new Date().getFullYear())=>state.finished.filter(row=>yearOf(row)===year);
 const update=()=>{
   document.dispatchEvent(new Event('savedBooksChanged'));
 };
 function reset(){
   ++session;available=false;state=empty();queue=Promise.resolve();newsRequest=null;outbox=[];owner='';
   update()
 }
 addEventListener('mediaLogout',reset);
 async function request(body){
   try{return await api('/saved',body)}
   catch(error){if(error.status===404||error.status===405)return null;throw error}
 }
 function change(action,data={}){
   const id=session;
   const result=queue.then(async()=>{
     if(id!==session||(action!=='get'&&!available))return false;
     const next=await request({action,...data});
     if(id!==session)return false;
     if(!next)return false
     if(JSON.stringify(state.authors)!==JSON.stringify(next.authors))newsRequest=null;
     if(action==='get'&&outbox.length){
       for(const entry of outbox){
         const row=entry.row;next.finished=next.finished.filter(finished=>finished.key!==row.key);
         if(entry.action==='finish')next.finished.push(row)
       }
     }
     state=next;available=true;store();update();return true
   });
   queue=result.catch(()=>{});
   return result
 }
 async function start(){
   reset();owner=window.activeProfileKey||'';
   try{const local=JSON.parse(localStorage.getItem('aio.saved.'+owner));if(local){state=local.state;outbox=local.outbox;available=true;update()}}catch{}
   await refresh()
 }
 let refreshing=false;
 async function refresh(){
   if(!owner||refreshing||!navigator.onLine||offlineTitles.locked())return;
   refreshing=true;const id=session;
   try{
     if(!await change('get')||id!==session)return;
     while(outbox.length&&session===id){
       const entry=outbox[0];await change(entry.action,entry.row);
       if(session===id&&outbox[0]===entry){outbox.shift();store()}
     }
   }catch{}finally{refreshing=false}
 }
 addEventListener('online',refresh);
 document.addEventListener('visibilitychange',()=>{if(!document.hidden)refresh()});
 function news(){
   if(!available||!state.authors.length)return Promise.resolve([]);
   if(!newsRequest){
     const pending=request({action:'news'}).then(data=>data?.books||[]).catch(()=>{
       if(newsRequest===pending)newsRequest=null;
       return []
     });
     newsRequest=pending
   }
   return newsRequest
 }
 const short=book=>window.prefs?.shortTitles===false?book.title:book.short||book.title;
 const comparable=s=>String(s||'').normalize('NFKD').toLowerCase().replace(/\p{M}/gu,'').replace(/ß/g,'ss').replace(/[^\p{L}\p{N}]+/gu,' ').trim();
 const completionKey=(title,author)=>[title,author].map(value=>value.normalize('NFKC').toLowerCase()
   .replace(/ß/g,'ss').replace(/ς/g,'σ').replace(/\|/g,' ').trim().replace(/\s+/g,' ')).join('|');
 function libraryKey(book){
   const title=(book.short||book.title||'').replace(/\s*[([](?:unabridged|ungekürzt|(?:german|english|french) edition)[)\]]|:\s*a novel\s*$/gi,'').trim();
   return [title,book.author].map(comparable).join('|')
 }
 const hidden=new Set();
 document.addEventListener('savedBooksChanged',()=>{
   hidden.clear();
   state.hidden.forEach(book=>hidden.add(book.id))
 });
 const language=()=>$('discoveryLanguage').value;
 const isHidden=book=>hidden.has(book.id);
 const visible=book=>!isHidden(book)&&(!language()||!book.lang||book.lang===language())&&
   (!window.prefs?.hideOwned||!window.libraryMatch?.(book));
 function button(label,action,pressed){
   const el=text('button',label,'btn');
   el.type='button';
   if(pressed!==undefined)el.setAttribute('aria-pressed',String(pressed));
   el.onclick=action;return el
 }
 async function apply(el,action,data){
   const id=session;
   el.disabled=true;
   try{return await change(action,data)}
   catch(error){if(id===session)notify(error.message);return false}
   finally{el.disabled=false}
 }
 function isBookmarked(id){return state.wishlist.some(book=>book.id===id)}
 function paintBookmark(el){
   const added=isBookmarked(el.dataset.bookmark);
   const label=added?'Remove from Wishlist':'Add to Wishlist';
   el.setAttribute('aria-label',label);el.title=label;
   el.setAttribute('aria-pressed',String(added))
 }
 document.addEventListener('savedBooksChanged',()=>{
   document.querySelectorAll('[data-bookmark]').forEach(paintBookmark)
 });
 function bookmark(book){
   const el=actionIcon('Add to Wishlist','bookmark');
   el.onclick=()=>{
     const added=isBookmarked(book.id);
     return apply(el,added?'unwish':'wish',added?{id:book.id}:{book})
   };
   el.dataset.bookmark=book.id;
   paintBookmark(el);
   return el
 }
 function detail(info,book){
   info.querySelector('.ownActions [data-bookmark]')?.remove();
   if(available)info.querySelector('.ownActions').append(bookmark(book))
 }
 function wishlist(root){
   if(!state.wishlist.length)return;
   const section=text('section','','shelf wishlist');
   const head=text('div','','shelfhead'),rail=text('div','','rail');
   head.append(shelfHeading('Wishlist',()=>showCollection('Wishlist',()=>state.wishlist,{empty:'Your wishlist is empty.'})));
   for(const book of state.wishlist.slice(0,12))rail.append(tile(book,null,false,true));
   section.append(head,rail);root.append(section)
 }
 let draft=12;
 const presets=[6,12,24,52],goalForm=$('yearGoalForm');
 function paintGoal(){
   $('yearGoalBooks').value=quantity(draft,'book');
   $('goalLess').disabled=draft<=1;$('goalMore').disabled=draft>=1000;
   for(const option of goalForm.querySelector('.goalPresets').children)
     option.setAttribute('aria-pressed',String(Number(option.textContent)===draft))
 }
 function editGoal(){
   draft=state.yearGoal||12;paintGoal();$('clearYearGoal').hidden=!state.yearGoal;
   $('yearGoalDialog').showModal()
 }
 goalForm.querySelector('.goalPresets').replaceChildren(...presets.map(value=>button(String(value),()=>{
   draft=value;paintGoal()
 })));
 $('goalLess').onclick=()=>{draft--;paintGoal()};
 $('goalMore').onclick=()=>{draft++;paintGoal()};
 async function saveGoal(control,books){
   if($('saveYearGoal').disabled||$('clearYearGoal').disabled)return;
   const other=control===$('saveYearGoal')?$('clearYearGoal'):$('saveYearGoal');
   other.disabled=true;
   try{if(await apply(control,'goal',{books}))$('yearGoalDialog').close()}
   finally{other.disabled=false}
 }
 $('clearYearGoal').onclick=()=>saveGoal($('clearYearGoal'),0);
 goalForm.onsubmit=e=>{e.preventDefault();saveGoal($('saveYearGoal'),draft)};
 function goal(){
   const year=new Date().getFullYear(),count=state.finished.filter(({at})=>new Date(at).getFullYear()===year).length;
   const box=button('',finishedList),ring=text('span','','dRing');
   box.className='dCard yearGoal';
   ring.style.setProperty('--done',state.yearGoal?Math.min(100,count/state.yearGoal*100):0);
   ring.append(text('strong',String(count)));ring.setAttribute('aria-hidden','true');
   const copy=text('span','','goalCopy');
   copy.append(text('strong',state.yearGoal?count+' of '+state.yearGoal+' this year':quantity(count,'book')+' this year'),
     text('span',state.yearGoal?'View finished titles':'View finished titles and set a goal'));
   box.append(ring,copy);return box
 }
 function settings(root,year){
   root.replaceChildren();year.replaceChildren();
   if(!available)return;
   year.append(goal());
   function list(title,entries,emptyLabel,action,label,value){
     const section=text('section','','prefGroup'),card=text('div','','insetGroup');
     section.append(text('h3',title,'groupTitle'),card);
     if(!entries.length)card.append(text('p',emptyLabel,'prefLabel'));
     for(const entry of entries){
       const row=text('div','','prefRow groupRow');
       row.append(text('span',entry.name||[entry.title,entry.author].filter(Boolean).join(' · ')),
         button(label,e=>apply(e.currentTarget,action,value(entry))));
       card.append(row)
     }
     root.append(section)
   }
   list('Followed authors',state.authors,'No followed authors.','unfollow','Unfollow',({name})=>({author:name}));
   list('Hidden titles',state.hidden,'No hidden titles.','unhide','Restore',({id})=>({id}))
 }
 function isFinished(book){
   const key=completionKey(book.title,book.author||'');
   return state.finished.some(row=>row.key===key)
 }
 // Finished and not started again since: a repeated title belongs to "Continue" once more.
 function setAside(book,mark){
   const key=completionKey(book.title,book.author||''),entry=state.finished.find(row=>row.key===key);
   return !!entry&&(!mark?.at||!(mark.done<.95)||mark.at<entry.at+60000)
 }
 function finishedList(){
   const {dialog,body}=libraryFeatures.sheet('Finished this year');
   function draw(){
     body.replaceChildren(button(state.yearGoal?'Edit yearly goal':'Set yearly goal',editGoal));
     const rows=finished();
     if(!rows.length)body.append(text('p','No titles finished this year.','notice'));
     for(const row of [...rows].sort((a,b)=>b.at-a.at)){
       const line=text('div','','featureRow');
       line.append(text('span',[row.title,row.author].filter(Boolean).join(' · ')),
         button('Remove',async()=>{try{await finish(row,false)}catch(error){notify(error.message)}}));
       body.append(line)
     }
   }
   document.addEventListener('savedBooksChanged',draw);
   dialog.addEventListener('close',()=>document.removeEventListener('savedBooksChanged',draw),{once:true});
   draw()
 }
 async function finish(book,finished=true){
   if(!owner||!book?.title)return;
   const {title,kind}=book,author=book.author||'',key=book.key||completionKey(title,author);
   const id=session,action=finished?'finish':'unfinish',row={key,title,author,kind,at:Date.now()};
   if(finished&&isFinished(book))return;
   if(navigator.onLine&&!offlineTitles.locked()){
     try{if(await change(action,row)){if(finished&&book.id)offlineTitles.finished(book);return}}catch(error){
       if(navigator.onLine&&!offlineTitles.locked()&&error.status&&error.status<500)throw error
     }
   }
   if(id!==session)return;
   state.finished=state.finished.filter(entry=>entry.key!==key);
   if(finished)state.finished.push(row);
   outbox=outbox.filter(entry=>entry.row.key!==key);outbox.push({action,row});available=true;
   store();update();if(finished&&book.id)offlineTitles.finished(book)
 }
 const followed=name=>state.authors.some(entry=>entry.name.toLowerCase()===name.toLowerCase());
 const discoveryVersion=()=>JSON.stringify([available,state.hidden,state.authors]);
 // The reader's own stars, one to five.
 const rating=book=>(state.ratings||[]).find(row=>row.key===completionKey(book.title,book.author||''))?.stars||0;
 const rate=(book,stars)=>change(stars?'rate':'unrate',{key:completionKey(book.title,book.author||''),stars,title:book.title,author:book.author||'',kind:book.kind});
 const ratings=()=>state.ratings||[];
 return {rating,rate,ratings,start,refresh,news,visible,isHidden,completionKey,discoveryVersion,short,libraryKey,button,apply,bookmark,detail,wishlist,goal,settings,finish,finished,setAside,isFinished,finishedList,followed,hasGoal:()=>state.yearGoal>0,get available(){return available}};
})();

window.startSavedBooks=savedBooks.start;
if($('user').textContent)savedBooks.start();
