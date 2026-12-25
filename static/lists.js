'use strict';
/* Versions of a title, automatic collections, and the full list behind every shelf heading. */

// Library items of the same kind, title and author are versions of one work.
const titleVersions=(()=>{
 const key=item=>item.kind+'|'+savedBooks.completionKey(item.title,item.author||'');
 const mark=item=>window.titleProgress?.(item)||{};
 let groups=new Map();
 function index(items){
   groups=new Map();
   for(const item of items){const id=key(item);if(!groups.has(id))groups.set(id,[]);groups.get(id).push(item)}
 }
 const of=item=>groups.get(key(item))||[item];
 // The chosen version, else the one opened last, else the newest.
 function current(item,all=of(item)){
   if(all.length<2)return all[0]||item;
   const chosen=profilePrefs.get('versions',{})?.[key(item)],found=all.find(version=>version.id===chosen);
   return found||[...all].sort((a,b)=>(mark(b).at||0)-(mark(a).at||0)||(b.added||0)-(a.added||0))[0]
 }
 // One item for each work, in the order of the list. Only versions in the list are shown.
 function single(items){
   const works=new Map();
   for(const item of items){const id=key(item);if(!works.has(id))works.set(id,[]);works.get(id).push(item)}
   return [...works.values()].map(versions=>current(versions[0],versions))
 }
 function use(item){profilePrefs.set('versions',{...profilePrefs.get('versions',{}),[key(item)]:item.id})}
 const label=item=>item.version||[...new Set((item.files||[]).map(file=>file.ext?.toUpperCase()).filter(Boolean))].join(', ')||'Unknown format';
 // The rows are shared by the sheet and the details page.
 function draw(root,item,done=()=>{}){
   const active=current(item);
   root.replaceChildren(...of(item).map(version=>{
     const row=text('div','','groupRow versionRow'),pick=text('button','','rowMain'),words=text('span','','rowWords');
     const added=version.added?'Added '+new Date(version.added*1000).toLocaleDateString('en',{dateStyle:'medium'}):'';
     const percent=mark(version).done?Math.round(Math.min(1,mark(version).done)*100)+'% complete':'';
     pick.type='button';pick.setAttribute('aria-pressed',String(version===active));
     words.append(text('strong',label(version)),text('small',[percent,added].filter(Boolean).join(' · ')));
     pick.append(text('span','','rowCheck'),words);
     pick.onclick=()=>{use(version);draw(root,item,done);done()};
     const remove=actionIcon('Delete this version','trash');remove.classList.add('danger');
     remove.onclick=async()=>{
       if(!await window.deleteLibraryItem(version))return;
       if(groups.has(key(item)))draw(root,item,done);
       done()
     };
     row.append(pick,remove);return row
   }))
 }
 function sheet(item){
   const {dialog,body}=libraryFeatures.sheet('Versions');
   const group=text('div','','insetGroup');body.append(text('p',item.title,'small'),group);
   draw(group,item,()=>{if(!groups.has(key(item)))dialog.close()})
 }
 return {index,key,of,current,single,use,label,draw,sheet}
})();

