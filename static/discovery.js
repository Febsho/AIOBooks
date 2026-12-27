/* Discovery the way a streaming service lays it out: a mix for you, your own rows on top,
   big Top 10 numbers and a preview card under the mouse. */
(()=>{
const kinds=['audio','ebook','comic','manga'];
const plural={audio:'audiobooks',ebook:'books',comic:'comics',manga:'manga'};
const playWord=book=>book.kind==='audio'?'Play':'Read';

// What is under way, as covers with a progress bar that resume where they stopped.
function continueRow(category){
 const items=(window.continueItems?.()||[]).filter(i=>!category||i.kind===category).slice(0,20);
 if(!items.length)return null;
 const section=text('section','','shelf continueRow'),head=text('div','','shelfhead'),rail=text('div','','rail');
 head.append(text('h2','Continue'),arrows(rail,'Continue'));
 for(const item of items){
   const mark=window.titleProgress?.(item)||{},pct=Math.round(Math.min(1,mark.done||0)*100);
   const card=text('button','','tile continueTile '+item.kind),cover=text('div','','poster'),bar=text('span','','progressBar');
   card.type='button';
   const art=window.coverArt?.(item);if(art)cover.append(art);
   const play=text('span','','playBadge');play.append(glyph('play'));
   bar.style.setProperty('--done',pct+'%');cover.append(play,bar);
   card.append(cover,text('strong',item.title),text('span',pct+'% · '+(item.author||''),'small'));
   card.setAttribute('aria-label','Continue '+item.title+', '+pct+' percent');
   card.onclick=()=>window.continueItem?.(item,cover);
   rail.append(card)
 }
 section.append(head,rail);return section
}

function arrows(rail,title){
 const box=text('div','','arrows');
 for(const [label,dir,word] of [['‹',-1,'Previous '],['›',1,'Next ']]){
   const button=text('button',label,'btn');button.type='button';button.setAttribute('aria-label',word+title);
   button.onclick=()=>rail.scrollBy({left:dir*rail.clientWidth*.8,behavior:motionOK()?'smooth':'auto'});box.append(button)
 }
 new ResizeObserver(()=>box.hidden=rail.scrollWidth<=rail.clientWidth+2).observe(rail);
 return box
}

function topTen(title,items){
 const section=shelf({title,items:items.slice(0,10)},1);
 section.classList.add('top10');
 [...section.querySelectorAll('.rail .tile')].forEach((tile,i)=>{
   if(!tile.querySelector('.rank'))tile.querySelector('.poster')?.append(text('span',String(i+1),'rank'))
 });
 return section
}

// The rows that belong to the reader come first, then the charts.
function own(category){
 const wishlist=text('div','','ownWishlist');savedBooks.wishlist(wishlist);
 return [continueRow(category),wishlist.firstChild].filter(Boolean)
}

function arrange(category,groups,shelves,extras){
 const chart=shelves.find((node,i)=>groups[i].title.startsWith('Top 10'));
 let ten=null;
 if(chart)chart.classList.add('top10');
 else{
   const items=popular(groups);
   if(items.length>=10)ten=topTen('Top 10 '+plural[category]+' today',items)
 }
 const first=[...(chart?[chart]:[]),...shelves.filter(node=>node!==chart)];
 return [...own(category),...(ten?[ten]:[]),...first.slice(0,4),extras,...first.slice(4)]
}

// Everything in one place: a few rows of each format.
async function forYou(isCurrent,hero,box){
 const results=await Promise.allSettled(kinds.map(k=>cachedShelves(k)));
 if(!isCurrent())return false;
 const catalogs=results.map((r,i)=>r.status==='fulfilled'?{kind:kinds[i],
   groups:r.value.groups.map(g=>({...g,items:g.items.filter(savedBooks.visible)})).filter(g=>g.items.length)}:null)
   .filter(c=>c&&c.groups.length);
 if(!catalogs.length){
   const failed=results.find(r=>r.status==='rejected');
   throw Error(failed?failed.reason.message:'No catalog titles match these filters.')
 }
 const mixed=[];
 for(let i=0;i<3;i++)for(const c of catalogs){const book=popular(c.groups)[i];if(book)mixed.push(book)}
 const nodes=own('');
 nodes.push(topTen('Top 10 today',uniqueBooks(mixed)));
 const personal=catalogs.flatMap(c=>c.groups.filter(g=>g.title.startsWith('Because you')));
 for(const g of personal.slice(0,3))nodes.push(shelf(g,1));
 for(const c of catalogs)nodes.push(shelf({title:'Popular '+plural[c.kind],items:popular(c.groups)},1));
 const themed=catalogs.map(c=>c.groups.filter(g=>!g.title.startsWith('Because you')&&g.items!==popular(c.groups)));
 for(let i=1;i<5;i++)for(const list of themed)if(list[i])nodes.push(shelf(list[i],1));
 hero.append(spotlight([{title:'Popular',items:uniqueBooks(mixed)}],uniqueBooks(mixed)));
 box.replaceChildren(...nodes);
 window.spawn?.(box.children);
 return uniqueBooks(catalogs.flatMap(c=>c.groups.flatMap(g=>g.items)))
}

// The card that grows out of a cover while the mouse rests on it.
let card=null,openTimer=0,closeTimer=0,anchor=null;
const pointer=matchMedia('(hover:hover) and (pointer:fine)');
function close(){
 clearTimeout(openTimer);clearTimeout(closeTimer);
 card?.remove();card=anchor=null
}
function open(tile){
 const book=tile.book;
 if(!book||!tile.isConnected||document.querySelector('dialog[open]'))return;
 close();anchor=tile;
 const rect=(tile.querySelector('.poster')||tile).getBoundingClientRect();
 card=text('div','','previewCard');card.setAttribute('role','group');card.setAttribute('aria-label',book.title);
 const art=text('div','','poster '+book.kind);displayCover(art,book,book.cover,true);
 const summary=text('p',book.description||'','previewText'),actions=text('div','','previewActions');
 const play=text('button',playWord(book),'btn primary'),info=text('button','Details','btn');
 play.type=info.type='button';
 play.prepend(glyph(book.kind==='audio'?'play':'book'));
 info.onclick=()=>{const from=art.getBoundingClientRect();close();openDetail(book,from)};
 play.onclick=async()=>{
   const from=art.getBoundingClientRect();close();
   const owned=window.libraryMatch?.(book);
   if(owned){window.playLibraryItem(owned,tile);return}
   await openDetail(book,from);
   if(window.prefs?.autoPickSource&&book.kind!=='manga')$('detailBody').querySelector('.playNow')?.click();
   else{placeSources(true);scrollToSources()}
 };
 actions.append(play,info);
 if(savedBooks.available)actions.append(savedBooks.bookmark(book));
 const meta=[book.author,book.year,book.rating?.average?'★ '+book.rating.average.toFixed(1):''].filter(Boolean).join(' · ');
 card.append(art,text('strong',savedBooks.short(book)),text('span',meta,'small'),actions,summary);
 card.onpointerenter=()=>clearTimeout(closeTimer);
 card.onpointerleave=leave;
 card.onclick=e=>{if(!e.target.closest('button'))info.onclick()};
 document.body.append(card);
 const width=card.offsetWidth,height=card.offsetHeight;
 card.style.left=Math.min(innerWidth-width-12,Math.max(12,rect.left+rect.width/2-width/2))+'px';
 card.style.top=Math.min(innerHeight-height-12,Math.max(12,rect.top+rect.height/2-height/2))+'px';
 card.classList.add('open');
 const shown=card;
 prepareDetail(book).then(full=>{
   if(card===shown&&full.description){summary.textContent=full.description}
 }).catch(()=>{})
}
function leave(){
 clearTimeout(openTimer);clearTimeout(closeTimer);
 closeTimer=setTimeout(close,160)
}
document.addEventListener('pointerover',event=>{
 if(!pointer.matches||event.pointerType==='touch')return;
 const tile=event.target.closest?.('#discovery .tile:not(.continueTile)');
 if(!tile?.book||tile===anchor){if(tile&&tile===anchor)clearTimeout(closeTimer);return}
 clearTimeout(openTimer);openTimer=setTimeout(()=>open(tile),550);
 tile.addEventListener('pointerleave',leave,{once:true})
});
document.addEventListener('pointerdown',e=>{if(!card||!card.contains(e.target))close()},true);
addEventListener('scroll',close,{passive:true,capture:true});
addEventListener('mediaLogout',close);
document.addEventListener('keydown',e=>{if(e.key==='Escape')close()});

window.netflix={arrange,forYou,continueRow,close}
})();
