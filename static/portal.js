// The start page: sign in, connect, choose filters and metadata, hand out the sign-in details of each profile.
// Server strings only ever reach the page as text.
(()=>{
// Home screen apps installed before this page existed still start at "/" (iOS never rereads the manifest).
// The web app links here with a referrer, a launch has none.
if((navigator.standalone||matchMedia('(display-mode: standalone)').matches)&&!location.hash&&!document.referrer)return location.replace('/app');
const $=id=>document.getElementById(id);
function el(tag,props,...children){
 const node=document.createElement(tag);
 for(const [key,value] of Object.entries(props||{})){
  if(value==null)continue;
  if(key==='class')node.className=value;else if(key==='text')node.textContent=value;
  else if(key in node&&key!=='list')node[key]=value;else node.setAttribute(key,value)
 }
 node.append(...children.flat().filter(x=>x!=null&&x!==false&&x!==''));
 return node
}
function icon(path){
 const svg=document.createElementNS('http://www.w3.org/2000/svg','svg'),p=document.createElementNS('http://www.w3.org/2000/svg','path');
 svg.setAttribute('viewBox','0 0 24 24');svg.setAttribute('aria-hidden','true');p.setAttribute('d',path);svg.append(p);return svg
}
const btn=(label,onclick,kind='')=>el('button',{type:'button',class:'btn '+kind,text:label,onclick});
const input=(label,props={},wrap={})=>{const field=el('input',{autocomplete:'off',autocapitalize:'off',spellcheck:false,...props});return {field,row:el('label',wrap,label,field)}};
const choice=(label,options,value,wrap={})=>{
 const field=el('select',{},options.map(([v,text])=>el('option',{value:v,text})));
 if(value!=null)for(const option of field.options)option.defaultSelected=option.value===String(value);
 return {field,row:el('label',wrap,label,field)}
};
const say=(node,text='',kind='')=>{node.textContent=text;node.className='msg '+kind};
const message=()=>el('p',{class:'msg',role:'status'});
const tips=(title,items,ordered)=>el('details',{class:'tips'},el('summary',{text:title}),el(ordered?'ol':'ul',{},items.map(x=>el('li',{},...[x].flat()))));
const code=text=>el('code',{text}),strong=text=>el('strong',{text});
const link=(href,text)=>el('a',{href,text,target:'_blank',rel:'noopener'});
const count=(n,word)=>n+' '+word+(n===1?'':'s');
const stored=(key,fallback)=>{try{return JSON.parse(localStorage.getItem(key))??fallback}catch{return fallback}};
const keep=(key,value)=>{try{localStorage.setItem(key,typeof value==='string'?value:JSON.stringify(value))}catch{}};

// Reading gets a short wait, anything that tests a connection a long one.
const SHORT=20000,LONG=120000;
async function api(path,data={},{timeout=LONG}={}){
 let response,body={};
 try{
  response=await fetch(path,{method:'POST',credentials:'same-origin',headers:{'Content-Type':'application/json'},body:JSON.stringify(data),signal:AbortSignal.timeout(timeout)});
  try{body=await response.json()}catch(error){if(error.name==='TimeoutError')throw error;if(response.ok)throw Object.assign(new Error('The server sent an unreadable answer.'),{status:response.status})}
 }catch(error){
  if(error.status!=null)throw error;
  throw Object.assign(new Error(error.name==='TimeoutError'?'The server did not answer in time.':'The server cannot be reached.'),{status:0})
 }
 if(!response.ok){
  const error=Object.assign(new Error(body.error||body.description||'Request failed (HTTP '+response.status+').'),{status:response.status,setup:body.setup});
  // A session that ended while the page was open.
  if(response.status===401&&me&&!/^\/(Users|login)/.test(path))showWelcome(!!body.setup,'Your session ended. Sign in again.');
  throw error
 }
 return body
}
// Runs one action of a button or form and reports into `note`.
async function run(control,note,pending,work){
 const buttons=control?.tagName==='FORM'?[...control.querySelectorAll('button')]:control?[control]:[];
 buttons.forEach(b=>b.disabled=true);
 if(note)say(note,pending);
 try{return await work()}
 catch(error){if(note&&note.isConnected)say(note,error.message,'bad');else alert(error.message)}
 finally{buttons.forEach(b=>b.disabled=false)}
}

function ask(title,text,yes){
 const box=$('confirmBox');
 $('confirmTitle').textContent=title;$('confirmText').textContent=text;$('confirmYes').textContent=yes;
 box.returnValue='';box.showModal();
 return new Promise(done=>box.addEventListener('close',()=>done(box.returnValue==='yes'),{once:true}))
}

// ---- Building blocks ----
// A settings card: title and description above a bordered panel.
function card(title,text,...children){
 const panel=el('div',{class:'panel'},...children);
 const box=el('section',{class:'card'},title||text?el('div',{class:'cardHead'},el('div',{},title?el('h2',{text:title}):null,text?el('p',{text}):null)):null,panel);
 box.panel=panel;return box
}
const skeleton=(lines=3)=>el('div',{class:'skeleton',role:'status','aria-label':'Loading'},Array.from({length:lines},()=>el('i')));
const problem=(error,retry)=>el('div',{class:'problem',role:'alert'},el('p',{text:error.message}),btn('Retry',retry,'tiny'));
// One request that several panels show. Each panel waits, fails and retries without blocking the page.
function resource(fetcher){
 const views=new Set();let state={},turn=0;
 const paint=view=>{
  if(state.error)view.node.replaceChildren(problem(state.error,()=>self.reload()));
  else if('data' in state)view.render(state.data,view.node);
  else view.node.replaceChildren(skeleton(view.lines))
 };
 const self={
  get data(){return state.data},
  show(node,render,lines){const view={node,render,lines};views.add(view);paint(view);if(!turn)self.reload();return self},
  async reload(){
   const mine=++turn;
   if(state.error){state={};views.forEach(paint)}
   try{const data=await fetcher();if(mine!==turn||!me)return;state={data}}
   catch(error){if(mine!==turn||!me)return;state={error}}
   views.forEach(paint)
  }
 };
 return self
}
function pageHead(name){
 const page=PAGES[name];
 return el('header',{class:'pageHead'},el('span',{class:'tile','aria-hidden':'true'},icon(page.icon)),
  el('div',{},el('h1',{text:page.title||page.label}),el('p',{text:page.about})))
}
function pager(name){
 const list=visiblePages(),i=list.indexOf(name),back=list[i-1],next=list[i+1];
 return el('nav',{class:'next','aria-label':'Previous and next page'},
  back?el('a',{class:'btn',href:'#'+back,text:'← '+PAGES[back].label}):el('span'),
  next?el('a',{class:'btn primary',href:'#'+next,text:PAGES[next].label+' →'}):null)
}
// A row: label and hint on the left, the control on the right.
let uid=0;
function row(label,hint,control,{stack=false}={}){
 const id='f'+(++uid),native=control.matches('input,select,textarea')?control:control.querySelector('input:not([type=checkbox]),select');
 const name=el(native&&!stack?'label':'div',{class:'rowName',text:label,id:id+'l'});
 if(native&&!stack){native.id=id;name.htmlFor=id}
 else if(!control.matches('input,select,button'))Object.entries({role:'group','aria-labelledby':id+'l'}).forEach(([k,v])=>control.setAttribute(k,v));
 else control.setAttribute('aria-label',label);
 const words=el('div',{class:'rowWords'},name,hint?el('p',{id:id+'h',text:hint}):null);
 if(hint&&native)native.setAttribute('aria-describedby',id+'h');
 return el('div',{class:'row'+(stack?' stacked':'')},words,el('div',{class:'rowControl'},control))
}
function toggle(checked,change,label){
 return el('input',{type:'checkbox',role:'switch',class:'toggle',checked,onchange:e=>change(e.target.checked),'aria-label':label})
}
function select(options,value,change){
 const field=el('select',{},options.map(([,text],i)=>el('option',{value:i,text})));
 field.selectedIndex=options.findIndex(([v])=>v===value);
 field.onchange=()=>change(options[field.value][0]);
 return field
}
// Values in priority order; what is left unticked is not used.
function orderList(options,chosen,change){
 const list=el('ul',{class:'order'}),labels=new Map(options);
 let current=chosen.filter(v=>labels.has(v));
 function draw(focus){
  const rest=options.map(o=>o[0]).filter(v=>!current.includes(v));
  const set=(next,focus)=>{current=next;draw(focus);change([...next])};
  list.replaceChildren(...[...current,...rest].map(value=>{
   const i=current.indexOf(value),on=i>=0,label=labels.get(value);
   const box=el('input',{type:'checkbox',checked:on,onchange:()=>set(on?current.filter(v=>v!==value):[...current,value],[value,'box'])});
   const move=by=>{const next=[...current];[next[i],next[i+by]]=[next[i+by],next[i]];set(next,[value,by<0?'up':'down'])};
   const arrow=(dir,by)=>el('button',{type:'button',class:'iconBtn small',disabled:!on||i+by<0||i+by>=current.length,'aria-label':'Move '+label+' '+dir,title:'Move '+dir,onclick:()=>move(by)},icon(by<0?'M12 19V5m-6 6 6-6 6 6':'M12 5v14m-6-6 6 6 6-6'));
   const up=arrow('up',-1),down=arrow('down',1);
   const item=el('li',{class:on?'':'off'},el('span',{class:'rank','aria-hidden':'true',text:on?i+1:''}),el('label',{},box,el('span',{text:label})),up,down);
   if(focus?.[0]===value)queueMicrotask(()=>{const target={box,up,down}[focus[1]];(target.disabled?(focus[1]==='up'?down:up):target).focus()});
   return item
  }))
 }
 draw();return list
}
function tagList(chosen,change,label){
 let current=[...chosen];
 const chips=el('div',{class:'tagChips'}),field=el('input',{type:'text',maxLength:60,autocomplete:'off',spellcheck:false,placeholder:'Type and press Enter','aria-label':'Add to '+label});
 const set=next=>{current=next;draw();change([...next])};
 const add=()=>{
  const words=field.value.split(',').map(x=>x.trim().slice(0,60)).filter(Boolean);field.value='';
  const next=[...current];
  for(const word of words)if(next.length<30&&!next.some(x=>x.toLowerCase()===word.toLowerCase()))next.push(word);
  if(next.length!==current.length)set(next)
 };
 field.onkeydown=e=>{if(e.key==='Enter'||e.key===','){e.preventDefault();add()}};
 field.onblur=add;
 function draw(){
  chips.replaceChildren(...current.map(word=>el('span',{class:'tagChip'},el('span',{text:word}),
   el('button',{type:'button',text:'×','aria-label':'Remove '+word,onclick:()=>{set(current.filter(x=>x!==word));field.focus()}}))));
  chips.hidden=!current.length;field.disabled=current.length>=30
 }
 draw();return el('div',{class:'tags'},chips,field)
}
// Buttons that switch what a part of the page shows.
function tabs(items,current,change,label){
 const box=el('div',{class:'tabs',role:'group','aria-label':label},items.map(([key,name])=>el('button',{type:'button',text:name,'aria-pressed':String(key===current),onclick:e=>{
  for(const b of box.children)b.setAttribute('aria-pressed',String(b===e.currentTarget));change(key)}})));
 return box
}

// ---- Signed out ----
let me=null,mode='login',firstRun=false;
function paintAuth(){
 const title=firstRun?'Create your account':mode==='register'?'Register':'Sign in';
 $('authModes').hidden=firstRun;
 for(const b of $('authModes').children)b.setAttribute('aria-pressed',b.dataset.mode===mode);
 $('authTitle').textContent=title;
 $('authButton').textContent=firstRun?'Create account':title;
 $('codeRow').hidden=!firstRun;$('authCode').required=firstRun;
 $('authPass').autocomplete=firstRun||mode==='register'?'new-password':'current-password';
 $('authPass').minLength=firstRun||mode==='register'?8:0;
 $('authHint').textContent=firstRun?'This server is new. Enter the setup code from the server log (docker compose logs aiobooks) and choose your sign-in. This account becomes the host.':
  mode==='register'?'Choose a username and a password of at least 8 characters. The host reviews your request.':'Sign in to set up your server and your apps.'
}
function showWelcome(setup,note=''){
 me=null;firstRun=setup;if(setup)mode='login';
 for(const dialog of document.querySelectorAll('dialog[open]'))dialog.close();
 forgetDrafts();menu(false);
 $('boot').hidden=true;$('portal').hidden=true;$('welcome').hidden=false;$('view').replaceChildren();
 paintAuth();say($('authMsg'),note)
}
for(const b of $('authModes').children)b.onclick=()=>{mode=b.dataset.mode;$('authPass').value='';say($('authMsg'));paintAuth();$('authName').focus()};
$('authForm').onsubmit=e=>{
 e.preventDefault();
 const username=$('authName').value,password=$('authPass').value;
 run(e.target,$('authMsg'),'Please wait …',async()=>{
  if(!firstRun&&mode==='register'){
   await api('/register',{username,password});
   mode='login';$('authPass').value='';paintAuth();
   return say($('authMsg'),'If your registration can be accepted, the host will review it. Sign in after approval.','good')
  }
  if(firstRun)await api('/setup',{username,password,code:$('authCode').value});
  else await api('/Users/AuthenticateByName?aio=1',{Username:username,Pw:password});
  localStorage.removeItem('aio.pendingSignOut');
  $('authForm').reset();say($('authMsg'));
  if(firstRun)history.replaceState(null,'','#templates');
  await boot()
 })
};
$('passwordCancel').onclick=()=>$('passwordBox').close();
$('signOut').onclick=async()=>{
 try{await api('/logout')}catch(error){if(error.status!==401)return alert(error.message)}
 // The web app must not reopen offline titles of the signed-out profile.
 localStorage.removeItem('aio.offline.active');
 history.replaceState(null,'',location.pathname);
 showWelcome(false,'You are signed out.')
};

async function boot(){
 try{
  if(localStorage.getItem('aio.pendingSignOut')){
   try{await api('/logout')}catch(error){if(error.status!==401)throw error}
   localStorage.removeItem('aio.pendingSignOut')
  }
  const session=await api('/session',{},{timeout:SHORT});
  if(me&&me.profileKey!==session.profileKey)forgetDrafts();
  me=session;
  $('boot').hidden=true;$('welcome').hidden=true;$('portal').hidden=false;
  $('whoName').textContent=session.username;$('whoBadge').textContent=(session.username||'?').slice(0,1);
  $('whoRole').textContent=session.host?'Host':'Profile';
  drawNav();route()
 }catch(error){
  if(error.status===401)return showWelcome(!!error.setup);
  $('portal').hidden=true;$('welcome').hidden=true;$('boot').hidden=false;
  $('boot').replaceChildren(error.message+' ',btn('Try again',()=>boot(),'tiny'))
 }
}


// ---- Frame ----
const PAGES={
 overview:{label:'Overview',group:'Setup',about:'What is set up, and what is still missing.',icon:'m3 10 9-7 9 7v10a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1zM9 21v-7h6v7'},
 templates:{label:'Templates',group:'Setup',about:'Choose a starting point or continue with your current settings.',icon:'M3 4h18v6H3zM3 14h7v6H3zM14 14h7v6h-7z'},
 services:{label:'Services',group:'Setup',about:'Usenet servers, indexers and TorBox.',icon:'M4 4h16v7H4zM4 13h16v7H4zM8 7.5h.01M8 16.5h.01'},
 sources:{label:'Sources',group:'Setup',about:'Where comic and manga chapters come from.',icon:'M12 6v15M3 4c4 0 6 0 9 2 3-2 5-2 9-2v14c-4 0-6 0-9 3-3-3-5-3-9-3z'},
 providers:{label:'Providers',group:'Setup',about:'Choose where each type of title gets its details and covers. Use the arrows to set priority.',icon:'M4 5h16v14H4zM4 10h16M9 10v9'},
 catalogs:{label:'Catalogs',group:'Setup',about:'Create and order your own shelves above the standard Discover rows.',icon:'M3 4h7v7H3zM14 4h7v7h-7zM3 15h7v5H3zM14 15h7v5h-7z'},
 filters:{label:'Filters',group:'Preferences',about:'Which releases are allowed when you search.',icon:'M4 5h16l-6 7v6l-4 2v-8z'},
 sorting:{label:'Sorting',group:'Preferences',about:'Which release comes first, and is picked automatically.',icon:'M7 4v16m0 0-3-3m3 3 3-3M17 20V4m0 0-3 3m3-3 3 3'},
 metadata:{label:'Metadata',group:'Preferences',about:'Languages, covers, descriptions and discovery shelves.',icon:'M3 5h8M7 3v2m2 0c-1 4-3 7-6 8m2-5c1 2 3 4 5 5M12 21l4.5-10L21 21m-7.5-3h6'},
 playback:{label:'Playback & reading',group:'Preferences',about:'How the web app looks, reads and plays.',icon:'M4 14v-2a8 8 0 0 1 16 0v2M4 14h3v6H4zM17 14h3v6h-3z'},
 server:{label:'Server',group:'Server',host:true,about:'Downloader, folders, Audiobookshelf and the streaming engine.',icon:'M12 8.5a3.500 3.500 0 1 0 0 7 3.500 3.500 0 0 0 0-7M12 2v3m0 14v3M2 12h3m14 0h3M4.900 4.900 7 7m10 10 2.100 2.100M19.100 4.900 17 7M7 17l-2.100 2.100'},
 profiles:{label:'Profiles & apps',group:'Finish',about:'Sign-in details for your apps, and your configuration.',icon:'M9 4.500a3.500 3.500 0 1 0 0 7 3.500 3.500 0 0 0 0-7M3 20c0-3.600 2.700-6 6-6s6 2.400 6 6M15.500 4.800a3.500 3.500 0 0 1 0 6.400M17 14.400c2.400.700 4 2.800 4 5.600'},
 review:{label:'Review & launch',group:'Finish',about:'Check your profile before opening your library.',icon:'M5 12l4 4L19 6'}
};
const ALIASES={connections:'services'};
const visiblePages=()=>Object.keys(PAGES).filter(name=>!PAGES[name].host||me?.host);
function currentPage(){
 const hash=location.hash.slice(1),name=ALIASES[hash]||hash;
 return visiblePages().includes(name)?name:'overview'
}
function drawNav(){
 const nav=$('nav'),groups={},query=($('findPage').value||'').trim().toLowerCase();
 for(const name of visiblePages()){
  const page=PAGES[name];
  if(query&&![page.label,page.about,page.group].join(' ').toLowerCase().includes(query))continue;
  (groups[page.group]||=[]).push(el('li',{},el('a',{class:'navItem',href:'#'+name,title:page.label,'aria-current':name===currentPage()?'page':null,onclick:()=>{menu(false);if(query){$('findPage').value='';drawNav()}}},icon(page.icon),el('span',{text:page.label}))))
 }
 if(!Object.keys(groups).length)return nav.replaceChildren(el('p',{class:'small muted',text:'No matching pages'}));
 nav.replaceChildren(...Object.entries(groups).map(([name,items])=>el('div',{class:'navGroup'},el('h2',{text:name}),el('ul',{},items))))
}
$('findPage').oninput=drawNav;
$('findPage').onkeydown=e=>{if(e.key==='Enter')$('nav').querySelector('a')?.click()};
const narrow=matchMedia('(max-width:860px)');
// On narrow screens the sidebar is a drawer.
function menu(open){
 open=open&&narrow.matches;
 $('portal').classList.toggle('menuOpen',open);$('scrim').hidden=!open;
 $('menuButton').setAttribute('aria-expanded',String(open));
 $('view').inert=$('topbar').inert=open;
 $('side').inert=narrow.matches&&!open;
 if(open)($('nav').querySelector('[aria-current=page]')||$('nav').querySelector('a'))?.focus()
}
function collapse(on){
 if(on&&$('findPage').value){$('findPage').value='';drawNav()}
 $('portal').classList.toggle('rail',on);
 $('collapse').setAttribute('aria-label',on?'Expand sidebar':'Collapse sidebar');$('collapse').title=on?'Expand sidebar':'Collapse sidebar';
 $('collapse').setAttribute('aria-expanded',String(!on))
}
collapse(stored('aio.setup.rail',false)===true);
$('collapse').onclick=()=>{
 if(narrow.matches){menu(false);$('menuButton').focus();return}
 const on=!$('portal').classList.contains('rail');collapse(on);keep('aio.setup.rail',on)
};
$('menuButton').onclick=()=>menu(true);
$('scrim').onclick=()=>{menu(false);$('menuButton').focus()};
$('skip').onclick=e=>{e.preventDefault();$('view').focus()};
narrow.addEventListener('change',()=>menu(false));
addEventListener('keydown',e=>{if(e.key==='Escape'&&$('portal').classList.contains('menuOpen')){menu(false);$('menuButton').focus()}});

// ---- Pages ----
let revision=0;
function route(){
 if(!me)return;
 const name=currentPage(),mine=++revision;
 menu(false);
 for(const a of $('nav').querySelectorAll('a'))a.getAttribute('href')==='#'+name?a.setAttribute('aria-current','page'):a.removeAttribute('aria-current');
 document.title='AIOBooks · '+PAGES[name].label;
 const steps=visiblePages(),index=steps.indexOf(name);
 const progress=el('div',{class:'journey'},
  el('span',{text:'Step '+(index+1)+' of '+steps.length+' · '+PAGES[name].group}),
  el('div',{},steps.map((key,i)=>el('a',{href:'#'+key,title:PAGES[key].label,'aria-label':PAGES[key].label,class:i===index?'current':i<index?'prior':''}))));
 const page=el('div',{class:'page'},progress,pageHead(name));
 $('view').replaceChildren(page);
 const stale=()=>mine!==revision||!me;
 try{VIEWS[name](page,stale)}
 catch(error){console.error(error);page.append(card('Something went wrong','',problem(error,route)))}
}
addEventListener('hashchange',()=>{if(!me)return;route();scrollTo(0,0);$('view').focus({preventScroll:true})});

const connectionList=()=>resource(()=>api('/connections',{},{timeout:SHORT}));
const serverState=()=>resource(()=>api('/server',{},{timeout:SHORT}));

// ---- Overview ----
function overview(page,stale,final=false){
 const connections=connectionList(),comics=resource(()=>api('/sources',{action:'list'},{timeout:SHORT}));
 const warnings=el('div',{class:'stack'}),list=el('ul',{class:'checks'});
 const check=(href,action,title,source,describe)=>{
  const item=el('li',{class:'check'});
  list.append(item);
  const paint=(state,text)=>item.replaceChildren(
   el('span',{class:'mark '+state,'aria-hidden':'true',text:state==='done'?'✓':state==='info'?'→':state==='wait'?'':'!'}),
   el('div',{},el('strong',{text:title}),typeof text==='string'?el('small',{text}):text),
   el('a',{class:'btn tiny',href,text:action,'aria-label':action+': '+title}));
  if(!source)return paint('info',describe);
  const holder=el('div',{class:'inline'});
  paint('wait',holder);
  source.show(holder,data=>paint(...describe(data)),1)
 };
 check('#services','Manage','Download source',connections,c=>{
  const usenet=c.active.length;
  return [usenet||c.custom?'done':'todo',usenet?count(usenet,'Usenet server')+(c.custom?' and TorBox':''):c.custom?'TorBox is connected':'Add a Usenet server or TorBox']
 });
 check('#services','Manage','Indexers',connections,c=>{
  const n=c.builtins.length+c.sources.length;
  return [n?'done':'todo',n?count(n,'indexer connection'):'Add an indexer, Prowlarr or NZBHydra2 to find releases']
 });
 check('#sources','Manage','Comic and manga sources',comics,d=>[d.entries.length?'done':'info',d.entries.length?count(d.entries.length,'source'):'Optional: needed for manga chapters, for example MangaDex']);
 check('#providers','Review','Metadata providers',null,'Cover sources, search catalogs and library details');
 check('#catalogs','Review','Custom catalogs',null,'Personal shelves in Discover');
 check('#filters','Review','Filters',null,'Formats, sizes and keywords');
 check('#sorting','Review','Sorting',null,'Release priority and automatic selection');
 check('#metadata','Review','Metadata',null,'Main and second language, covers and discovery shelves');
 check('#playback','Review','Playback & reading',null,'Player, reader and home screen');
 if(me.host)check('#server','Manage','Server',null,PAGES.server.about);
 check('#profiles','Open','Profiles and apps',me.host?serverState():null,me.host?
  (s=>['info',count(s.profiles.length,'profile')+(s.pendingCount?' · '+count(s.pendingCount,'request')+' waiting':'')]):'Sign-in details for Jellyfin clients and OPDS readers');
 const shared=el('div',{class:'stack'});
 connections.show(shared,c=>{
  warnings.replaceChildren(...c.warnings.map(text=>el('p',{class:'alert',text})));
  shared.replaceChildren(!c.host&&c.shared?el('p',{class:'muted small',text:'The host shares their connections with you. You can add your own as well.'}):'')
 },0);
 // The error of this request already shows in the checklist.
 shared.classList.add('quiet');
 page.append(warnings,card(final?'Connections · '+me.username:'Hello, '+me.username,
  'External services are optional for titles already in your library.',list),shared);
 if(!final){
  page.append(el('div',{class:'actions'},el('a',{class:'btn',href:'#review',text:'Review existing setup'})),pager('overview'));
  return
 }
 const summary=el('div',{class:'stack'}),launch=el('div');
 page.append(summary,launch,pager('review'));
 function refresh(){
  if(stale())return;
  const unfinished=Object.entries(drafts).filter(([,d])=>d.pending||isDirty(d));
  if(unfinished.length){
   summary.replaceChildren();
   launch.replaceChildren(card('Changes still open','Save or discard your changes before launching.',
    unfinished.map(([path,d])=>{
     const metadata=path==='/metadata-settings';
     const edits=changes(d);
     const sorting=!metadata&&d.data.schema.some(k=>k.fields.some(f=>f.group==='Sorting'&&f.id in (edits[k.kind]||{})));
     return el('a',{class:'btn',href:metadata?'#'+metadataPage(d.data.schema.flatMap(k=>k.fields.filter(f=>f.id in (edits[k.kind]||{})))[0]||{}):sorting?'#sorting':'#filters',
      text:(metadata?'Metadata':'Filters & sorting')+(d.pending?' · Saving …':' · Unsaved changes')})
    })));
   return
  }
  for(const [path,label] of [['/release-settings','Filters & sorting'],['/metadata-settings','Metadata']]){
   const panel=el('div');
   summary.append(card(label,'Saved preferences by category',panel));
   resource(()=>api(path,{action:'load'},{timeout:SHORT})).show(panel,data=>{
    panel.replaceChildren(...data.schema.map(k=>el('details',{class:'reviewKind'},
     el('summary',{text:k.label||k.kind}),k.fields.map(f=>{
      const value=data.values[k.kind]?.[f.id];
      const format=v=>f.type==='catalogs'?v.name+' ('+v.query+')':f.options?.find(o=>o.value===v)?.label??(typeof v==='boolean'?(v?'On':'Off'):String(v??''));
      const text=Array.isArray(value)?value.map(format).join(' → '):format(value)+(f.unit?' '+f.unit:'');
      const target=path==='/metadata-settings'?metadataPage(f):f.group==='Sorting'?'sorting':'filters';
      return el('a',{href:'#'+target,onclick:()=>{activeTab[target]=k.kind}},
       el('span',{text:f.label}),el('strong',{text:text||'—'}))
     }))))
   },2)
  }
  launch.replaceChildren(el('div',{class:'launch'},el('div',{},el('h2',{text:'AIOBooks Web'}),el('p',{text:'Signed in as '+me.username})),
   el('a',{class:'btn primary',href:'/app',text:'Open web app →'})))
 }
 refresh();
 for(const d of Object.values(drafts))if(d.pending)d.pending.finish=refresh
}

// ---- Services ----
const KINDS={indexer:'Newznab',prowlarr:'Prowlarr',hydra:'NZBHydra2'};
const hostOf=url=>{try{return new URL(url).host}catch{return url||''}};
function services(page,stale){
 const resourceList=connectionList();
 let config;
 const notes=el('div',{class:'stack'});
 const reload=()=>resourceList.reload();

 function item(entry,label,sub,{test,edit,remove}={}){
  const note=message();
  const line=el('li',{class:'item'},el('span',{class:'badge','aria-hidden':'true',text:String(label).slice(0,1)}),
   el('div',{class:'info'},el('strong',{text:label}),el('small',{text:sub})));
  if(test){const b=btn('Test',()=>run(b,note,'Testing …',async()=>{await api('/connections',{...entry,action:'test'});say(note,'✓ Connected','good')}),'tiny');line.append(b)}
  if(edit)line.append(btn('Edit',edit,'tiny'));
  if(remove){const b=btn(remove.label||'Remove',async()=>{
    if(!await ask(remove.title,'“'+label+'” '+remove.text,remove.label||'Remove'))return;
    run(b,note,'Removing …',async()=>{await api('/connections',remove.body);await reload()})},'tiny danger');line.append(b)}
  line.append(note);
  return line
 }
 const empty=(list,text)=>{if(!list.children.length)list.append(el('li',{class:'empty',text}))};
 // The full form behind each card, also used for editing.
 function serverForm(){
  const note=message(),title=el('summary',{text:'Add a Usenet server'});
  const preset=choice('Provider',[...Object.keys(config.servers).map(n=>[n,n]),['','Other server']],'',{});
  const host=input('Server address',{placeholder:'news.example.org',required:true});
  const port=input('TLS port',{type:'number',min:1,max:65535,defaultValue:'563',required:true});
  const user=input('Username',{required:true});
  const pass=input('Password',{type:'password',autocomplete:'new-password'});
  const count=input('Connections',{type:'number',min:1,max:100,defaultValue:'8',required:true});
  const priority=choice('Priority',[],null);
  let editing='';
  const slots=()=>{
   const own=config.active.filter(s=>!s.shared).length;
   priority.field.replaceChildren(...Array.from({length:editing?own:own+1},(_,i)=>el('option',{value:i,text:i?'Backup '+i:'Primary'})));
   priority.field.value=priority.field.options.length-1
  };
  preset.field.onchange=()=>{if(preset.field.value){host.field.value=config.servers[preset.field.value];port.field.value=563}};
  const save=el('button',{class:'btn primary',value:'save',text:'Test & save'});
  const form=el('form',{class:'stack'},el('div',{class:'fields'},preset.row,host.row,user.row,pass.row,port.row,count.row,priority.row),
   el('div',{class:'actions'},save,el('button',{class:'btn',value:'test',text:'Test only'}),btn('Clear',()=>reset(),'ghost')),note);
  const box=el('details',{},title,form);
  function reset(){form.reset();editing='';title.textContent='Add a Usenet server';pass.field.placeholder='';say(note);slots()}
  form.onsubmit=e=>{
   e.preventDefault();const action=e.submitter?.value||'save';
   run(form,note,'Testing …',async()=>{
    await api('/connections',{type:'server',action,id:editing,host:host.field.value,port:port.field.value,username:user.field.value,key:pass.field.value,connections:Number(count.field.value),priority:Number(priority.field.value)});
    if(action==='test')return say(note,'✓ Connection successful','good');
    await reload();reset();say(note,'✓ Verified and saved','good')
   })
  };
  return {box,slots:()=>{if(!editing)slots()},edit(s,i){
   reset();editing=s.name;title.textContent='Edit '+s.host;host.field.value=s.host;port.field.value=s.port;user.field.value=s.username||'';count.field.value=s.connections||4;
   pass.field.placeholder='Leave blank to keep it';slots();priority.field.value=i;box.open=true;box.scrollIntoView({block:'nearest',behavior:'smooth'});host.field.focus({preventScroll:true})}}
 }

 function indexerForm(){
  const note=message(),title=el('summary',{text:'Add with all settings'}),hint=el('p',{class:'muted small'});
  const type=choice('Type',[['indexer','Indexer · Newznab'],['prowlarr','Prowlarr'],['hydra','NZBHydra2']],'indexer');
  const preset=choice('Provider',[...Object.keys(config.presets).map(n=>[n,n]),['','Other indexer']],'');
  const name=input('Name',{placeholder:'My indexer',maxLength:60});
  const url=input('API URL',{required:true},{class:'full'});
  const key=input('API key',{type:'password',autocomplete:'new-password'},{class:'full'});
  let editing='';
  function paint(){
   const t=type.field.value;
   preset.row.hidden=t!=='indexer';
   url.row.firstChild.textContent=t==='indexer'?'API URL':'Base URL';
   url.field.placeholder=t==='indexer'?'https://indexer.example.org/api':t==='prowlarr'?'https://prowlarr.example.org':'https://hydra.example.org';
   hint.textContent=(t==='prowlarr'?'API key: Prowlarr → Settings → General. All its enabled Usenet and torrent indexers are searched.':
    t==='hydra'?'API key: NZBHydra2 → Config → Main. /api is added for you.':'API key: on the profile or API page of your indexer account. /api is added if the address has no path.')+
    ' An http:// or home network address must be listed in INDEXER_ORIGINS on the server.'
  }
  type.field.onchange=()=>{preset.field.value='';paint()};
  preset.field.onchange=()=>{if(preset.field.value){url.field.value=config.presets[preset.field.value];name.field.value=preset.field.value}};
  const form=el('form',{class:'stack'},el('div',{class:'fields'},type.row,preset.row,name.row,url.row,key.row),hint,
   el('div',{class:'actions'},el('button',{class:'btn primary',value:'save',text:'Test & save'}),el('button',{class:'btn',value:'test',text:'Test only'}),btn('Clear',()=>reset(),'ghost')),note);
  const box=el('details',{},title,form);
  function reset(){form.reset();editing='';title.textContent='Add with all settings';key.field.placeholder='';say(note);paint()}
  form.onsubmit=e=>{
   e.preventDefault();const action=e.submitter?.value||'save';
   run(form,note,'Testing …',async()=>{
    await api('/connections',{type:type.field.value,action,id:editing,name:name.field.value,url:url.field.value,key:key.field.value});
    if(action==='test')return say(note,'✓ Connection successful','good');
    await reload();reset();say(note,'✓ Verified and saved','good')
   })
  };
  paint();
  return {box,edit(x){
   reset();editing=x.id;title.textContent='Edit '+x.name;type.field.value=x.type;name.field.value=x.name;url.field.value=x.url;paint();
   key.field.placeholder='Leave blank to keep it (same address)';box.open=true;box.scrollIntoView({block:'nearest',behavior:'smooth'});name.field.focus({preventScroll:true})}}
 }

 // One field for any of them.
 function quickAdd(){
  const note=message();
  const address=input('Link, server or key',{placeholder:'Paste an indexer link, Prowlarr, news.example.org …',required:true});
  const key=input('API key',{type:'password',autocomplete:'new-password',placeholder:'Not needed if the link already has it'});
  const user=input('Username',{}),pass=input('Password',{type:'password',autocomplete:'new-password'});
  const login=el('div',{class:'fields',hidden:true},user.row,pass.row);
  const usenetName=/^(nntps?:\/\/|news\.)|:(563|119)$|^(easynews|newshosting|eweka|usenetserver|frugal ?usenet|newsdemon)$/i;
  const fields=()=>{const s=usenetName.test(address.field.value.trim());login.hidden=!s;key.row.hidden=s};
  address.field.oninput=()=>{say(note);fields()};
  const chips=[['SceneNZBs'],['NZBgeek'],['NZBFinder'],['DrunkenSlug'],['Eweka'],['Newshosting'],['Frugal Usenet'],['TorBox','torbox.app'],['Prowlarr','','https://prowlarr.example.org'],['NZBHydra2','','https://hydra.example.org']];
  const row=el('div',{class:'chips',role:'group','aria-label':'Common providers'},chips.map(([name,value,placeholder])=>el('button',{type:'button',class:'chip',text:name,onclick:()=>{
   address.field.value=value??name;address.field.placeholder=placeholder||'';fields();
   (!address.field.value?address.field:login.hidden?key.field:user.field).focus()}})));
  const form=el('form',{class:'stack',autocomplete:'off'},row,address.row,key.row,login,el('div',{class:'actions'},el('button',{class:'btn primary',text:'Add'})),note);
  form.onsubmit=e=>{
   e.preventDefault();
   run(form,note,'Recognizing and testing …',async()=>{
    const s=!login.hidden;
    const found=await api('/connections',{action:'quick',address:address.field.value,key:s?'':key.field.value,username:s?user.field.value:'',password:s?pass.field.value:''});
    form.reset();fields();await reload();
    say(note,'✓ '+found.label+' “'+found.name+'” is connected.','good')
   })
  };
  return card('Add a connection','One field for Usenet servers, indexers, Prowlarr, NZBHydra2 and TorBox. It is tested before it is saved.',form)
 }

 function torboxForm(){
  const note=message(),key=input('TorBox API key',{type:'password',autocomplete:'new-password',required:true});
  const form=el('form',{class:'stack'},key.row,el('div',{class:'actions'},el('button',{class:'btn primary',value:'save',text:'Test & save'})),note);
  form.onsubmit=e=>{e.preventDefault();run(form,note,'Testing …',async()=>{
   await api('/connections',{type:'torbox',action:'save',key:key.field.value});form.reset();await reload();say(note,'✓ Verified and saved','good')})};
  return form
 }


 const usenetCard=card('Usenet servers','Downloads and streams come from here.'),indexerCard=card('Indexers','They find the releases. One Prowlarr or NZBHydra2 can cover many at once.'),
  torboxCard=card('TorBox','Optional cloud download service.');
 let parts;
 // The forms stay when the lists reload, so that nothing typed is lost.
 function build(){
  if(parts)return parts;
  const usenet=el('ul',{class:'items'}),indexers=el('ul',{class:'items'}),torbox=el('ul',{class:'items'}),servers=serverForm(),indexer=indexerForm();
  return parts={servers,indexer,usenet,indexers,torbox,
   usenetBody:[usenet,tips('Setup tips',[
    ['Use the ',strong('TLS port, usually 563'),' (some providers also offer 443). Unencrypted port 119 does not work.'],
    'Username and password are those of your Usenet provider, not of your indexer.',
    ['Start with ',strong('8 to 20 connections'),' and never more than your plan allows. More does not help once your line is full.'],
    'Add a second provider as a backup: it is asked for articles the primary one is missing.',
    'The server must be reachable under a public address.']),servers.box],
   indexerBody:[indexers,tips('Setup tips',[
    ['A single ',strong('Newznab'),' indexer needs its API URL and your API key, found on the profile or API page of the indexer’s website. Pasting a link that contains ',code('apikey=…'),' is enough.'],
    [strong('Prowlarr'),': base URL plus the key from Settings → General. It also brings torrent indexers.'],
    [strong('NZBHydra2'),': base URL plus the key from Config → Main.'],
    ['Addresses start with ',code('https://'),'. For ',code('http://'),' or home network addresses, the server owner adds them to ',code('INDEXER_ORIGINS'),' and restarts.']]),indexer.box],
   torboxBody:[torbox,el('details',{},el('summary',{text:'Set a TorBox key'}),torboxForm()),
    el('p',{class:'muted small'},'Your key is under Settings on ',link('https://torbox.app/settings','torbox.app'),'.')]}
 }
 // A panel that failed lost its content: put the kept parts back.
 const fill=(node,body)=>{if(node.firstChild!==body[0])node.replaceChildren(...body)};
 resourceList.show(usenetCard.panel,(data,node)=>{
  config=data;const p=build();fill(node,p.usenetBody);
  notes.replaceChildren(...config.warnings.map(text=>el('p',{class:'alert',text})));
  let own=0;
  p.usenet.replaceChildren(...config.active.map(s=>{
   if(s.shared)return item(s,s.name,'Shared by the host');
   const i=own++;
   return item({type:'server',id:s.name,host:s.host,port:s.port,username:s.username,priority:i,connections:s.connections},s.host||s.name,
    (i?'Backup '+i:'Primary')+' · TLS '+s.port+' · '+s.connections+' connections',
    {test:true,edit:()=>p.servers.edit(s,i),remove:{title:'Remove server?',text:'will be removed.',body:{action:'remove-server',id:s.name}}})
  }));
  empty(p.usenet,'No Usenet server yet.');
  p.servers.slots()
 });
 resourceList.show(indexerCard.panel,(data,node)=>{
  config=data;const p=build();fill(node,p.indexerBody);
  const covered=new Set(config.sources.filter(s=>s.url).map(s=>hostOf(s.url).split(':')[0]));
  p.indexers.replaceChildren(
   ...config.builtins.filter(b=>!covered.has(b.host)).map(b=>b.shared||!config.host?item(b,b.name,'Shared by the host'):
    item({type:'indexer',id:'prowlarr-'+b.id,name:b.name,url:b.url},b.name,'Built-in Prowlarr',{test:true})),
   ...config.sources.map(x=>x.shared?item(x,x.name,KINDS[x.type]+' · shared by the host'):
    item({type:x.type,id:x.id,name:x.name,url:x.url},x.name,KINDS[x.type]+' · '+hostOf(x.url),
     {test:true,edit:()=>p.indexer.edit(x),remove:{title:'Remove indexer?',text:'will be removed.',body:{action:'remove',id:x.id}}})));
  empty(p.indexers,'No indexer yet.')
 });
 resourceList.show(torboxCard.panel,(data,node)=>{
  config=data;const p=build();fill(node,p.torboxBody);
  p.torbox.replaceChildren(item({type:'torbox',id:'torbox'},'TorBox',config.custom?'Your key is saved':config.host?'No key of your own. A key set on the server is used if there is one.':config.shared?'No key of your own. TorBox needs your own key.':'Not set up',
   {test:config.custom||config.host,remove:config.custom?{title:'Remove your key?',text:'key will be removed.',body:{action:'reset'}}:null}))
 });
 page.append(notes,quickAdd(),usenetCard,indexerCard,torboxCard,pager('services'))
}

// Comic and manga sources: MangaDex, Cubari, Aidoku source lists and OPDS catalogs.
function sources(page,stale){
 const list=el('ul',{class:'items'}),note=message();
 const address=input('Link',{placeholder:'Source list, mangadex.org, cubari.moe or OPDS link',type:'text'});
 const user=input('Catalog username',{}),pass=input('Catalog password',{type:'password',autocomplete:'new-password'});
 const login=el('div',{class:'fields',hidden:true},user.row,pass.row);
 const filter=input('Find a source',{type:'search',placeholder:'Name, language or ID'}),pick=choice('Source',[]);
 const series=input('Series JSON with direct image links',{type:'url',placeholder:'https://…/series.json'});
 const connect=el('button',{type:'button',class:'btn primary',text:'Connect',disabled:true});
 const picker=el('div',{class:'stack',hidden:true},filter.row,pick.row,series.row,el('div',{class:'actions'},connect));
 let options={},index='';
 const picked=()=>{connect.disabled=!pick.field.value;series.row.hidden=pick.field.value!=='multi.cubari'};
 function search(){
  const q=filter.field.value.trim().toLowerCase();
  const found=Object.entries(options).filter(([key,name])=>(key+' '+name).toLowerCase().includes(q));
  pick.field.replaceChildren(el('option',{value:'',text:'Choose a source'}),...found.map(([value,text])=>el('option',{value,text})));
  picked();say(note,found.length+' sources found · choose one to connect.')
 }
 filter.field.oninput=search;pick.field.onchange=picked;

 async function manage(action,params={},control){
  await run(control,note,'Please wait …',async()=>{
   const d=await api('/sources',{action,...params},{timeout:action==='list'?SHORT:LONG});
   if(stale())return;
   if(d.login){login.hidden=false;say(note,d.message,'bad');user.field.focus();return}
   if(d.confirm){
    say(note);
    const {name,id,host,token}=d.confirm;
    if(await ask('Install extension?','“'+name+'” ('+id+') from '+host+' is third-party code with network access, including your local network. It replaces a source with the same ID.','Install'))await manage(action,{...params,confirm:token},control);
    return
   }
   if(d.sources){options=d.sources;index=d.index;picker.hidden=false;filter.field.value='';search();return}
   show(d);
   if(d.added){login.hidden=true;address.field.value=user.field.value=pass.field.value=''}
   say(note,d.added?'✓ Added '+d.added+'.':({connect:'✓ Source connected.',login:'✓ Signed in.',logout:'Signed out.',reset:'Source cache cleared.',update:'Source list checked and package reloaded.',remove:'Source disconnected.'})[action]||'',d.added||action==='connect'?'good':'');
   if(action==='connect')picker.hidden=true
  })
 }
 function show(d){
  holder.replaceChildren(list);
  list.replaceChildren(...d.entries.map(entry=>{
   const row=el('li',{class:'item'},el('span',{class:'badge','aria-hidden':'true',text:entry.name.slice(0,1)}),
    el('div',{class:'info'},el('strong',{text:entry.name}),el('small',{text:entry.shared?'Shared by the host':entry.adapter==='opds'?'OPDS catalog':entry.adapter.startsWith('multi.')?'Built in':'Extension'})));
   if(entry.shared)return row;
   const id=entry.id,action=(label,key)=>{const b=btn(label,()=>manage(key,{id},b),'tiny');row.append(b)};
   if(d.host&&!['multi.mangadex','multi.cubari','opds'].includes(entry.adapter))action('Update','update');
   if(d.host&&entry.adapter==='en.comix')action('Reset cache','reset');
   const remove=btn('Remove',async()=>{if(await ask('Remove source?','“'+entry.name+'” is no longer searched.','Remove'))manage('remove',{id},remove)},'tiny danger');
   if(d.host&&entry.adapter==='en.madokami'){
    const name=input('Madokami username',{autocomplete:'username',required:true}),secret=input('Madokami password',{type:'password',autocomplete:'current-password',required:true});
    action('Sign out','logout');
    row.append(remove,el('form',{onsubmit:e=>{e.preventDefault();const password=secret.field.value;secret.field.value='';manage('login',{id,username:name.field.value.trim(),password},e.target)}},
     el('p',{class:'muted small',text:'This sign-in is shared by everyone who uses the extension.'}),el('div',{class:'fields'},name.row,secret.row),el('div',{class:'actions'},el('button',{class:'btn tiny',text:'Sign in'}))))
   }else row.append(remove);
   return row
  }));
  if(!d.entries.length)list.append(el('li',{class:'empty',text:'No comic or manga source yet.'}))
 }
 const form=el('form',{class:'stack',autocomplete:'off'},address.row,login,el('div',{class:'actions'},el('button',{class:'btn primary',text:'Add link'}),
  el('button',{type:'button',class:'btn',text:'Add MangaDex',onclick:e=>manage('link',{url:'https://mangadex.org'},e.target)})),picker,note);
 form.onsubmit=e=>{e.preventDefault();if(!address.field.value.trim())return say(note,'Paste a link first.','bad');manage('link',{url:address.field.value.trim(),username:user.field.value.trim(),password:pass.field.value},form)};
 address.field.oninput=()=>{options={};picker.hidden=true;login.hidden=true;user.field.value=pass.field.value='';say(note)};
 connect.onclick=()=>manage('connect',{adapter:pick.field.value,index,series:series.field.value.trim()},connect);
 const holder=el('div');
 async function load(){
  holder.replaceChildren(skeleton(3));
  try{const d=await api('/sources',{action:'list'},{timeout:SHORT});if(!stale())show(d)}
  catch(error){if(!stale())holder.replaceChildren(problem(error,load))}
 }
 page.append(card('Your sources','MangaDex, Cubari, Aidoku source lists and OPDS catalogs.',holder),
  card('Add a source','Paste a link, or add MangaDex with one button.',form,
   tips('Setup tips',[
   [strong('MangaDex'),': one button, no account. A link to a single ',code('mangadex.org/title/…'),' adds just that series.'],
   [strong('Cubari'),': paste a ',code('cubari.moe/read/…'),' link or the address of a series JSON file.'],
   [strong('Aidoku'),': paste a source list link (',code('https://…/index.min.json'),' or ',code('aidoku://…'),') and pick a source. Extensions other than MangaDex and Cubari are installed by the host only.'],
   [strong('OPDS'),' (Komga ',code('/opds/v1.2/catalog'),', Kavita’s OPDS link, Calibre-Web ',code('/opds'),'): paste the link; you are asked for a sign-in if needed. A server at home must be listed in ',code('SOURCE_ORIGINS'),'.']])),
  pager('sources'));
 load()
}

// ---- Schema pages: Filters, Sorting, Metadata ----
// One draft per endpoint, so that Filters and Sorting share what is not saved yet.
let drafts={};
const forgetDrafts=()=>{drafts={}};
const same=(a,b)=>JSON.stringify(a)===JSON.stringify(b);
const isDirty=d=>!!d&&!same(d.values,d.saved);
addEventListener('beforeunload',e=>{if(me&&Object.values(drafts).some(d=>d.pending||isDirty(d)))e.preventDefault()});
const activeTab={};
function adopt(path,data){
 return drafts[path]={data,values:structuredClone(data.values),saved:structuredClone(data.values)}
}
// Only what changed is sent.
function changes(d,baseline=d.saved){
 const result={};
 for(const [kind,fields] of Object.entries(d.values))for(const [id,value] of Object.entries(fields))
  if(!same(value,baseline[kind]?.[id]))(result[kind]||={})[id]=value;
 return result
}
function templates(page,stale){
 const note=message(),items=[
  ['listen','Audiobook listener','Unabridged releases from 128 kbps when known. Newest titles first, upcoming titles hidden.'],
  ['reader','E-reader','EPUB first, then AZW3, MOBI and PDF. Prefer smaller files and descriptions in your languages. Hide upcoming books.'],
  ['illustrated','Comics & manga','CBZ before CBR and PDF. Manga searches start with AniList, covers with MangaDex.']
 ];
 const grid=el('div',{class:'templateList'});
 for(const [id,title,hint] of items){
  const button=el('button',{class:'template',type:'button'},el('span',{class:'tile'},icon(PAGES[{listen:'playback',reader:'sources',illustrated:'catalogs'}[id]].icon)),
   el('span',{},el('strong',{text:title}),el('small',{text:hint})),icon('m9 6 6 6-6 6'));
  button.onclick=async()=>{
   if(Object.values(drafts).some(d=>d.pending||isDirty(d)))return say(note,'Save or discard your edits first. Review & launch shows open changes.','bad');
   if(!await ask('Apply '+title+'?',hint+' This saves the listed preferences for this profile. Languages, catalogs and connections stay unchanged.','Apply template'))return;
   await run(button,note,'Applying …',async()=>{
    await api('/config',{action:'template',id});
    if(!stale()){forgetDrafts();say(note,'✓ '+title+' saved. You can fine-tune the settings in Preferences.','good')}
   })
  };
  grid.append(button)
 }
 page.append(grid,note,pager('templates'))
}

function catalogEditor(values,change){
 let items=[...values];
 const list=el('div'),note=message(),name=input('Catalog name',{maxLength:60,required:true,placeholder:'My classics'}),
 query=input('Match text',{maxLength:60,required:true,placeholder:'Jules Verne'});
 const add=btn('Add catalog',null,'primary');add.type='submit';
 function update(next){
  items=next;change(next);draw()
 }
 function draw(){
  list.replaceChildren(...items.map((item,i)=>{
   const move=by=>{const next=[...items];next.splice(i,1);next.splice(i+by,0,item);update(next)};
   const arrow=by=>el('button',{class:'iconBtn',type:'button',disabled:!items[i+by],onclick:()=>move(by),
    'aria-label':'Move '+item.name+(by<0?' up':' down'),text:by<0?'↑':'↓'});
   return el('div',{class:'catalogRow'},el('div',{},strong(item.name),el('small',{text:item.query})),arrow(-1),arrow(1),
    btn('Remove',()=>update(items.filter(x=>x!==item)),'tiny'))
  }));
  add.disabled=items.length>=10
 }
 const form=el('form',{class:'catalogForm',onsubmit:e=>{
  e.preventDefault();
  const item={name:name.field.value.trim(),query:query.field.value.trim()};
  if(!item.name||!item.query||items.some(x=>x.name.toLowerCase()===item.name.toLowerCase()))return say(note,'Choose a unique name and enter text to match.','bad');
  if(items.length>=10)return;
  update([...items,item]);form.reset();say(note);name.field.focus()
 }},name.row,query.row,add);
 draw();return el('div',{},list,form,note)
}

function previewPanel(kind,values,stale,session,jump){
 jump.textContent="Preview";
 const result=el('div',{class:'previewResults','aria-live':'polite'});
 const query=el('input',{type:'search',placeholder:'Search your sources…',minLength:2,required:true,'aria-label':'Preview search'});
 const search=el('button',{class:'btn',type:'submit',text:'Search'});
 let {token,term}=session,timer,version=0,searching=false;
 query.value=term;
 async function render(q=''){
  const mine=++version;
  searching=search.disabled=!!q;
  if(q)result.replaceChildren('Searching …');
  const snapshot=structuredClone(values());
  try{
   const data=await api('/release-preview',{kind,values:snapshot,token:q?null:token,q});
   if(stale()||mine!==version)return;
   jump.textContent='Preview · '+data.count+' of '+data.total;
   token=data.token;
   if(q)term=q;
   Object.assign(session,{token,term});
   result.replaceChildren(strong((token?'“'+term+'”':'Sample releases')+' · '+data.count+' of '+data.total+' shown'+(data.count>5?' · Top 5':'')),
    ...data.items.map(item=>el('div',{class:'previewHit'},el('span',{text:item.title}),el('small',{text:item.source+(item.size?' · '+item.size:'')}))),
    ...data.warnings.map(text=>el('small',{text})));
   if(!same(values(),snapshot))schedule()
  }catch(error){if(!stale()&&mine===version){jump.textContent='Preview';result.replaceChildren(el('p',{class:'alert',text:error.message}))}}
  finally{if(mine===version)searching=search.disabled=false}
 }
 function schedule(){
  if(timer)clearTimeout(timer);
  timer=setTimeout(()=>{if(!stale()&&!searching)render()},220)
 }
 const form=el('form',{class:'previewForm',onsubmit:e=>{e.preventDefault();if(!searching&&query.value.trim().length>=2)render(query.value.trim())}},
  query,search,btn('Sample',()=>{session.token=token=null;session.term=term=query.value='';render()},'tiny'));
 const box=card('Live preview','Test filters on sample releases or search up to 500 matches. Changes update this list before saving.',form,result);
 box.classList.add('hero-card');
 return {box,schedule}
}

const providerField=f=>['catalogSource','lookup','covers','stores','providers','descriptions'].includes(f.id);
const metadataPage=f=>providerField(f)?'providers':f.type==='catalogs'?'catalogs':'metadata';

function schemaPage(name,path,belongs){
 return (page,stale)=>{
  const body=el('div',{class:'stack'}),note=message(),bar=el('div',{class:'saveBar',hidden:true});
  async function submit(action){
   const d=drafts[path];
   if(stale()||!d||d.pending)return;
   const snapshot=structuredClone(d.values),pending=d.pending={action,finish};
   changed();
   try{
    const request=action==='save'?{action,values:changes(d)}:{action};
    const data=await api(path,request,{timeout:SHORT});
    if(drafts[path]!==d)return; // The session or configuration was replaced.
    // Rebase only edits made during the request, including reversions to the old baseline.
    const later=changes(d,snapshot),next=adopt(path,data);
    for(const [kind,fields] of Object.entries(later))Object.assign(next.values[kind]||={},fields)
   }catch(error){
    if(drafts[path]!==d)return;
    delete d.pending;pending.finish(action,error);return
   }
   pending.finish(action)
  }
  function finish(action,error){
   if(stale())return;
   if(error){changed();bar.hidden=false;say(note,error.message,'bad');return}
   draw();
   const d=drafts[path];
   if(isDirty(d))return;
   bar.hidden=false;say(note,action==='save'?'✓ Saved':'✓ Reset to defaults','good');
   setTimeout(()=>{if(!stale()&&drafts[path]===d&&!d.pending&&!isDirty(d))bar.hidden=true},2500)
  }
  const save=btn('Save changes',()=>submit('save'),'primary');
  const discard=btn('Discard',()=>{const d=drafts[path];d.values=structuredClone(d.saved);draw();say(note)});
  const jump=btn('Preview',()=>preview.box.scrollIntoView({block:'center'}),'tiny');
  bar.append(note);
  if(path==='/release-settings')bar.append(jump);
  bar.append(el('div',{class:'actions'},discard,save));
  let presetButtons=[],preview;
  const previews={};
  function changed(){
   const d=drafts[path],dirty=isDirty(d);
   preview?.schedule();
   resetButton.disabled=!!d.pending;
   bar.hidden=!dirty&&!d.pending;save.disabled=discard.disabled=!dirty||!!d.pending;
   say(note,d.pending?(d.pending.action==='save'?'Saving …':'Resetting …'):dirty?'Unsaved changes':'');
   for(const [preset,button] of presetButtons){
    const entries=Object.entries(preset.values).flatMap(([kind,fields])=>Object.entries(fields).map(([id,v])=>[kind,id,v]));
    button.setAttribute('aria-pressed',String(entries.length>0&&entries.every(([kind,id,v])=>same(d.values[kind]?.[id],v))))
   }
  }
  function fieldRow(kind,field){
   const d=drafts[path];d.values[kind]||={};
   const value=d.values[kind][field.id],set=next=>{d.values[kind][field.id]=next;changed()};
   const options=(field.options||[]).map(o=>[o.value,o.label]);
   let control,stack=false;
   if(field.type==='catalogs'){control=catalogEditor(value,set);stack=true}
   else if(field.type==='toggle')control=toggle(!!value,set);
   else if(field.type==='select')control=select(options,value,set);
   else if(field.type==='order'){control=orderList(options,Array.isArray(value)?value:[],set);stack=true}
   else if(field.type==='tags'){control=tagList(Array.isArray(value)?value:[],set,field.label);stack=true}
   else if(field.type==='number'){
    const min=field.min??0,max=field.max??Number.MAX_SAFE_INTEGER;
    const number=el('input',{type:'number',step:1,min,max,value:value??0,inputMode:'numeric'});
    number.oninput=()=>{const n=Number(number.value);if(number.value!==''&&Number.isInteger(n)&&n>=min&&n<=max)set(n)};
    number.onchange=()=>{const n=Math.min(max,Math.max(min,Math.round(Number(number.value)||0)));number.value=n;set(n)};
    control=el('div',{class:'numberBox'},number,field.unit?el('span',{text:field.unit}):null)
   }else return null;
   const hint=[field.hint,field.type==='number'&&!field.min&&!/\b0\b/.test(field.hint||'')?'0 means no limit.':'',field.type==='order'?'Unticked entries are not used.':''].filter(Boolean).join(' ');
   return row(field.label,hint,control,{stack})
  }
  function groupCards(kind,fields){
   const groups=new Map();
   for(const field of fields){const key=field.group||'General';if(!groups.has(key))groups.set(key,[]);groups.get(key).push(field)}
   return [...groups].map(([title,list],index)=>{
    const rows=list.map(f=>fieldRow(kind,f));
    if(name==='filters')return el('details',{class:'filterGroup',open:index===0},
     el('summary',{},strong(title),el('small',{text:list.map(f=>f.label).join(' · ')}),icon('m9 6 6 6-6 6')),
     el('div',{class:'rows'},rows));
    const box=card(title,'',...rows);box.panel.classList.add('rows');return box
   })
  }
  function draw(){
   const d=drafts[path],parts=(d.data.warnings||[]).map(text=>el('p',{class:'alert',text}));
   // Filters and Sorting can take over the same in-flight request.
   if(d.pending)d.pending.finish=finish;
   presetButtons=[];
   const schema=d.data.schema.map(k=>({...k,fields:k.fields.filter(belongs)})).filter(k=>k.fields.length);
   if(d.data.presets?.length&&['filters','metadata'].includes(name)){
    const grid=el('div',{class:'presets'},d.data.presets.map(preset=>{
     if(name==='metadata'&&preset.id==='default'){
      const values=structuredClone(preset.values);
      for(const row of Object.values(values))delete row.catalogs;
      preset={...preset,values,hint:'Restore metadata and providers. Keep custom catalogs.'}
     }
     const button=el('button',{type:'button',class:'preset',onclick:()=>{
      for(const [kind,fields] of Object.entries(preset.values))d.values[kind]={...d.values[kind],...structuredClone(fields)};
      draw();if(!d.pending&&isDirty(d))say(note,'“'+preset.label+'” applied. Save to keep it.')
     }},el('strong',{text:preset.label}),el('small',{text:preset.hint||''}));
     presetButtons.push([preset,button]);return button
    }));
    parts.push(el('section',{class:'card'},el('div',{class:'cardHead'},el('div',{},el('h2',{text:'Presets'}),el('p',{text:'A starting point. Change anything afterwards.'}))),grid))
   }
   // The languages apply everywhere, so they stand above the tabs.
   const general=schema.find(k=>k.kind==='general'),isLanguage=f=>name==='metadata'&&f.type==='select'&&/language/i.test(f.group||'')&&/language/i.test(f.id+f.label);
   const languages=general?general.fields.filter(isLanguage):[];
   if(languages.length){
    const box=card('Languages','Results, releases, covers and descriptions come in your main language first, then the second one, then the rest.',...languages.map(f=>fieldRow('general',f)));
    box.classList.add('hero-card');box.panel.classList.add('duo');parts.push(box);
    general.fields=general.fields.filter(f=>!isLanguage(f))
   }
   const kinds=schema.filter(k=>k.fields.length);
   if(kinds.length){
    let chosen=kinds.some(k=>k.kind===activeTab[name])?activeTab[name]:kinds[0].kind;
    const content=el('div',{class:'stack'});
    const fill=()=>{
     const k=kinds.find(k=>k.kind===chosen);
     activeTab[name]=chosen;
     let current;
     if(path==='/release-settings')current=previewPanel(k.kind,()=>d.values[k.kind],()=>stale()||preview!==current,previews[k.kind]??={token:null,term:''},jump);
     preview=current;
     content.className=preview?'stack previewStack':'stack';
     content.replaceChildren(...(preview?[preview.box]:[]),...groupCards(k.kind,k.fields));changed()
    };
    if(kinds.length>1)parts.push(tabs(kinds.map(k=>[k.kind,k.label]),chosen,key=>{chosen=activeTab[name]=key;fill()},'Kind of title'));
    parts.push(content);
    body.replaceChildren(...parts,reset);fill()
   }else{body.replaceChildren(...parts,card('','',el('p',{class:'empty',text:'This server offers no settings here yet.'})));changed()}
  }
  const resetButton=btn(path==='/metadata-settings'?'Reset metadata to defaults':'Reset filters and sorting',async()=>{
   if(!await ask('Reset to defaults?',path==='/metadata-settings'?'All metadata preferences of this profile return to their defaults.':'All filters and sorting rules of this profile return to their defaults.','Reset'))return;
   return submit('reset')
  },'danger');
  const reset=el('div',{class:'actions'},resetButton);
  async function load(){
   body.replaceChildren(card('','',skeleton(4)),card('','',skeleton(3)));
   try{
    const data=await api(path,{action:'load'},{timeout:SHORT});
    if(stale())return;
    if(!Array.isArray(data.schema)||!data.values)throw new Error('The server sent settings this page cannot read.');
    adopt(path,data);draw()
   }catch(error){if(!stale())body.replaceChildren(card('Settings could not be loaded','',problem(error,load)))}
  }
  page.append(body,pager(name),bar);
  if(drafts[path]?.pending||isDirty(drafts[path]))draw();else load()
 }
}

// ---- Playback and reading ----
// The same keys and values the web app uses: static/preferences.js (per profile) and static/settings.js (per browser).
const HOME={continue:'Continue',stats:'Statistics',goal:'Yearly goal',recent:'Recently added',next:'Next up',downloads:'Downloads',collections:'Collections',wishlist:'Wishlist',finished:'Finished this year',library:'Your library'};
const DEVICE={accent:'',theme:'ambient',themeChosen:false,motion:'full',start:'Overview',covers:'medium',shortTitles:true,player:'classic',backdrop:'off',backdropWhere:'overview',
 discoveryKind:'all',hideOwned:false,skip:'15',speed:'1',rewind:'0',turn:'flip',skipSilence:false,onlineChapters:true,sleep:'0',awake:true,textSize:'medium',readerSurround:'dark',autoPickSource:false};
const SOURCE_LANGUAGES={de:'German',en:'English',fr:'French',es:'Spanish',it:'Italian',pt:'Portuguese',nl:'Dutch',pl:'Polish',ru:'Russian',uk:'Ukrainian',ja:'Japanese',ko:'Korean',zh:'Chinese',ar:'Arabic',hi:'Hindi',sv:'Swedish',da:'Danish',no:'Norwegian',fi:'Finnish',tr:'Turkish'};
const TRANSLATE=['de','en','fr','es','it','pt','nl','pl','tr','ru','uk','ar','ja','ko','zh'].map(code=>[code,SOURCE_LANGUAGES[code]]);
const pairs=(...list)=>list.map(x=>Array.isArray(x)?x:[x,x]);

function playback(page,stale){
 const note=message();note.classList.add('toast');
 let timer;
 const flash=(text,kind='good')=>{say(note,text,kind);note.classList.add('toast');clearTimeout(timer);if(kind==='good')timer=setTimeout(()=>say(note),2000)};

 // Per profile, synced to every device.
 const prefs=resource(()=>api('/preferences',{since:0,changes:{}},{timeout:SHORT}));
 let queue=Promise.resolve();
 const value=(key,fallback)=>prefs.data.values[key]?.value??fallback;
 function store(key,next){
  const at=Math.max(Date.now(),(prefs.data.values[key]?.at||0)+1),entry={value:next,at};
  prefs.data.values[key]=entry;
  queue=queue.then(async()=>{
   try{await api('/preferences',{since:0,changes:{[key]:entry}},{timeout:SHORT});if(!stale())flash('✓ Saved')}
   catch(error){if(!stale()){flash('Not saved: '+error.message,'bad');prefs.reload()}}
  })
 }
 // Per browser.
 const device=stored('aio.prefs',{});
 // As in static/settings.js, a Graphite saved along with the old default is not a choice.
 const local=key=>key==='theme'&&!device.themeChosen&&device.theme==='graphite'?'ambient':typeof device[key]===typeof DEVICE[key]?device[key]:DEVICE[key];
 function setLocal(key,next){
  const all=stored('aio.prefs',{});all[key]=next;device[key]=next;
  if(key==='theme')all.themeChosen=true;
  keep('aio.prefs',all);flash('✓ Saved in this browser')
 }
 const pick=(label,key,options,hint)=>row(label,hint,select(options,local(key),v=>setLocal(key,v)));
 const flag=(label,key,hint)=>row(label,hint,toggle(local(key),v=>setLocal(key,v)));
 const rows=(title,text,...children)=>{const box=card(title,text,...children);box.panel.classList.add('rows');return box};

 let kind='ebook';
 const reader=card('Reader','Per kind of title. Synced to all devices of this profile.');
 function drawReader(node){
  const content=el('div',{class:'rows'});
  const fill=()=>{
   const key='reader.'+kind;
   const current={layout:'Single',size:'Fit page',tone:'Original',turn:local('turn'),rtl:kind==='manga',edges:true,preload:true,translateTo:localStorage.getItem('aio.translateTo')||'de',...value(key,{})};
   const set=(field,next)=>{current[field]=next;store(key,{...current})};
   const choose=(label,field,options,hint)=>row(label,hint,select(options,current[field],v=>set(field,v)));
   const check=(label,field,hint)=>row(label,hint,toggle(!!current[field],v=>set(field,v)));
   content.replaceChildren(
    choose('Page layout','layout',pairs('Single','Double','Cover + pairs')),
    choose('Page size','size',pairs('Fit page','Fit width','Enlarge')),
    choose('Paper tone','tone',pairs('Original','Warm','Night')),
    choose('Page turn','turn',[['flip','Curl'],['fade','Fade'],['none','Instant']]),
    choose('Reading direction','rtl',[[false,'Left to right'],[true,'Right to left']]),
    check('Tap the edges to turn','edges'),check('Load the next pages ahead','preload'),
    choose('Translate to','translateTo',TRANSLATE,'Used when translation is turned on in the reader.'))
  };
  fill();
  node.replaceChildren(el('div',{class:'panelTabs'},tabs([['ebook','Books'],['comic','Comics'],['manga','Manga']],kind,k=>{kind=k;fill()},'Kind of title')),content)
 }
 reader.panel.classList.add('flush');
 prefs.show(reader.panel,(data,node)=>drawReader(node),5);

 const goalRow=el('div'),yearRow=el('div');
 const goals=rows('Goals','Synced to all devices of this profile.',goalRow,yearRow);
 prefs.show(goalRow,(data,node)=>{
  const current=value('goal',{minutes:30}).minutes;
  node.replaceChildren(row('Daily goal','Reading and listening time.',select([...new Set([15,30,45,60,90,120,current])].sort((a,b)=>a-b).map(n=>[n,n+' min']),current,n=>store('goal',{minutes:n}))))
 },1);
 const saved=resource(()=>api('/saved',{action:'get'},{timeout:SHORT}));
 saved.show(yearRow,(data,node)=>{
  const number=el('input',{type:'number',min:0,max:1000,step:1,value:data.yearGoal||0});
  number.onchange=async()=>{
   const books=Math.min(1000,Math.max(0,Math.round(Number(number.value)||0)));number.value=books;
   try{await api('/saved',{action:'goal',books},{timeout:SHORT});data.yearGoal=books;flash('✓ Saved')}
   catch(error){flash('Not saved: '+error.message,'bad');number.value=data.yearGoal||0}
  };
  node.replaceChildren(row('Yearly goal','Finished titles per year. 0 means no goal.',el('div',{class:'numberBox'},number,el('span',{text:'titles'}))))
 },1);

 const home=card('Overview sections','Which sections the start of the web app shows, and in which order.');
 prefs.show(home.panel,(data,node)=>{
  const current=value('home',{}),all=Object.keys(HOME),hidden=Array.isArray(current.hidden)?current.hidden.filter(k=>k in HOME):[];
  const order=[...new Set([...(Array.isArray(current.order)?current.order:[]),...all].filter(k=>k in HOME))];
  let shown=order.filter(k=>!hidden.includes(k));
  node.replaceChildren(orderList(order.map(k=>[k,HOME[k]]),shown,next=>{
   store('home',{order:[...next,...order.filter(k=>!next.includes(k))],hidden:all.filter(k=>!next.includes(k))})
  }))
 },5);

 const library=card('Library view','How My Library is arranged.');library.panel.classList.add('rows');
 prefs.show(library.panel,(data,node)=>{
  const current={view:'grid',sort:'recent',group:'',...value('library',{})};
  const set=(field,next)=>{current[field]=next;store('library',{...current})};
  const choose=(label,field,options)=>row(label,'',select(options,current[field],v=>set(field,v)));
  node.replaceChildren(choose('Layout','view',[['grid','Grid'],['list','List'],['shelves','Shelves']]),
   choose('Sort by','sort',[['recent','Recently opened'],['added','Recently added'],['title','Title'],['author','Author'],['progress','Progress']]),
   choose('Group by','group',[['','No grouping'],['author','Author'],['series','Series'],['genres','Genres']]))
 },3);

 const appearance=rows('Appearance','Saved in this browser. The web app opened here uses it.',
  pick('Theme','theme',[['ambient','Ambient'],['graphite','Graphite'],['black','Black'],['midnight','Midnight'],['forest','Forest'],['plum','Plum']]),
  pick('Accent colour','accent',[['','Automatic'],['#f7bd83','Peach'],['#ffd365','Gold'],['#94dfce','Mint'],['#8ab8ff','Blue'],['#c6a4ff','Lilac'],['#ff9bb3','Rose'],['#ff8f70','Coral'],['#a8e06c','Lime'],
    ...(local('accent')&&!['#f7bd83','#ffd365','#94dfce','#8ab8ff','#c6a4ff','#ff9bb3','#ff8f70','#a8e06c'].includes(local('accent'))?[[local('accent'),'Own colour']]:[])],'Automatic follows the cover in front.'),
  pick('Player design','player',[['classic','Classic'],['spotify','Streaming'],['vinyl','Vinyl'],['cd','Compact disc'],['cassette','Cassette'],['minimal','Minimal']]),
  pick('Moving background','backdrop',[['off','Off'],['stars','Stars'],['aurora','Aurora'],['bubbles','Bubbles']]),
  pick('Show the background','backdropWhere',[['overview','On Overview'],['everywhere','Everywhere']]),
  pick('Animations','motion',[['full','Full'],['reduced','Reduced']]),
  pick('Cover size','covers',[['small','Small'],['medium','Medium'],['large','Large']]),
  flag('Short titles','shortTitles'),
  pick('Start page','start',pairs('Overview','My Library','Discovery','Statistics')),
  pick('Discovery starts with','discoveryKind',[['all','For you'],['audio','Audiobooks'],['ebook','Books'],['comic','Comics'],['manga','Manga']]),
  flag('Hide titles in my library','hideOwned','In Discovery.'));
 const listening=rows('Listening','Saved in this browser.',
  pick('Skip buttons','skip',['10','15','30','45'].map(n=>[n,n+' sec'])),
  pick('Playback speed','speed',['0.8','1','1.15','1.25','1.5','1.75','2'].map(n=>[n,n+'×'])),
  pick('Rewind after a pause','rewind',[['0','Off'],['5','5 sec'],['10','10 sec'],['30','30 sec']],'When you resume after 30 seconds or more.'),
  flag('Skip silence','skipSilence'),flag('Look up chapters online','onlineChapters'),
  pick('Default sleep timer','sleep',[['0','Off'],...['15','30','45','60'].map(n=>[n,n+' min'])],'Starts with playback between 22:00 and 05:00.'));
 const languages=[['','All languages'],...Object.entries(SOURCE_LANGUAGES)];
 const source=(label,key,hint)=>row(label,hint,select(key==='sourceLanguageFallback'?[['','None'],...languages.slice(1)]:languages,localStorage.getItem(key)||'',v=>{keep(key,v);flash('✓ Saved in this browser')}));
 const screen=rows('Reading screen and sources','Saved in this browser.',
  pick('Around the page','readerSurround',[['dark','Dark'],['paper','Page colour']]),
  pick('Default text size','textSize',[['small','Small'],['medium','Medium'],['large','Large']]),
  flag('Keep the screen on while reading','awake'),
  row('Choose a source every time','Off starts the first matching source.',toggle(!local('autoPickSource'),on=>setLocal('autoPickSource',!on))),
  source('Source language','sourceLanguage','Preselected when you choose a source.'),
  source('Fallback source language','sourceLanguageFallback','Used when the first language finds nothing.'));
 page.append(reader,goals,home,library,appearance,listening,screen,pager('playback'),note)
}

// ---- Server ----
function serverPage(page,stale){
 const state=serverState(),engine=resource(()=>api('/admin/engine',{},{timeout:SHORT}));
 const status=card('Status','The machine this server runs on.'),downloads=card('Downloads','Where titles are downloaded, and by what.'),
  abs=card('Audiobookshelf','Optional. The library there is updated after each download.'),
  streamCard=card('Streaming engine','Read-ahead, cache and how indexers see this server.'),mounts=card('Container paths','Change volume mappings in your Compose file.');
 downloads.panel.classList.add('rows');abs.panel.classList.add('rows');
 const note=message(),save=el('button',{class:'btn primary',text:'Save downloads & Audiobookshelf',disabled:true});
 const form=el('form',{class:'stack'},downloads,abs,el('div',{class:'formEnd'},note,save));
 let values;
 form.onsubmit=e=>{
  e.preventDefault();if(!values)return;
  run(save,note,'Checking …',async()=>{
   await api('/server',{action:'save',...values()});await state.reload();say(note,'✓ Saved','good')
  })
 };
 const size=n=>n>=1e12?(n/1e12).toFixed(2)+' TB':(n/1e9).toFixed(1)+' GB';
 state.show(status.panel,(data,node)=>{
  const s=data.status;
  if(!s)return node.replaceChildren(el('p',{class:'empty',text:'No status available.'}));
  const meter=(label,text,share)=>el('div',{class:'stat'},el('small',{text:label}),el('strong',{text}),share!=null?el('progress',{max:1,value:share,'aria-label':label}):null);
  node.replaceChildren(el('div',{class:'stats'},
   s.disks.map(d=>meter('Storage · '+d.name,size(d.free)+' free of '+size(d.total),d.total?d.used/d.total:0)),
   s.memory?meter('Memory',size(s.memory.used)+' of '+size(s.memory.total),s.memory.used/s.memory.total):null,
   s.load!=null?meter('Processor',s.load+' load on '+s.cpus+' cores',Math.min(1,s.load/s.cpus)):null,
   s.uptime?meter('Running for',Math.floor(s.uptime/86400)+' d '+Math.floor(s.uptime%86400/3600)+' h'):null))
 },3);
 let fields;
 const secretLabel=(set)=>set?'A key is saved. Leave empty to keep it.':'';
 state.show(downloads.panel,(data,node)=>{
  const s=data.settings;
  const downloader=select([['builtin','Built in'],['sabnzbd','SABnzbd']],s.downloader,()=>show());
  const folder=el('input',{type:'text',value:s.download_dir,required:true});
  const sabUrl=el('input',{type:'url',value:s.sab_url||''}),sabKey=el('input',{type:'password',autocomplete:'new-password'});
  const sabRows=el('div',{class:'rows'},row('SABnzbd address','',sabUrl),row('SABnzbd API key',secretLabel(s.sab_key_set),sabKey));
  const show=()=>{sabRows.hidden=downloader.selectedIndex!==1};show();
  node.replaceChildren(row('Downloader','Built in uses your Usenet server from Services.',downloader),row('Download folder','A folder inside the container.',folder),sabRows);
  fields={...fields,download:()=>({downloader:['builtin','sabnzbd'][downloader.selectedIndex],download_dir:folder.value,sab_url:sabUrl.value,sab_key:sabKey.value})}
 },3);
 state.show(abs.panel,(data,node)=>{
  const s=data.settings;
  const url=el('input',{type:'url',value:s.abs_url||''}),key=el('input',{type:'password',autocomplete:'new-password'}),library=el('input',{type:'text',value:s.abs_library||''});
  node.replaceChildren(row('Address','Empty means it is not used.',url),row('API key',secretLabel(s.abs_key_set),key),row('Library ID','Empty takes the first book library.',library));
  values=()=>({...fields.download(),abs_url:url.value,abs_key:key.value,abs_library:library.value});save.disabled=false
 },3);
 const engineNote=message();
 let engineBody;
 engine.show(streamCard.panel,(data,node)=>{
  const cache=el('input',{type:'number',min:16,max:512,required:true,value:Math.round(data.engine.limit/1048576)});
  const ahead=el('input',{type:'number',min:0,max:8,required:true,value:data.engine.ahead});
  const agent=el('input',{type:'text',maxLength:200,defaultValue:data.userAgent||'',placeholder:'AIOBooks/1.1'});
  const apply=el('button',{class:'btn primary',text:'Apply'});
  engineBody=el('form',{},el('div',{class:'rows'},
   row('Memory cache','16 to 512 MiB of Usenet articles kept in memory.',el('div',{class:'numberBox'},cache,el('span',{text:'MiB'}))),
   row('Read ahead','Articles fetched ahead of the player, 0 to 8.',el('div',{class:'numberBox'},ahead,el('span',{text:'articles'}))),
   row('Indexer User-Agent','Sent to your indexers.',agent)),
   el('div',{class:'formEnd'},engineNote,apply));
  engineBody.onsubmit=e=>{e.preventDefault();run(apply,engineNote,'Applying …',async()=>{
   // The field shows the effective User-Agent, also a default: only a change is stored.
   const userAgent=agent.value===agent.defaultValue?undefined:agent.value.trim();
   await api('/admin/engine',{cacheMB:cache.valueAsNumber,ahead:ahead.valueAsNumber,userAgent},{timeout:SHORT});agent.defaultValue=agent.value;say(engineNote,'✓ Applied','good')})};
  node.replaceChildren(engineBody)
 },3);
 streamCard.panel.classList.add('flush');mounts.panel.classList.add('rows');
 engine.show(mounts.panel,(data,node)=>node.replaceChildren(...data.mounts.map(m=>row(m.path,'',el('span',{class:'tag '+(m.writable?'good':'warn'),text:m.writable?'Writable':'Missing or read-only'})))),3);
 page.append(status,form,streamCard,mounts,pager('server'))
}

// ---- Profiles and apps ----
async function copy(text){
 try{await navigator.clipboard.writeText(text);return true}
 catch{
  // Plain HTTP at home has no clipboard API.
  const area=el('textarea',{value:text,readOnly:true});area.style.cssText='position:fixed;opacity:0';
  document.body.append(area);area.select();
  let done=false;try{done=document.execCommand('copy')}catch{}
  area.remove();return done
 }
}
function copyRow(label,value,{secret,extra=[]}={}){
 const shown=el('code',{text:secret?'•••••-•••••-•••••-•••••':value});
 const b=el('button',{type:'button',class:'btn tiny',text:'Copy','aria-label':'Copy '+label,onclick:async()=>{
  const done=await copy(value);
  if(!done){shown.textContent=value;getSelection().selectAllChildren(shown)}
  b.textContent=done?'Copied':'Selected';setTimeout(()=>b.textContent='Copy',2000)}});
 const controls=[];
 if(secret){
  const show=el('button',{type:'button',class:'btn tiny',text:'Show','aria-label':'Show '+label,'aria-pressed':'false',onclick:()=>{
   const on=show.textContent==='Show';shown.textContent=on?value:'•••••-•••••-•••••-•••••';
   show.textContent=on?'Hide':'Show';show.setAttribute('aria-pressed',on);show.setAttribute('aria-label',(on?'Hide ':'Show ')+label)}});
  controls.push(show)
 }
 return el('div',{class:'copy'},el('span',{text:label}),el('div',{},shown,...controls,b,...extra))
}

function profiles(page,stale){
 let portal,server;
 const cards=el('div',{class:'cards'}),pending=el('div'),apps=el('div'),adding=el('div'),serverProblem=el('div');
 const portalState=resource(()=>api('/portal',{action:'load'},{timeout:SHORT}));
 const serverRows=me.host?serverState():null;
 const reload=()=>Promise.all([portalState.reload(),serverRows?.reload()]);
 const change=(control,note,body,done)=>run(control,note,'Saving …',async()=>{
  await api('/server',body,{timeout:SHORT});await reload();done?.()});
 function reloadProfile(){
  history.replaceState(null,'','/#overview');
  location.reload()
 }
 async function open(profile,control,note){
  if(profile.me){location.hash='#review';return}
  if(Object.values(drafts).some(d=>d.pending||isDirty(d)))return say(note,'Save or discard changes before switching profiles.','bad');
  await run(control,note,'Switching …',async()=>{
   if(profile.signedIn&&me.host){
    try{await api('/switch',{username:profile.name});return reloadProfile()}catch(error){if(error.status!==409)throw error}
   }
   say(note);askPassword(profile)
  })
 }
 function askPassword(profile){
  const box=$('passwordBox');
  $('passwordTitle').textContent='Open as '+profile.name;
  $('passwordHint').textContent='Enter the account password of this profile.'+(me.host&&!profile.admin?' This browser then signs out of your admin profile.':'');
  $('passwordInput').value='';say($('passwordMsg'),'','bad');
  $('passwordForm').onsubmit=e=>{e.preventDefault();run(e.target,$('passwordMsg'),'Signing in …',async()=>{
   await api('/Users/AuthenticateByName?aio=1',{Username:profile.name,Pw:$('passwordInput').value});reloadProfile()})};
  box.showModal();$('passwordInput').focus()
 }

 function profileCard(profile){
  const note=message(),links=portal.links,host=me.host&&server;
  const openButton=btn(profile.me?'Review & launch':'Switch profile',()=>open(profile,openButton,note),'primary');
  const rows=[copyRow('Jellyfin server URL',links.jellyfin),copyRow('OPDS URL',links.opds),copyRow('Web app URL',links.web),copyRow('Username',profile.name)];
  if(profile.appPassword){
   const rotate=el('button',{type:'button',class:'btn tiny',text:'New','aria-label':'New app password for '+profile.name,title:'Create a new app password',onclick:async()=>{
    if(!await ask('New app password?','Jellyfin clients and OPDS readers of “'+profile.name+'” are signed out and need the new password.','Create new'))return;
    run(rotate,note,'Creating …',async()=>{portal=await api('/portal',{action:'rotate',name:profile.name});if(!stale())paint()})}});
   rows.push(copyRow('App password',profile.appPassword,{secret:true,extra:[rotate]}))
  }else rows.push(el('p',{class:'muted small',text:'The app password is visible to this profile and the owner only.'}));
  const footer=[openButton];
  // The first account keeps the connections; it can neither be removed nor unshared.
  if(host&&!profile.host){
   const share=el('input',{type:'checkbox',checked:!!profile.shared,onchange:()=>change(null,note,{action:'share',username:profile.name,share:share.checked})});
   footer.unshift(el('label',{class:'switch small'},share,el('span',{text:'May use the host connections'})));
   if(!profile.me){
    const remove=btn('Remove',async()=>{
     if(!await ask('Remove profile?','“'+profile.name+'” can no longer sign in. This cannot be undone.','Remove profile'))return;
     change(remove,note,{action:'removeuser',username:profile.name})},'ghost danger');
    footer.push(remove)
   }
  }
  return el('article',{class:'card profile'},
   el('header',{},el('span',{class:'badge','aria-hidden':'true',text:profile.name.slice(0,1)}),el('h2',{text:profile.name}),
    profile.me?el('span',{class:'tag good',text:'You'}):null,
    profile.host?el('span',{class:'tag warn',text:'Host'}):profile.admin?el('span',{class:'tag warn',text:'Admin'}):null),
   el('div',{class:'copies'},...rows),note,el('footer',{},...footer))
 }

 function addForm(){
  const note=message(),name=input('Username',{required:true,maxLength:64}),pass=input('Password',{type:'password',autocomplete:'new-password',required:true,minLength:8,maxLength:200});
  const share=el('input',{type:'checkbox',checked:true,defaultChecked:true});
  const form=el('form',{class:'stack'},el('div',{class:'fields'},name.row,pass.row),el('label',{class:'switch small'},share,el('span',{text:'May use the host connections'})),
   el('div',{class:'actions'},el('button',{class:'btn primary',text:'Add profile'})),note);
  form.onsubmit=e=>{e.preventDefault();const username=name.field.value;
   run(form,note,'Adding …',async()=>{await api('/server',{action:'adduser',username,password:pass.field.value,share:share.checked});form.reset();await reload();say(note,'✓ Added '+username+'.','good')})};
  return card('Add a profile','Every profile has its own library, progress and sign-in.',form)
 }

 function paint(){
  if(!portal)return;
  // /portal carries the passwords, /server the sharing and role of every profile.
  const byName=new Map((server?.profiles||[]).map(p=>[p.name,{...p,me:p.name===server.me,signedIn:!!me.profiles?.find(x=>x.name===p.name)?.signedIn}]));
  for(const p of portal.profiles)byName.set(p.name,{...byName.get(p.name),...p});
  cards.replaceChildren(...[...byName.values()].sort((a,b)=>b.me-a.me||b.host-a.host||a.name.localeCompare(b.name)).map(profileCard));
  const waiting=server?.pending||[];
  pending.replaceChildren(waiting.length?card('Waiting for approval','',el('ul',{class:'items'},waiting.map(p=>{
   const note=message(),decide=(action,label,kind)=>{const b=btn(label,()=>change(b,note,{action,username:p.name}),'tiny '+kind);return b};
   return el('li',{class:'item'},el('div',{class:'info'},el('strong',{text:p.name}),el('small',{text:'Requested '+new Date(p.requestedAt*1000).toLocaleDateString('en',{dateStyle:'medium'})})),
    decide('approve','Approve','primary'),decide('reject','Reject','danger'),note)
  }))):'')
 }
 const howto=()=>card('Connect your apps','',
  el('details',{class:'tips',open:true},el('summary',{text:'Jellyfin clients'}),el('ol',{},[
   ['Add a server and enter the ',strong('Jellyfin server URL'),'.'],
   ['Sign in with the profile’s ',strong('username'),' and ',strong('app password'),'.'],
   'AIOBooks offers part of the Jellyfin API: browsing, artwork, audio, book files and progress. Apps that rely on Jellyfin’s web interface do not work.'].map(x=>el('li',{},...[x].flat())))),
  tips('OPDS readers (KOReader, Thorium, Moon+ …)',[
   ['KOReader: open the file browser menu → OPDS catalog → + and enter the ',strong('OPDS URL'),'.'],
   ['Thorium: Catalogs → add an OPDS feed with the ',strong('OPDS URL'),'.'],
   ['When asked, sign in with ',strong('username'),' and ',strong('app password'),'.']],true),
  tips('AIOBooks apps for iOS, Android and TV',[
   ['Enter the address of this server, ',code(portal.links.jellyfin),'.'],
   ['Sign in with your normal ',strong('account password'),'. The app password is only for Jellyfin clients and OPDS readers.']],true));
 const loading=el('div',{class:'stack'});
 let built=false;
 portalState.show(loading,data=>{
  portal=data;paint();
  if(!built){built=true;apps.replaceChildren(howto())}
  loading.replaceChildren(cards)
 },4);
 serverRows?.show(serverProblem,data=>{
  server=data;serverProblem.replaceChildren();
  if(!adding.firstChild)adding.replaceChildren(addForm());
  paint()
 },2);
 page.append(pending,serverProblem,loading,adding,apps,configuration(stale),pager('profiles'))
}

// Preferences only: the server never puts keys or passwords into the file.
function configuration(stale){
 const note=message();
 const file=el('input',{type:'file',accept:'application/json,.json',hidden:true});
 const exportButton=btn('Export',()=>run(exportButton,note,'Preparing …',async()=>{
  const data=await api('/config',{action:'export'},{timeout:SHORT});
  const a=el('a',{href:URL.createObjectURL(new Blob([JSON.stringify(data,null,2)],{type:'application/json'})),download:'aiobooks-config.json'});
  document.body.append(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(a.href),1000);
  say(note,'✓ Configuration exported','good')
 }));
 const importButton=btn('Import',()=>file.click());
 file.onchange=async()=>{
  const chosen=file.files[0];file.value='';if(!chosen)return;
  let config;
  try{if(chosen.size>1e6)throw 0;config=JSON.parse(await chosen.text());if(!config||typeof config!=='object')throw 0}
  catch{return say(note,'This is not an AIOBooks configuration file.','bad')}
  if(!await ask('Import configuration?','Filters, sorting and metadata preferences of this profile are overwritten by the file.','Import'))return;
  run(importButton,note,'Importing …',async()=>{await api('/config',{action:'import',config},{timeout:SHORT});forgetDrafts();say(note,'✓ Configuration imported','good')})
 };
 const resetButton=btn('Reset',async()=>{
  if(!await ask('Reset configuration?','Filters, sorting and metadata preferences of this profile return to their defaults. Connections and accounts stay.','Reset'))return;
  run(resetButton,note,'Resetting …',async()=>{await api('/config',{action:'reset'},{timeout:SHORT});forgetDrafts();say(note,'✓ Configuration reset','good')})
 },'danger');
 const box=card('Configuration','Filters, sorting and metadata of this profile. No keys or passwords are included.',
  row('Export','Download your preferences as a file.',exportButton),row('Import','Restore them from such a file.',importButton),
  row('Reset','Back to the defaults.',resetButton),note,file);
 box.panel.classList.add('rows');return box
}

const VIEWS={overview,templates,services,sources,
 providers:schemaPage('providers','/metadata-settings',providerField),
 catalogs:schemaPage('catalogs','/metadata-settings',f=>f.type==='catalogs'),
 filters:schemaPage('filters','/release-settings',f=>f.group!=='Sorting'),
 sorting:schemaPage('sorting','/release-settings',f=>f.group==='Sorting'),
 metadata:schemaPage('metadata','/metadata-settings',f=>metadataPage(f)==='metadata'),
 playback,server:serverPage,profiles,review:(page,stale)=>overview(page,stale,true)};

addEventListener('focus',async()=>{
 if(!me)return;
 // Another tab may have switched the profile.
 try{const d=await api('/session',{},{timeout:SHORT});if(me&&d.profileKey!==me.profileKey)boot()}catch{}
});
boot()
})();