// Rules are evaluated on this device, on the titles of the library.
const smartCollections=(()=>{
 const DAY=86400000;
 // Lower case without accents; everything that is no letter or digit becomes one space.
 const fold=value=>String(value||'').normalize('NFKD').replace(/\p{M}/gu,'').toLowerCase().replace(/[^\p{L}\p{N}]+/gu,' ').trim();
 // Both are folded. A word has to start where a word of the text starts. Up to four characters must
 // also end there (a plural "s" is fine), so that "thor" does not find "Hawthorne".
 const finds=(whole,word)=>!!word&&([...word].length>4?(' '+whole).includes(' '+word):
   [word,word+'s'].some(form=>(' '+whole+' ').includes(' '+form+' ')));
 const status=item=>savedBooks.isFinished(item)?'finished':window.titleProgress?.(item).at?'started':'new';
 function meets({field,value},item){
   const words=String(value??'').split(',').map(fold).filter(Boolean),facets=item.facets||{};
   if(!words.length)return false;
   const has=(...texts)=>texts.flat().some(entry=>{const whole=fold(entry);return words.some(word=>finds(whole,word))});
   const number=parseInt(value,10);
   switch(field){
     case 'text':return has(item.title,facets.series,facets.publisher,facets.genres,item.author);
     case 'title':return has(item.title);
     case 'author':return has(item.author);
     case 'series':return has(facets.series);
     case 'genre':return has(facets.genres);
     case 'publisher':return has(facets.publisher);
     case 'kind':return words.includes(item.kind);
     case 'language':return words.includes(fold(item.language));
     case 'status':return words.includes(status(item));
     case 'addedDays':return number>0&&item.added>0&&item.added*1000>=Date.now()-number*DAY;
     case 'idleDays':return number>0&&status(item)==='started'&&window.titleProgress(item).at<=Date.now()-number*DAY;
     case 'versions':return number>0&&titleVersions.of(item).length>=number;
     default:return false
   }
 }
 function matches(rule,item){
   const conditions=Array.isArray(rule?.conditions)?rule.conditions:[];
   if(!conditions.length)return false;
   return rule.match==='all'?conditions.every(c=>meets(c,item)):conditions.some(c=>meets(c,item))
 }
 const library=()=>window.libraryItems?.()||[];
 function titles(collection){
   const manual=new Set(collection.items||[]);
   return window.groupChapters(titleVersions.single(library().filter(item=>manual.has(item.id)||collection.rule&&matches(collection.rule,item))))
 }
 const icons={
   bolt:'M13 2 4 14h7l-1 8 9-12h-7z',shield:'M12 3 4 6v6c0 5 4 8 8 9 4-1 8-4 8-9V6z',star:'m12 3 2.7 5.8 6.3.8-4.6 4.3 1.2 6.2L12 17l-5.6 3.1 1.2-6.2L3 9.6l6.3-.8z',
   palette:'M12 3a9 9 0 1 0 0 18c2 0 2-1.5 1.4-2.6-.7-1.3.1-2.4 1.6-2.4H18a3 3 0 0 0 3-3c0-5.5-4-10-9-10ZM7.5 11.5h.1M10 7.5h.1M14.5 7.5h.1',
   flame:'M12 3c1 4 6 6 6 11a6 6 0 0 1-12 0c0-2 1-4 2.5-5 .3 2 1.5 2.5 2 2.5C11 9 10 6 12 3Z',moon:'M20 14.5A8.5 8.5 0 0 1 9.5 4 8.5 8.5 0 1 0 20 14.5Z',
   book:'M12 6v15M3 4c4 0 6 0 9 2 3-2 5-2 9-2v14c-4 0-6 0-9 3-3-3-5-3-9-3z',search:'M17 17l4 4M18 10.5a7.5 7.5 0 1 1-15 0 7.5 7.5 0 0 1 15 0Z',
   wand:'M4 20 15 9m2-6v4m-2-2h4m1 6v3m-1.5-1.5h3M9 4v2M8 5h2',planet:'M18 12a6 6 0 1 1-12 0 6 6 0 0 1 12 0ZM6.5 14.5C3 17 2 19 3 20c2 2 8-1 12.5-5.5S22 5 21 4c-1-1-3 0-5.5 2',
   ghost:'M5 21V11a7 7 0 0 1 14 0v10l-3.5-2L12 21l-3.5-2zM9.5 11v1m5-1v1',heart:'M12 20C5 15 3 12 3 8.5A4.5 4.5 0 0 1 12 7a4.5 4.5 0 0 1 9 1.5C21 12 19 15 12 20Z',
   person:'M16 8a4 4 0 1 1-8 0 4 4 0 0 1 8 0ZM4 21c0-4 3-6 8-6s8 2 8 6',sparkles:'M10 4c0 5-2 7-7 7 5 0 7 2 7 7 0-5 2-7 7-7-5 0-7-2-7-7ZM19 15v5m-2.5-2.5h5',
   hourglass:'M6 3h12M6 21h12M7 3c0 5 5 6 5 9s-5 4-5 9m10-18c0 5-5 6-5 9s5 4 5 9',circle:'M20 12a8 8 0 1 1-16 0 8 8 0 0 1 16 0Z',check:'M20 12a8 8 0 1 1-16 0 8 8 0 0 1 16 0ZM8.5 12.5l2.5 2.5 4.5-5.5',
   folder:'M3 6h6l2 2h10v11H3z',sliders:'M4 7h9m4 0h3M4 17h3m4 0h9M15 4.5v5M9 14.5v5'
 };
 const symbol=name=>{const mark=glyph('link');mark.firstChild.setAttribute('d',icons[name]||icons.sparkles);return mark};
 const preset=(name,icon,...conditions)=>({name,icon,rule:{match:'any',conditions:conditions.map(([field,value])=>({field,value}))}});
 const presets=[
   preset('Marvel','bolt',['text','marvel, spider-man, x-men, avengers, iron man, deadpool, wolverine, daredevil, fantastic four, hulk, thor, captain america, venom']),
   preset('DC','shield',['text','dc comics, batman, superman, wonder woman, justice league, joker, harley quinn, nightwing, green lantern, the flash, sandman']),
   preset('Star Wars','star',['text','star wars, darth vader, mandalorian, jedi']),
   preset('Image & indie','palette',['publisher','image comics, dark horse, boom, idw, oni press']),
   preset('Shonen','flame',['genre','shounen, shonen'],['text','naruto, one piece, bleach, dragon ball, jujutsu, my hero academia, boruto, demon slayer, hunter x hunter, black clover']),
   preset('Dark & seinen','moon',['genre','seinen, psychological, horror'],['text','berserk, tokyo ghoul, monster, vagabond, vinland, chainsaw man']),
   preset('Comics & manga','book',['kind','comic,manga']),
   preset('Crime & thriller','search',['genre','thriller, crime, mystery, detective']),
   preset('Fantasy worlds','wand',['genre','fantasy, magic, litrpg']),
   preset('Space & sci-fi','planet',['genre','science fiction, sci-fi, space, dystopia']),
   preset('Horror nights','ghost',['genre','horror, ghost, supernatural']),
   preset('Love stories','heart',['genre','romance, love']),
   preset('True stories','person',['genre','biography, history, memoir, true crime']),
   preset('Fresh in','sparkles',['addedDays','30']),
   preset('Almost forgotten','hourglass',['idleDays','30']),
   preset('Not started','circle',['status','new']),
   preset('Finished','check',['status','finished'])
 ];
 const fields={
   text:['Anything contains','marvel, batman'],title:['Title contains','spider-man'],author:['Author contains','Stephen King'],series:['Series contains','Discworld'],
   genre:['Genre contains','fantasy, magic'],publisher:['Publisher contains','dark horse'],
   kind:['Format is',[['audio','Audiobook'],['ebook','Book'],['comic','Comic'],['manga','Manga'],['comic,manga','Comic or manga']]],
   language:['Language is',Object.entries(languageNames)],status:['Status is',[['new','Not started'],['started','Started'],['finished','Finished']]],
   addedDays:['Added within (days)',30],idleDays:['Not opened for (days)',30],versions:['Versions, at least',2]
 };
 const button=(label,action,cls='btn')=>Object.assign(text('button',label,cls),{type:'button',onclick:action});

 // Up to four covers side by side, as on the collection cards.
 function mosaic(items){
   const art=text('span','','mosaic');art.setAttribute('aria-hidden','true');
   for(const item of items.slice(0,4))art.append(window.libraryArt(item));
   art.dataset.count=Math.min(4,items.length);return art
 }
 function card(collection,open){
   const items=titles(collection),el=button('',open,'collectionCard'),art=mosaic(items);
   if(!items.length)art.append(symbol(collection.rule?collection.icon:'folder'));
   const name=text('span','','collectionName');name.append(text('strong',collection.name));
   if(collection.rule){const spark=symbol('sparkles');spark.classList.add('spark');name.append(spark)}
   el.append(art,name,text('small',quantity(items.length,'title')+(collection.rule?' · Automatic':'')));
   return el
 }

 // The editor of a rule; `save` gets the finished value.
 function editRule(title,start,save){
   const {dialog,body}=libraryFeatures.sheet(title);
   const state={match:start.rule?.match==='all'?'all':'any',conditions:(start.rule?.conditions||[]).map(c=>({...c}))};
   if(!state.conditions.length)state.conditions.push({field:'text',value:''});
   const name=text('input'),rows=text('div','','insetGroup'),preview=text('div','','rulePreview'),match=text('div','','segments ruleMatch');
   name.value=start.name||'';name.placeholder='Name';name.maxLength=80;name.setAttribute('aria-label','Collection name');
   const valid=()=>state.conditions.filter(c=>String(c.value??'').trim());
   const done=button('Save',()=>{
     if(!name.value.trim()){name.focus();return}
     try{save({name:name.value.trim(),rule:{...start.rule,match:state.match,conditions:valid()}});dialog.close()}catch(error){notify(error.message)}
   },'btn primary wide');
   const names=text('div','','insetGroup'),nameRow=text('div','','groupRow');nameRow.append(name);names.append(nameRow);
   function show(){
     const found=valid().length?titleVersions.single(library().filter(item=>matches({match:state.match,conditions:valid()},item))):[];
     preview.replaceChildren(text('p',valid().length?quantity(found.length,'matching title'):'Add a condition to see matching titles.','groupTitle'));
     const rail=text('div','','previewRail');for(const item of found.slice(0,12))rail.append(window.libraryArt(item));
     if(found.length)preview.append(rail);
     done.disabled=!valid().length
   }
   function draw(){
     match.replaceChildren(...[['any','Match any'],['all','Match all']].map(([key,label])=>{
       const b=button(label,()=>{state.match=key;draw()},'');b.setAttribute('aria-pressed',String(state.match===key));return b
     }));
     rows.replaceChildren(...state.conditions.map((condition,index)=>{
       const row=text('div','','groupRow ruleRow'),field=text('select'),known=fields[condition.field],kind=known?.[1];
       field.setAttribute('aria-label','Condition');
       for(const [key,[label]] of Object.entries(fields))field.add(new Option(label,key));
       if(!known)field.add(new Option(condition.field,condition.field));
       field.value=condition.field;
       field.onchange=()=>{const next=fields[field.value]?.[1];condition.field=field.value;condition.value=Array.isArray(next)?next[0][0]:typeof next==='number'?String(next):'';draw()};
       let value;
       if(Array.isArray(kind)){
         value=text('select');for(const [key,label] of kind)value.add(new Option(label,key));
         if(!kind.some(([key])=>key===condition.value))value.add(new Option(condition.value,condition.value));
         value.value=condition.value;value.onchange=()=>{condition.value=value.value;show()}
       }else{
         value=text('input');value.type=typeof kind==='number'?'number':'text';value.min=1;value.value=condition.value??'';
         value.placeholder=typeof kind==='string'?kind:'';value.oninput=()=>{condition.value=value.value;show()}
       }
       value.setAttribute('aria-label','Value');value.classList.add('ruleValue');
       const remove=actionIcon('Remove condition','minus');remove.disabled=state.conditions.length<2;
       remove.onclick=()=>{state.conditions.splice(index,1);draw()};
       row.append(remove,field,value);return row
     }),button('Add condition',()=>{state.conditions.push({field:'genre',value:''});draw()},'groupRow groupAction'));
     show()
   }
   body.append(names,match,rows,text('p','Separate several words with commas.','groupNote'),preview,done);draw()
 }
 function create(value){
   const id=crypto.randomUUID?.()||Array.from(crypto.getRandomValues(new Uint8Array(16)),b=>b.toString(16).padStart(2,'0')).join('');
   profilePrefs.set('collection.'+id,{items:[],created:Date.now(),...value})
 }
 function chooser(){
   const {dialog,body}=libraryFeatures.sheet('New collection');
   const plain=text('form','','insetGroup'),row=text('div','','groupRow'),field=text('input');
   field.placeholder='Name';field.maxLength=80;field.required=true;field.setAttribute('aria-label','Collection name');
   row.append(field,text('button','Create','btn primary'));plain.append(row);
   plain.onsubmit=e=>{e.preventDefault();if(field.value.trim()){create({name:field.value.trim()});dialog.close()}};
   const custom=button('',()=>{dialog.close();editRule('Custom rule',{},value=>create({...value,icon:'sliders'}))},'insetGroup customRule');
   const words=text('span','','rowWords');words.append(text('strong','Custom rule'),text('small','Combine title, author, genre, status and more'));
   const tile=text('span','','iconTile');tile.append(symbol('sliders'));custom.append(tile,words,glyph('right'));
   const grid=text('div','','presetGrid'),taken=new Set(profilePrefs.collections().filter(c=>c.rule).map(c=>c.name));
   // Ready-made ones that would find something come first.
   const ready=presets.map(entry=>[entry,titles(entry).length]).sort((a,b)=>(b[1]>0)-(a[1]>0));
   for(const [entry,count] of ready){
     const choice=button('',()=>{create({name:entry.name,icon:entry.icon,rule:JSON.parse(JSON.stringify(entry.rule))});dialog.close()},'presetCard'),tile=text('span','','iconTile');
     tile.append(symbol(entry.icon));choice.append(tile,text('strong',entry.name),text('small',taken.has(entry.name)?'Added':quantity(count,'title')));
     choice.disabled=taken.has(entry.name);grid.append(choice)
   }
   body.append(text('h3','Empty collection','groupTitle'),plain,text('h3','Automatic collections','groupTitle'),
     text('p','They fill themselves with matching titles of your library.','groupNote'),grid,text('h3','Your own rule','groupTitle'),custom)
 }
 return {matches,titles,status,card,chooser,editRule,create}
})();

