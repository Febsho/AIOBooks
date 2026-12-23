/* Profile-scoped saved catalog state. Device preferences stay local. */
const savedBooks=(()=>{
 const empty=()=>({wishlist:[],authors:[],hidden:[],yearGoal:0,finished:[]});
 let state=empty(),available=false,session=0,queue=Promise.resolve(),newsRequest;
 const finishing=new Set();
 const update=()=>{
   document.dispatchEvent(new Event('savedBooksChanged'));
 };
 function reset(){
   ++session;available=false;state=empty();queue=Promise.resolve();newsRequest=null;finishing.clear();
   update()
 }
 addEventListener('mediaLogout',reset);
 async function request(body){
   const response=await fetch('/saved',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)});
   if(response.status===404||response.status===405)return null;
   const data=await response.json();
   if(!response.ok||data.error)throw Error(data.error||'Unable to update saved titles.');
   return data
 }
 function change(action,data={}){
   const id=session;
   const result=queue.then(async()=>{
     if(id!==session||(action!=='get'&&!available))return false;
     const next=await request({action,...data});
     if(id!==session)return false;
     if(!next){available=false;state=empty();update();return false}
     if(JSON.stringify(state.authors)!==JSON.stringify(next.authors))newsRequest=null;
     state=next;available=true;update();return true
   });
   queue=result.catch(()=>{});
   return result
 }
 async function start(){
   reset();
   await change('get').catch(()=>{})
 }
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
 const visible=book=>!hidden.has(book.id)&&(!language()||!book.lang||book.lang===language())&&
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
   info.querySelector('.savedTitleActions')?.remove();
   if(!available)return;
   const author=info.querySelector('.muted'),actions=text('div','','actions savedTitleActions');
   if(book.author){
     const following=state.authors.some(({name})=>name.toLowerCase()===book.author.toLowerCase());
     const follow=button(following?'Following':'Follow',async e=>{
       if(await apply(e.currentTarget,following?'unfollow':'follow',{author:book.author})&&info.isConnected)detail(info,book)
     },following);
     follow.classList.add('authorFollow');actions.append(follow)
   }
   actions.append(bookmark(book));author.after(actions)
 }
 function wishlist(root){
   if(!state.wishlist.length)return;
   const section=text('section','','shelf wishlist');
   const head=text('div','','shelfhead'),rail=text('div','','rail');
   head.append(text('h2','Wishlist'),button('View all',()=>showCollection('Wishlist',state.wishlist)));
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
   const box=button('',editGoal),ring=text('span','','dRing');
   box.className='dCard yearGoal';
   ring.style.setProperty('--done',state.yearGoal?Math.min(100,count/state.yearGoal*100):0);
   ring.append(text('strong',String(count)));ring.setAttribute('aria-hidden','true');
   const copy=text('span','','goalCopy');
   copy.append(text('strong',state.yearGoal?count+' of '+quantity(state.yearGoal,'book')+' this year':quantity(count,'book')+' this year'),
     text('span',state.yearGoal?'Edit yearly goal':'Set yearly goal'));
   box.append(ring,copy);return box
 }
 function settings(root,year){
   root.replaceChildren();year.replaceChildren();
   if(!available)return;
   year.append(goal());
   function list(title,entries,emptyLabel,action,label,value){
     const section=text('section','','prefGroup');
     section.append(text('h3',title));
     if(!entries.length)section.append(text('p',emptyLabel,'small'));
     for(const entry of entries){
       const row=text('div','','savedPrefRow');
       row.append(text('span',entry.name||[entry.title,entry.author].filter(Boolean).join(' · ')),
         button(label,e=>apply(e.currentTarget,action,value(entry))));
       section.append(row)
     }
     root.append(section)
   }
   list('Followed authors',state.authors,'No followed authors.','unfollow','Unfollow',({name})=>({author:name}));
   list('Hidden titles',state.hidden,'No hidden titles.','unhide','Restore',({id})=>({id}))
 }
 function finish(book,record){
   if(!available||!(record?.done>=.98)||!book.title)return;
   const {title,kind}=book,author=book.author||'',key=completionKey(title,author);
   if(finishing.has(key)||state.finished.some(item=>item.key===key))return;
   const id=session;
   finishing.add(key);
   change('finish',{key,title,author,kind,at:Number.isSafeInteger(record.at)?record.at:Date.now()}).catch(()=>{}).finally(()=>{
     if(id===session)finishing.delete(key)
   })
 }
 const discoveryVersion=()=>JSON.stringify([available,state.hidden,state.authors]);
 return {start,news,visible,discoveryVersion,short,libraryKey,button,apply,bookmark,detail,wishlist,goal,settings,finish,hasGoal:()=>state.yearGoal>0,get available(){return available}};
})();

window.startSavedBooks=savedBooks.start;
if($('user').textContent)savedBooks.start();
