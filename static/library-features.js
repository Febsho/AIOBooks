/* Overview editing, collections, author pages and shareable statistics. */
const libraryFeatures=(()=>{
 const labels={continue:'Continue',stats:'Statistics',goal:'Yearly goal',recent:'Recently added',next:'Up next in series',downloads:'Downloads',
   collections:'Collections',wishlist:'Wishlist',finished:'Finished this year',library:'Your library'};
 const button=(label,action,cls='btn')=>Object.assign(text('button',label,cls),{type:'button',onclick:action});
 function sheet(title){
   const dialog=text('dialog','','featureSheet glass'),header=text('header','','featureHeader'),body=text('div','','featureBody');
   dialog.setAttribute('aria-label',title);
   const close=button('×',()=>dialog.close(),'mIcon glass');close.setAttribute('aria-label','Close');
   header.append(text('h2',title),close);dialog.append(header,body);document.body.append(dialog);
   dialog.addEventListener('close',()=>dialog.remove(),{once:true});dialog.showModal();
   return {dialog,header,body}
 }
 function editHome(){
   const {body}=sheet('Edit Overview'),state=profilePrefs.home();
   function draw(focus){
     body.replaceChildren(...state.order.map((id,i)=>{
       const row=text('div','','featureRow'),check=text('input'),label=text('label'),actions=text('div','','actions');
       check.type='checkbox';check.checked=!state.hidden.includes(id);check.onchange=()=>{
         state.hidden=check.checked?state.hidden.filter(x=>x!==id):[...state.hidden,id];save()
       };
       label.append(check,text('span',labels[id]));
       for(const [step,word,icon] of [[-1,'up','↑'],[1,'down','↓']]){
         const move=button(icon,()=>{[state.order[i],state.order[i+step]]=[state.order[i+step],id];save();draw(id+word)});
         move.dataset.move=id+word;move.setAttribute('aria-label','Move '+labels[id]+' '+word);move.disabled=!state.order[i+step];actions.append(move)
       }
       row.append(label,actions);return row
     }));
     if(focus)body.querySelector('[data-move="'+focus+'"]:not(:disabled)')?.focus()
   }
   const save=()=>profilePrefs.set('home',{order:[...state.order],hidden:[...state.hidden]});
   draw()
 }
 const series=item=>String(item.facets?.series||item.series||'').split(',')[0].trim();
 function seriesInfo(item){
   const facet=series(item),pattern=/\s+(?:#\s*|(?:book|volume|vol\.?|part)\s+)(\d+(?:\.\d+)?)\b/i;
   for(const input of [facet,item.title]){
     const match=pattern.exec(input||'');if(!match)continue;
     const name=nameKey(input===item.title&&facet&&facet!==item.title?facet:input.slice(0,match.index));
     if(name)return {name,number:Number(match[1])}
   }
   return null
 }
 function next(item,items){
   const info=seriesInfo(item);if(!info)return;
   return items.filter(b=>b.id!==item.id&&b.kind===item.kind&&!savedBooks.isFinished(b)&&
       (navigator.onLine&&!offlineTitles.locked()||offlineTitles.has(b.id)))
     .map(book=>({book,info:seriesInfo(book)}))
     .filter(row=>row.info?.name===info.name&&row.info.number>info.number)
     .sort((a,b)=>a.info.number-b.info.number)[0]?.book
 }
 async function catalogNext(item){
   const info=seriesInfo(item),name=(item.author||'').split(',')[0].trim();
   if(!info||!name||!navigator.onLine||offlineTitles.locked())return;
   try{
     const {books=[]}=await api('/author',{name,lang:item.language||''});
     return books.filter(book=>nameKey(book.series)===info.name&&Number(book.number)>info.number&&book.kind===item.kind&&!window.libraryMatch?.(book))
       .sort((a,b)=>Number(a.number)-Number(b.number))[0]
   }catch{}
 }
 function nameForm(value,save){
   const form=text('form','','featureRow'),field=text('input');
   field.value=value;field.required=true;field.maxLength=80;field.placeholder='Collection name';field.setAttribute('aria-label','Collection name');
   form.append(field,text('button',value?'Rename':'Create','btn primary'));
   form.onsubmit=e=>{e.preventDefault();if(field.value.trim())save(field.value.trim())};return form
 }
 function collectionPicker(item){
   const {body}=sheet('Add to collection');
   function draw(){
     body.replaceChildren(...profilePrefs.collections().map(c=>{
       const b=button(c.name,()=>{
         const items=c.items.includes(item.id)?c.items.filter(id=>id!==item.id):[...c.items,item.id];
         try{profilePrefs.set(c.key,{name:c.name,items,created:c.created});draw()}catch(error){notify(error.message)}
       },'featureChoice');
       b.setAttribute('aria-pressed',String(c.items.includes(item.id)));return b
     }),nameForm('',name=>{create(name,[item.id]);draw()}))
   }
   draw()
 }
 function create(name,items=[]){
   const id=crypto.randomUUID?.()||Array.from(crypto.getRandomValues(new Uint8Array(16)),b=>b.toString(16).padStart(2,'0')).join('');
   profilePrefs.set('collection.'+id,{name,items,created:Date.now()})
 }
 function collectionRow(root,items,drawShelf){
   const header=text('div','','featureTitle'),rail=text('div','','featureChips');
   header.append(text('h2','Collections'),button('New',()=>{
     const {body,dialog}=sheet('New collection');body.append(nameForm('',name=>{create(name);dialog.close()}))
   }));
   const collections=profilePrefs.collections().sort((a,b)=>b.created-a.created);
   collections.forEach(c=>rail.append(button(c.name,()=>openCollection(c.key,items,drawShelf))));
   if(!collections.length)rail.append(text('p','Group titles by series, topic or reading list.','small'));
   root.append(header,rail)
 }
 function openCollection(key,items,drawShelf){
   const {body,dialog}=sheet('Collection');
   function draw(){
     const c=profilePrefs.collections().find(x=>x.key===key);if(!c)return dialog.close();
     const titles=c.items.map(id=>items.find(x=>x.id===id)).filter(Boolean);
     body.replaceChildren();
     if(titles.length)drawShelf(body,c.name,titles,item=>item.author);
     else body.append(text('h3',c.name),text('p','No titles in this collection. Add titles from My Library.','small'));
     for(const item of titles){
       const row=text('div','','featureRow');
       row.append(text('span',item.title),button('Remove',()=>{
         profilePrefs.set(key,{name:c.name,items:c.items.filter(id=>id!==item.id),created:c.created});draw()
       }));body.append(row)
     }
     body.append(nameForm(c.name,name=>{profilePrefs.set(key,{name,items:c.items,created:c.created});draw()}),
       button('Delete collection',async()=>{
         if(await ask('Delete “'+c.name+'”?','Your titles stay in My Library.','Delete'))profilePrefs.set(key,null),dialog.close()
       },'btn danger'))
   }
   draw()
 }
 function authorButton(book){
   const name=book.authorNames?.[0]||book.author;
   if(!name)return text('span','Unknown author');
   return button(name,()=>author(name,book.lang),'authorLink')
 }
 async function author(name,lang){
   const {dialog,header,body}=sheet(name);dialog.classList.add('authorPage');
   const controls=text('div','','featureChips'),list=text('div'),owned=text('div'),status=text('p','Loading books …','notice');
   status.setAttribute('role','status');
   const follow=button('',async e=>{
     await savedBooks.apply(e.currentTarget,savedBooks.followed(name)?'unfollow':'follow',{author:name});paintFollow()
   });
   function paintFollow(){const on=savedBooks.followed(name);follow.textContent=on?'Following':'Follow';follow.setAttribute('aria-pressed',String(on))}
   paintFollow();
   header.insertBefore(follow,header.lastChild);
   const dates=text('input'),dateLabel=text('label','','dateToggle');
   dates.type='checkbox';dates.onchange=draw;dateLabel.append(dates,text('span','Release dates'));
   let books=[],sort='Popular';
   for(const label of ['Popular','Newest','Series']){
     const b=button(label,()=>{sort=label;draw()});controls.append(b)
   }
   controls.append(dateLabel);
   const library=(window.readerView?.library()||[]).filter(b=>creators(b).includes(nameKey(name))).sort((a,b)=>a.title.localeCompare(b.title,undefined,{numeric:true}));
   function render(root,rows,title,local=false){
     root.replaceChildren();
     if(!rows.length)return;
     const grid=text('div','','grid authorGrid');
     for(const book of rows){
       const found=local?book:window.libraryMatch?.(book),card=tile({...book,short:book.short||book.title},null,false,!local);
       if(local){const poster=card.querySelector('.poster');card.onclick=()=>window.playLibraryItem(found,poster)}
       if(dates.checked&&book.released){const badge=text('span',book.released,'releaseBadge');badge.setAttribute('aria-label','Released '+book.released);card.querySelector('.poster')?.append(badge)}
       if(!local&&sort==='Series'&&book.series)card.append(text('span',book.series+(book.number!=null?' #'+book.number:''),'small'))
       grid.append(card)
     }
     root.append(text('h3',title),grid)
   }
   function draw(){
     for(const b of controls.querySelectorAll('button'))b.setAttribute('aria-pressed',String(b.textContent===sort));
     render(owned,library,'In your library',true);
     const ordered=[...books];
     if(sort==='Newest')ordered.sort((a,b)=>(b.released||'').localeCompare(a.released||'')||(b.votes||0)-(a.votes||0));
     if(sort==='Series')ordered.sort((a,b)=>(a.series||'\uffff').localeCompare(b.series||'\uffff')||
       (a.number??Infinity)-(b.number??Infinity)||(b.votes||0)-(a.votes||0));
     render(list,ordered,'Books by '+name)
   }
   body.append(owned,controls,status,list);draw();
   async function load(){
     status.hidden=false;status.textContent='Loading books …';
     try{
       try{books=(await api('/author',{name,...(lang?{lang}:{})})).books||[]}
       catch(error){
         if(error.status!==404)throw error;
         const {groups=[]}=await api('/catalog',{q:name,kind:'audio'}).catch(()=>({}));
         books=uniqueBooks(groups.flatMap(group=>group.items)).filter(book=>creators(book).includes(nameKey(name)))
       }
       if(!dialog.open)return;
       status.hidden=books.length>0;status.textContent='No catalog books found for this author.';draw()
     }catch(error){
       if(!dialog.open)return;
       status.textContent=error.status===404?(library.length?'':'No books found for this author.'):error.message;
       if(error.status!==404)status.append(' ',button('Retry',load))
     }
   }
   load()
 }
 async function imageAction(canvas,name,action){
   const blob=()=>new Promise((resolve,reject)=>canvas.toBlob(value=>value?resolve(value):reject(Error('Could not export the image.')),'image/png'));
   if(action==='copy'){
     if(!navigator.clipboard?.write||!window.ClipboardItem)throw Error('Image copying is unavailable in this browser.');
     await navigator.clipboard.write([new ClipboardItem({'image/png':blob()})]);return
   }
   const value=await blob(),file=new File([value],name,{type:'image/png'});
   if(action==='share'){
     if(!navigator.canShare?.({files:[file]}))throw Error('File sharing is unavailable in this browser.');
     await navigator.share({files:[file]});return
   }
   const link=text('a');link.href=URL.createObjectURL(value);link.download=name;link.click();
   setTimeout(()=>URL.revokeObjectURL(link.href),4000)
 }
 function exportButtons(canvas,name,status){
   const actions=text('div','','actions');
   for(const [action,label] of [['download','Save image'],['copy','Copy image'],['share','Share image']]){
     const control=button(label,async()=>{
       try{await imageAction(canvas,name,action);status.textContent={download:'Image saved.',copy:'Image copied.',share:'Image shared.'}[action]}
       catch(error){if(error.name!=='AbortError')status.textContent=error.message}
     });
     if(action==='share'&&!navigator.share)control.hidden=true;
     actions.append(control)
   }
   return actions
 }
 function review(stats,items){
   const {body}=sheet('Year in review'),year=new Date().getFullYear(),months=Array(12).fill(0),authors=new Map(),days=[];
   let seconds=0;
   for(const [day,rows] of Object.entries(stats)){
     const [y,m,d]=day.split('-').map(Number);if(y!==year)continue;
     let active=false;
     for(const [id,row] of Object.entries(rows)){
       seconds+=row.seconds;months[m-1]+=row.seconds;active||=row.seconds>0||row.pages>0;
       const name=items.find(item=>item.id===id)?.author;
       if(name&&row.seconds>0)authors.set(name,(authors.get(name)||0)+row.seconds)
     }
     if(active)days.push(Date.UTC(y,m-1,d))
   }
   let run=0,best=0,last;
   for(const day of days.sort((a,b)=>a-b)){run=day-last===86400000?run+1:1;best=Math.max(run,best);last=day}
   const total=savedBooks.finished(year).length,top=[...authors].sort((a,b)=>b[1]-a[1])[0]?.[0]||'—';
   const cards=[['Year in review',''],['Hours reading and listening',(seconds/3600).toFixed(1)],['Finished titles',String(total)],
     ['Top author',top],['Longest streak',best+(best===1?' day':' days')],['Monthly rhythm','']];
   const select=text('select'),canvas=text('canvas','','reviewCanvas'),status=text('p','','small');
   select.setAttribute('aria-label','Review card');status.setAttribute('role','status');
   cards.forEach(([label],i)=>select.add(new Option(label,i)));canvas.width=900;canvas.height=1050;
   function draw(){
     const index=Number(select.value),[label,value]=cards[index],g=canvas.getContext('2d'),gradient=g.createLinearGradient(0,0,900,1050);
     const accent=getComputedStyle(document.body).getPropertyValue('--accent').trim()||'#ffcb9c';
     gradient.addColorStop(0,'#38343e');gradient.addColorStop(1,'#151326');
     g.fillStyle=gradient;g.fillRect(0,0,900,1050);g.fillStyle=accent;g.font='600 42px system-ui';g.fillText('AIOBooks  ·  '+year,65,136);
     g.fillStyle='#fff';g.font='bold 72px Georgia, serif';g.fillText(label,65,250,770);
     g.font='bold 130px system-ui';if(value)g.fillText(value,65,560,770);
     function metric(title,value,x,y,width){
       g.fillStyle='#d5cfdb';g.font='32px system-ui';g.fillText(title,x,y,width);
       g.fillStyle='#fff';g.font='bold 48px system-ui';g.fillText(value,x,y+59,width)
     }
     if(!index){
       metric('Hours',cards[1][1],65,353,215);metric('Finished',String(total),320,353,215);
       metric('Best streak',best+(best===1?' day':' days'),570,353,235);metric('Top author',top,65,515,770);
       g.font='600 36px system-ui';g.fillText('Monthly rhythm',65,680)
     }
     if(!value)months.forEach((time,i)=>{
       const x=65+i*64,h=Math.max(8,time/Math.max(1,...months)*(index?420:140));
       g.fillStyle=time?accent:'#ffffff35';g.fillRect(x,895-h,44,h);
       g.fillStyle='#fff';g.font='22px system-ui';g.fillText('JFMAMJJASOND'[i],x+13,934)
     });
     canvas.setAttribute('aria-label',label+(value?' '+value:index===0?' '+cards.slice(1,5).map(card=>card.join(' ')).join(', ')+', monthly rhythm':' '+months.map((s,i)=>'Month '+(i+1)+' '+Math.round(s/60)+' minutes').join(', ')))
   }
   select.onchange=draw;body.append(select,canvas,exportButtons(canvas,'AIOBooks '+year+'.png',status),status);draw()
 }
 return {labels,sheet,editHome,series,next,catalogNext,collectionRow,collectionPicker,authorButton,author,exportButtons,review}
})();