// The page behind a shelf heading: a cover grid with search, format chips and a sort menu.
let collectionPage=null;
const listSorts={default:'Default',title:'Title',author:'Author',newest:'Newest',progress:'Progress'};
const listStatus={'':'All titles',new:'Not started',started:'Started',finished:'Finished'};
function listRows(){
 const {items,local,sort,status}=collectionPage,term=$('within').value.trim().toLocaleLowerCase();
 const all=typeof items==='function'?items():items;
 let rows=all.filter(b=>[b.title,b.author,...(b.aliases||[])].join(' ').toLocaleLowerCase().includes(term));
 if(local&&status)rows=rows.filter(b=>smartCollections.status(b)===status);
 const title=(a,b)=>a.title.localeCompare(b.title,undefined,{numeric:true});
 const date=b=>local?b.added||0:Number(String(b.released||b.year||0).replace(/\D/g,'').padEnd(8,'0').slice(0,8));
 const by={title,author:(a,b)=>(a.author||'\uffff').localeCompare(b.author||'\uffff')||title(a,b),newest:(a,b)=>date(b)-date(a),
   progress:(a,b)=>(window.titleProgress(b).done||0)-(window.titleProgress(a).done||0)}[sort];
 if(by)rows=[...rows].sort(by);
 return {all,rows}
}
function drawCollection(){
 if(!collectionPage)return;
 const page=collectionPage,{all,rows:found}=listRows(),grid=$('allGrid');
 const present=Object.keys(searchLabels).filter(kind=>kind&&all.some(b=>b.kind===kind));
 if(!present.includes(page.kind))page.kind='';
 const rows=page.kind?found.filter(b=>b.kind===page.kind):found;
 $('listKinds').hidden=present.length<2;
 $('listKinds').replaceChildren(...['',...present].map(kind=>{
   const chip=text('button',searchLabels[kind]);chip.type='button';chip.setAttribute('aria-pressed',String(page.kind===kind));
   chip.onclick=()=>{page.kind=kind;drawCollection()};return chip
 }));
 $('totalBooks').textContent=quantity(rows.length,'title')+(page.local&&page.status?' · '+listStatus[page.status]:'');
 $('sortBooks').classList.toggle('active',!!page.status||page.sort!=='default');
 $('collectionActions').replaceChildren(...(page.actions?.()||[]));
 grid.querySelectorAll('.tile').forEach(t=>{ratingObserver.unobserve(t);coverObserver.unobserve(t.querySelector('.poster'))});
 grid.replaceChildren();
 const state=activePrompt?.state;
 $('pickInfo').textContent=state?(state.error||(!state.ready?'Loading recommendations …':'One pick per question. Tap your pick again to remove it. Only totals are shared.')):page.note||'';
 $('pickInfo').hidden=!$('pickInfo').textContent;
 if(!rows.length)message(grid,all.length?'No matching titles.':page.empty||'No titles yet.');
 const ranks=page.ranked?new Map(all.map((b,i)=>[b,i+1])):null;
 for(const b of rows)grid.append(page.local?window.libraryCard(b):activePrompt?pickCell(b,activePrompt):tile(b,ranks?.get(b)||null,false,true))
}
function showCollection(title,items,{prompt=null,...options}={}){
 activePrompt=prompt;
 collectionPage={items,kind:'',sort:'default',status:'',ranked:title.startsWith('Top 10'),...options};
 $('collectionTitle').textContent=title;$('within').value='';
 const page=$('collection');
 // A page opened from another sheet belongs on top of it.
 if(page.open)page.close();
 drawCollection();page.showModal();page.scrollTop=0
}
$('within').oninput=()=>{drawCollection();$('collection').scrollTop=0};
$('sortBooks').onclick=()=>{
 const page=collectionPage,choice=(key,labels)=>Object.entries(labels).filter(([id])=>id!=='progress'||page.local)
   .map(([id,label])=>({label,checked:page[key]===id,action:()=>{page[key]=id;drawCollection();$('collection').scrollTop=0}}));
 glassMenu.open($('sortBooks'),[{title:'Sort by',items:choice('sort',listSorts)},page.local&&{title:'Show',items:choice('status',listStatus)}],{label:'Sort and filter'})
};
$('collection').addEventListener('close',()=>{
 if($('collection').open)return;
 $('allGrid').querySelectorAll('.tile').forEach(t=>{ratingObserver.unobserve(t);coverObserver.unobserve(t.querySelector('.poster'))});
 $('allGrid').replaceChildren();collectionPage=activePrompt=null
});
for(const name of ['libraryChanged','savedBooksChanged'])document.addEventListener(name,()=>{if(typeof collectionPage?.items==='function')drawCollection()});

// A shelf heading that opens the whole list.
function shelfHeading(title,open,level='h2'){
 const heading=text(level,'','shelfTitle'),button=text('button',title);
 button.type='button';button.append(glyph('right'));button.setAttribute('aria-label',title+', show all');button.onclick=open;
 heading.append(button);return heading
}

// Phones: the fade below the floating buttons only shows once something scrolls under them.
addEventListener('scroll',()=>document.documentElement.classList.toggle('scrolled',scrollY>12),{passive:true});
