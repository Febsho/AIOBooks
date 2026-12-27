/* Search: your own titles first, a clear best hit, sorting, and speaking instead of typing. */
(()=>{
const by=id=>document.getElementById(id);
const SORTS=[['','Best match'],['new','Newest'],['old','Oldest'],['rating','Best rated'],['title','Title A–Z']];
let order='';

window.sortResults=items=>{
 if(!order)return items;
 const year=b=>+b.year||0,score=b=>(b.rating?.average||0)*Math.log10((b.rating?.count||0)+1);
 return [...items].sort({new:(a,b)=>year(b)-year(a),old:(a,b)=>(year(a)||1e9)-(year(b)||1e9),
   rating:(a,b)=>score(b)-score(a),title:(a,b)=>a.title.localeCompare(b.title)}[order])
};

// What is already on the server answers at once, before any catalog does.
window.librarySection=(query,category)=>{
 const words=normalized(query).split(' ').filter(Boolean);
 if(!words.length)return null;
 const found=(window.libraryItems?.()||[]).filter(item=>{
   if(category&&item.kind!==category)return false;
   const hay=normalized(item.title+' '+item.author);
   return words.every(word=>hay.includes(word))
 }).slice(0,12);
 if(!found.length)return null;
 const section=text('section','','shelf'),head=text('div','','shelfhead'),rail=text('div','','rail');
 head.append(text('h2','In your library'));
 for(const item of found){
   const card=text('button','','tile '+item.kind),cover=text('div','','poster');card.type='button';
   const art=window.coverArt?.(item);if(art)cover.append(art);
   card.append(cover,text('strong',item.title),text('span',item.author||'Unknown','small'));
   card.onclick=()=>window.continueItem?.(item,cover);rail.append(card)
 }
 section.append(head,rail);return section
};

// The closest title across all formats, large enough to act on straight away.
window.topResult=(query,state)=>{
 const wanted=normalized(query);
 let best=null,score=0;
 for(const kind of searchKinds)(state[kind]?.items||[]).filter(searchLanguageMatch).slice(0,5).forEach((book,index)=>{
   const title=normalized(book.title),author=normalized(book.author||'');
   const value=(title===wanted?100:title.startsWith(wanted)?60:title.includes(wanted)?40:author.includes(wanted)?30:0)
     +Math.log10((book.rating?.count||0)+1)*4-index*3;
   if(value>score){best=book;score=value}
 });
 if(!best||score<30)return null;
 const card=text('article','','topResult'),art=text('div','','poster '+best.kind),copy=text('div','','topCopy');
 displayCover(art,best,best.cover,true);
 const actions=text('div','','actions'),open=text('button','Details','btn primary');open.type='button';
 open.onclick=()=>openDetail(best,art.getBoundingClientRect(),art);actions.append(open);
 if(savedBooks.available)actions.append(savedBooks.bookmark(best));
 const about=text('p',best.description||'','topText');
 copy.append(text('span','Top result · '+singular[best.kind],'eyebrow'),text('h2',savedBooks.short(best)),
   text('p',[best.author,best.year].filter(Boolean).join(' · '),'muted'),about,actions);
 card.append(art,copy);
 card.onclick=event=>{if(!event.target.closest('button'))open.click()};
 if(!best.description)prepareDetail(best).then(full=>{about.textContent=full.description||''}).catch(()=>{});
 return card
};

const filters=document.querySelector('#searchDialog .searchFilters');
const sort=text('select','','valuePicker searchSort');sort.setAttribute('aria-label','Sort results');
for(const [value,label] of SORTS)sort.add(new Option(label,value));
sort.onchange=()=>{order=sort.value;renderSearch()};
filters?.append(sort);

const Recognition=window.SpeechRecognition||window.webkitSpeechRecognition;
if(Recognition){
 const mic=text('button','','micButton');mic.type='button';mic.setAttribute('aria-label','Search by voice');
 mic.innerHTML='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3a3 3 0 0 1 3 3v5a3 3 0 0 1-6 0V6a3 3 0 0 1 3-3ZM6 11a6 6 0 0 0 12 0M12 17v4"/></svg>';
 let listening=null;
 mic.onclick=()=>{
   if(listening){listening.stop();return}
   const heard=listening=new Recognition();
   heard.lang=by('searchLang').value||navigator.language;heard.interimResults=true;
   heard.onresult=event=>{
     by('query').value=[...event.results].map(r=>r[0].transcript).join('').replace(/\.$/,'');
     if(event.results[event.results.length-1].isFinal)runCatalogSearch(true)
   };
   heard.onend=heard.onerror=()=>{listening=null;mic.classList.remove('listening')};
   mic.classList.add('listening');heard.start()
 };
 by('searchForm').append(mic)
}

// "/" or Ctrl/⌘ K jumps to the search from anywhere.
document.addEventListener('keydown',event=>{
 const typing=event.target.closest?.('input,textarea,select,[contenteditable]');
 const slash=event.key==='/'&&!typing,command=event.key.toLowerCase()==='k'&&(event.metaKey||event.ctrlKey);
 if(!slash&&!command||document.querySelector('dialog[open]')||!by('overlay').classList.contains('hidden'))return;
 event.preventDefault();
 document.querySelector('#sections [data-view="Search"]').click();
 by('query').focus();by('query').select()
})
})();
