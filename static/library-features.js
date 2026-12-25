/* Overview editing, collections, author pages and shareable statistics. */
const libraryFeatures=(()=>{
 const labels={continue:'Continue',stats:'Statistics',goal:'Yearly goal',recent:'Recently added',next:'Next up',downloads:'Downloads',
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
   if(item.chapter?.custom&&item.chapter.number!=null)return {name:nameKey(item.chapter.title),number:Number(item.chapter.number)};
   const facet=series(item),pattern=/\s+(?:#\s*|(?:book|volume|vol\.?|part|band|teil|tome|issue)\s+)(\d+(?:\.\d+)?)\b/i;
   for(const input of [facet,item.title]){
     const match=pattern.exec(input||'');if(!match)continue;
     const name=nameKey(input===item.title&&facet&&facet!==item.title?facet:input.slice(0,match.index));
     if(name)return {name,number:Number(match[1])}
   }
   // Comic issues are often just "Saga 004".
   const issue=item.kind==='comic'&&/^(.*?\D)\s+0*(\d{1,4})(?:\s*\(\d{4}\))?$/.exec(item.title||'');
   if(issue&&nameKey(issue[1]))return {name:nameKey(issue[1]),number:Number(issue[2])};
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
     const {books=[]}=await api('/author',{name,lang:item.language||'',kind:item.kind});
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
 // Keys that this version does not know stay as they are.
 function saveCollection({key,...value},patch){profilePrefs.set(key,{...value,...patch})}
 function collectionPicker(item){
   const {body}=sheet('Add to collection');
   function draw(){
     body.replaceChildren(...profilePrefs.collections().map(c=>{
       const b=button(c.name,()=>{
         const items=c.items.includes(item.id)?c.items.filter(id=>id!==item.id):[...c.items,item.id];
         try{saveCollection(c,{items});draw()}catch(error){notify(error.message)}
       },'featureChoice pickChoice');
       b.setAttribute('aria-pressed',String(c.items.includes(item.id)));return b
     }),nameForm('',name=>{smartCollections.create({name,items:[item.id]});draw()}))
   }
   draw()
 }
 const collections=()=>profilePrefs.collections().sort((a,b)=>(b.created||0)-(a.created||0));
 function newButton(){const b=actionIcon('New collection','plus');b.classList.add('newCollection');b.onclick=smartCollections.chooser;return b}
 function collectionRow(root){
   const header=text('div','','featureTitle'),rows=collections();
   header.append(shelfHeading('Collections',allCollections),newButton());root.append(header);
   if(!rows.length){
     const empty=button('',smartCollections.chooser,'collectionHint insetGroup'),words=text('span','','rowWords');
     words.append(text('strong','Create a collection'),text('small','Pick titles yourself, or let one fill itself: Marvel, Shonen, Fresh in …'));
     empty.append(glyph('plus'),words,glyph('right'));root.append(empty);return
   }
   const rail=text('div','','collectionRail');
   rail.append(...rows.map(c=>smartCollections.card(c,()=>openCollection(c.key))));root.append(rail)
 }
 function allCollections(){
   const {body,header,dialog}=sheet('Collections'),grid=text('div','','collectionGrid');
   header.insertBefore(newButton(),header.lastChild);body.append(grid);
   const draw=()=>{
     const rows=collections();
     grid.replaceChildren(...rows.map(c=>smartCollections.card(c,()=>openCollection(c.key))));
     if(!rows.length)grid.append(text('p','No collections yet.','notice'))
   };
   const changed=e=>{if(e.detail.startsWith('collection.'))draw()};
   document.addEventListener('profilePreferences',changed);
   dialog.addEventListener('close',()=>document.removeEventListener('profilePreferences',changed),{once:true});draw()
 }
 const collectionOf=key=>profilePrefs.collections().find(c=>c.key===key);
 function openCollection(key){
   const first=collectionOf(key);if(!first)return;
   const leave=()=>$('collection').close();
   const rename=()=>{
     const {dialog,body}=sheet('Rename collection');
     body.append(nameForm(collectionOf(key).name,name=>{saveCollection(collectionOf(key),{name});$('collectionTitle').textContent=name;dialog.close()}))
   };
   const menu=anchor=>glassMenu.open(anchor,[{items:[
     {label:'Rename',action:rename},
     {label:'Remove titles',action:()=>removeTitles(key)},
     ...(collectionOf(key).rule?[{label:'Edit rule',action:()=>smartCollections.editRule('Edit rule',collectionOf(key),value=>{
       saveCollection(collectionOf(key),value);$('collectionTitle').textContent=value.name;drawCollection()})}]:[])]},
     {items:[{label:'Delete collection',danger:true,action:async()=>{
       if(await ask('Delete “'+collectionOf(key).name+'”?','Your titles stay in My Library.','Delete')){leave();profilePrefs.set(key,null)}
     }}]}],{label:'Collection options'});
   showCollection(first.name,()=>collectionOf(key)?smartCollections.titles(collectionOf(key)):[],{local:true,
     note:first.rule?'Fills itself with matching titles of your library.':'',empty:first.rule?'No title of your library matches yet.':'No titles in this collection. Add some from the menu of a title.',
     actions(){const more=actionIcon('Collection options','more');more.onclick=()=>menu(more);return [more]}})
 }
 function removeTitles(key){
   const {body}=sheet('Remove titles');
   (function draw(){
     const c=collectionOf(key),rows=smartCollections.titles({items:c.items});
     body.replaceChildren();
     if(c.rule)body.append(text('p','Only titles that you added yourself can be removed. The others follow the rule.','small'));
     if(!rows.length)body.append(text('p','No titles were added by hand.','notice'));
     for(const item of rows){
       const row=text('div','','featureRow'),own=new Set(titleVersions.of(item).map(version=>version.id));
       row.append(text('span',item.title),button('Remove',()=>{saveCollection(collectionOf(key),{items:collectionOf(key).items.filter(id=>!own.has(id))});drawCollection();draw()}));
       body.append(row)
     }
   })()
 }
 function authorButton(book){
   const name=book.authorNames?.[0]||book.author;
   if(!name)return text('span','Unknown author');
   return button(name,()=>author(name,book.lang||book.language,book.kind),'authorLink')
 }
 const authorPages=profileCache(40);
 function authorBooks(name,lang,kind){
   return authorPages([nameKey(name),lang,kind].join('|'),()=>api('/author',{name,kind,...(lang?{lang}:{})}).catch(async error=>{
     if(error.status!==404)throw error;
     const {groups=[]}=await api('/catalog',{q:name,kind});
     return {books:uniqueBooks(groups.flatMap(group=>group.items)).filter(book=>creators(book).includes(nameKey(name)))}
   }))
 }
 async function author(name,lang='',kind='audio'){
   const {dialog,header,body}=sheet(name);dialog.classList.add('authorPage');
   const about=text('div','','authorAbout'),kinds=text('div','','chipRow'),controls=text('div','','authorControls'),order=text('button','','btn sortButton'),
     list=text('div'),owned=text('div'),status=text('div');
   about.hidden=true;kinds.setAttribute('role','group');kinds.setAttribute('aria-label','Format');order.type='button';order.setAttribute('aria-haspopup','menu');
   const follow=button('',async e=>{
     await savedBooks.apply(e.currentTarget,savedBooks.followed(name)?'unfollow':'follow',{author:name});paintFollow()
   });
   function paintFollow(){const on=savedBooks.followed(name);follow.textContent=on?'Following':'Follow';follow.setAttribute('aria-pressed',String(on))}
   paintFollow();header.insertBefore(follow,header.lastChild);
   let books=[],sort='Popular',dates=false,run=0;
   order.onclick=()=>glassMenu.open(order,[{title:'Sort by',items:['Popular','Newest','Series'].map(label=>({label,checked:sort===label,action:()=>{sort=label;draw()}}))},
     {title:'Show',items:[{label:'Release dates',checked:dates,action:()=>{dates=!dates;draw()}}]}],{label:'Sort books'});
   const library=()=>titleVersions.single((window.libraryItems?.()||[]).filter(b=>creators(b).includes(nameKey(name))))
     .sort((a,b)=>a.title.localeCompare(b.title,undefined,{numeric:true}));
   function draw(){
     for(const b of kinds.children)b.setAttribute('aria-pressed',String(b.dataset.kind===kind));
     kinds.querySelector('[aria-pressed=true]')?.scrollIntoView({inline:'center',block:'nearest'});
     order.textContent='Sort: '+sort;
     const mine=library();owned.replaceChildren();
     if(mine.length){
       const rail=text('div','','rail');rail.append(...mine.map(item=>window.libraryCard(item)));
       owned.append(shelfHeading('In your library',()=>showCollection(name+' in your library',library,{local:true}),'h3'),rail)
     }
     const ordered=[...books];
     if(sort==='Newest')ordered.sort((a,b)=>(b.released||'').localeCompare(a.released||'')||(b.votes||0)-(a.votes||0));
     if(sort==='Series')ordered.sort((a,b)=>(a.series||'\uffff').localeCompare(b.series||'\uffff')||
       (a.number??Infinity)-(b.number??Infinity)||(b.votes||0)-(a.votes||0));
     list.replaceChildren();controls.hidden=!ordered.length;
     if(!ordered.length)return;
     const grid=text('div','','grid authorGrid');
     for(const book of ordered){
       const card=tile(book,null,false,true);
       if(dates&&book.released){const badge=text('span',book.released,'releaseBadge');badge.setAttribute('aria-label','Released '+book.released);card.querySelector('.poster')?.append(badge)}
       if(sort==='Series'&&book.series)card.append(text('span',book.series+(book.number!=null?' #'+book.number:''),'small'));
       grid.append(card)
     }
     list.append(grid)
   }
   for(const [key,label] of [['audio','Audiobooks'],['ebook','E-books'],['comic','Comics'],['manga','Manga']]){
     const chip=button(label,()=>{if(kind!==key){kind=key;load()}},'');chip.dataset.kind=key;kinds.append(chip)
   }
   controls.append(shelfHeading('Books by '+name,()=>showCollection(name,books),'h3'),order);
   body.append(about,kinds,owned,controls,status,list);
   async function load(){
     const mine=++run;books=[];draw();skeleton(status,'Loading titles');
     try{
       const found=await authorBooks(name,lang,kind);
       if(!dialog.open||mine!==run)return;
       books=found.books||[];status.replaceChildren();
       if(!books.length)message(status,'No '+searchLabels[kind].toLowerCase()+' found for this author.');
       if(found.about&&about.hidden){
         if(found.about.image){const img=new Image();img.alt='';img.onerror=()=>img.remove();img.src=found.about.image;about.append(img)}
         if(found.about.description)about.append(text('p',found.about.description,'small'));
         about.hidden=!about.children.length
       }
       draw()
     }catch(error){if(dialog.open&&mine===run)emptyState(status,error.message,'Retry',load)}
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
   for(const [action,label] of [['download','Save'],['share','Share'],['copy','Copy']]){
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
   const {dialog,body}=sheet('Year in review'),year=new Date().getFullYear(),months=Array(12).fill(0),authors=new Map(),days=[];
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
   const select=text('select','','btn'),canvas=text('canvas','','reviewCanvas'),status=text('p','','small');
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
   // Story: one card at a time, tap right for the next, left to go back, hold to pause.
   dialog.classList.add('storySheet');
   const bars=text('div','','storyBars'),stage=text('div','','storyStage'),order=[1,2,3,4,5,0];
   let at=0,timer=0,pressed=0;
   for(let i=0;i<order.length;i++)bars.append(text('i'));
   function show(index){
     at=Math.max(0,Math.min(order.length-1,index));select.value=String(order[at]);draw();
     [...bars.children].forEach((bar,i)=>bar.className=i<at?'seen':i===at?'now':'');
     clearTimeout(timer);
     if(at<order.length-1)timer=setTimeout(()=>show(at+1),5000);
     canvas.classList.remove('arrive');void canvas.offsetWidth;canvas.classList.add('arrive')
   }
   stage.onpointerdown=()=>{pressed=Date.now();clearTimeout(timer);bars.classList.add('held')};
   stage.onpointerup=e=>{
     bars.classList.remove('held');
     if(Date.now()-pressed>350)return show(at);
     const box=stage.getBoundingClientRect();show(at+(e.clientX-box.left<box.width/3?-1:1))
   };
   stage.tabIndex=0;stage.onkeydown=e=>{if(e.key==='ArrowRight')show(at+1);else if(e.key==='ArrowLeft')show(at-1)};
   dialog.addEventListener('close',()=>clearTimeout(timer),{once:true});
   stage.append(canvas);body.append(bars,stage,exportButtons(canvas,'AIOBooks '+year+'.png',status),status);show(0)
 }
 return {labels,sheet,editHome,series,next,catalogNext,collectionRow,collectionPicker,authorButton,author,exportButtons,review}
})();
