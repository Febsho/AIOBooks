// The start page: sign in, connect, tune metadata, hand out the sign-in details of each profile.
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
 node.append(...children.flat().filter(x=>x!=null&&x!==false));
 return node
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

async function api(path,data={}){
 let response;
 try{response=await fetch(path,{method:'POST',credentials:'same-origin',headers:{'Content-Type':'application/json'},body:JSON.stringify(data)})}
 catch{throw Object.assign(new Error('The server cannot be reached.'),{status:0})}
 let body={};
 try{body=await response.json()}catch{}
 if(!response.ok){
  const error=Object.assign(new Error(body.error||'Request failed (HTTP '+response.status+').'),{status:response.status,setup:body.setup});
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

try{
 const accent=JSON.parse(localStorage.getItem('aio.prefs'))?.accent;
 if(/^#[0-9a-f]{6}$/i.test(accent))document.documentElement.style.setProperty('--accent',accent)
}catch{}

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
  if(firstRun)history.replaceState(null,'','#connections');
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
  const session=await api('/session');
  me=session;
  $('boot').hidden=true;$('welcome').hidden=true;$('portal').hidden=false;
  $('whoName').textContent=session.username;$('whoBadge').textContent=(session.username||'?').slice(0,1);
  route()
 }catch(error){
  if(error.status===401)return showWelcome(!!error.setup);
  $('portal').hidden=true;$('welcome').hidden=true;$('boot').hidden=false;
  $('boot').replaceChildren(error.message+' ',btn('Try again',()=>boot(),'tiny'))
 }
}

// ---- Pages ----
let revision=0;
const PAGES={overview,connections,metadata,profiles};
const currentPage=()=>Object.hasOwn(PAGES,location.hash.slice(1))?location.hash.slice(1):'overview';
function route(){
 if(!me)return;
 const name=currentPage(),mine=++revision;
 for(const a of $('steps').querySelectorAll('a[href^="#"]'))a.getAttribute('href')==='#'+name?a.setAttribute('aria-current','page'):a.removeAttribute('aria-current');
 const view=$('view');view.replaceChildren(el('p',{class:'muted',role:'status',text:'Loading …'}));
 const stale=()=>mine!==revision||!me;
 PAGES[name](view,stale).catch(error=>{
  if(stale())return;
  view.replaceChildren(el('div',{class:'alert',role:'alert'},error.message+' ',btn('Try again',route,'tiny')))
 })
}
addEventListener('hashchange',()=>{if(!me)return;route();scrollTo(0,0);$('view').focus({preventScroll:true})});
const head=(title,text)=>el('div',{class:'pageHead'},el('h1',{text:title}),el('p',{text}));
const pager=(back,next)=>el('div',{class:'next'},back?el('a',{class:'btn ghost',href:'#'+back[0],text:'← '+back[1]}):null,
 next?el('a',{class:'btn primary',href:next[0].startsWith('/')?next[0]:'#'+next[0],text:next[1]+' →'}):null);

// ---- Overview ----
async function overview(view,stale){
 const [conn,comics,server]=await Promise.all([api('/connections'),api('/sources',{action:'list'}),me.host?api('/server'):null]);
 if(stale())return;
 const usenet=conn.active.length,indexers=conn.builtins.length+conn.sources.length,sources=comics.entries.length;
 const check=(state,title,text,href,action)=>el('li',{class:'check '+state},
  el('span',{class:'mark','aria-hidden':'true',text:state==='done'?'✓':state==='info'?'i':'!'}),
  el('div',{},el('strong',{text:title}),el('small',{text})),
  el('a',{class:'btn tiny',href,text:action,'aria-label':action+': '+title}));
 const count=(n,word)=>n+' '+word+(n===1?'':'s');
 const download=usenet?count(usenet,'Usenet server')+(conn.custom?' and TorBox':''):conn.custom?'TorBox is connected':'Add a Usenet server or TorBox';
 const ready=(usenet||conn.custom)&&indexers;
 view.replaceChildren(
  head('Hello, '+me.username,ready?'Your server is ready to search, stream and download.':'A few things are still missing before you can search and download.'),
  ...conn.warnings.map(text=>el('p',{class:'alert',text})),
  el('ul',{class:'checks'},
   check(usenet||conn.custom?'done':'todo','Download source',download,'#connections',usenet||conn.custom?'Manage':'Add'),
   check(indexers?'done':'todo','Indexers',indexers?count(indexers,'indexer connection'):'Add an indexer, Prowlarr or NZBHydra2 to find releases','#connections',indexers?'Manage':'Add'),
   check(sources?'done':'todo','Comic and manga sources',sources?count(sources,'source'):'Optional: needed for manga chapters, for example MangaDex','#connections',sources?'Manage':'Add'),
   check('info','Metadata preferences','Languages and formats for books, audiobooks, comics and manga','#metadata','Review'),
   check('info','Profiles and apps',server?count(server.profiles.length,'profile')+(server.pendingCount?' · '+count(server.pendingCount,'request')+' waiting':''):'Sign-in details for Jellyfin clients and OPDS readers','#profiles','Open')),
  !conn.host&&conn.shared?el('p',{class:'muted small',text:'The host shares their connections with you. You can add your own as well.'}):'',
  el('div',{class:'actions'},el('a',{class:'btn primary',href:'/app',text:'Open web app'}),ready?null:el('a',{class:'btn',href:'#connections',text:'Set up connections'})));
}

// ---- Connections ----
const KINDS={indexer:'Newznab',prowlarr:'Prowlarr',hydra:'NZBHydra2'};
async function connections(view,stale){
 let config=await api('/connections');
 if(stale())return;
 const card=(title,text,...children)=>el('section',{class:'card stack'},el('div',{},el('h2',{text:title}),text?el('p',{class:'muted small',text}):null),...children);
 const notes=el('div',{class:'stack'}),usenet=el('ul',{class:'items'}),indexers=el('ul',{class:'items'}),torbox=el('ul',{class:'items'});
 const reload=async()=>{config=await api('/connections');if(!stale())paint()};

 function item(entry,label,sub,{test,edit,remove}={}){
  const note=message();
  const row=el('li',{class:'item'},el('span',{class:'badge','aria-hidden':'true',text:label.slice(0,1)}),
   el('div',{class:'info'},el('strong',{text:label}),el('small',{text:sub})));
  if(test){const b=btn('Test',()=>run(b,note,'Testing …',async()=>{await api('/connections',{...entry,action:'test'});say(note,'✓ Connected','good')}),'tiny');row.append(b)}
  if(edit)row.append(btn('Edit',edit,'tiny'));
  if(remove){const b=btn(remove.label||'Remove',async()=>{
    if(!await ask(remove.title,'“'+label+'” '+remove.text,remove.label||'Remove'))return;
    run(b,note,'Removing …',async()=>{await api('/connections',remove.body);await reload()})},'tiny danger');row.append(b)}
  row.append(note);
  return row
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
 const servers=serverForm(),indexer=indexerForm();

 function paint(){
  notes.replaceChildren(...config.warnings.map(text=>el('p',{class:'alert',text})));
  let own=0;
  usenet.replaceChildren(...config.active.map(s=>{
   if(s.shared)return item(s,s.name,'Shared by the host');
   const i=own++;
   return item({type:'server',id:s.name,host:s.host,port:s.port,username:s.username,priority:i,connections:s.connections},s.host||s.name,
    (i?'Backup '+i:'Primary')+' · TLS '+s.port+' · '+s.connections+' connections',
    {test:true,edit:()=>servers.edit(s,i),remove:{title:'Remove server?',text:'will be removed.',body:{action:'remove-server',id:s.name}}})
  }));
  empty(usenet,'No Usenet server yet.');
  const covered=new Set(config.sources.filter(s=>s.url).map(s=>new URL(s.url).hostname));
  indexers.replaceChildren(
   ...config.builtins.filter(b=>!covered.has(b.host)).map(b=>b.shared||!config.host?item(b,b.name,'Shared by the host'):
    item({type:'indexer',id:'prowlarr-'+b.id,name:b.name,url:b.url},b.name,'Built-in Prowlarr',{test:true})),
   ...config.sources.map(x=>x.shared?item(x,x.name,KINDS[x.type]+' · shared by the host'):
    item({type:x.type,id:x.id,name:x.name,url:x.url},x.name,KINDS[x.type]+' · '+new URL(x.url).host,
     {test:true,edit:()=>indexer.edit(x),remove:{title:'Remove indexer?',text:'will be removed.',body:{action:'remove',id:x.id}}})));
  empty(indexers,'No indexer yet.');
  torbox.replaceChildren(item({type:'torbox',id:'torbox'},'TorBox',config.custom?'Your key is saved':config.host?'No key of your own. A key set on the server is used if there is one.':config.shared?'No key of your own. TorBox needs your own key.':'Not set up',
   {test:config.custom||config.host,remove:config.custom?{title:'Remove your key?',text:'key will be removed.',body:{action:'reset'}}:null}));
  servers.slots()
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

 const comics=comicSources(stale);
 view.replaceChildren(
  head('Connections',config.host?'Where AIOBooks searches and downloads. Profiles you share with can use these too.':config.shared?'You can use the host’s connections and add your own. Your own come first.':'Add your own Usenet server and indexers.'),
  notes,quickAdd(),
  card('Usenet servers','Downloads and streams come from here.',usenet,
   tips('Setup tips',[
    ['Use the ',strong('TLS port, usually 563'),' (some providers also offer 443). Unencrypted port 119 does not work.'],
    'Username and password are those of your Usenet provider, not of your indexer.',
    ['Start with ',strong('8 to 20 connections'),' and never more than your plan allows. More does not help once your line is full.'],
    'Add a second provider as a backup: it is asked for articles the primary one is missing.',
    'The server must be reachable under a public address.']),
   servers.box),
  card('Indexers','They find the releases. One Prowlarr or NZBHydra2 can cover many at once.',indexers,
   tips('Setup tips',[
    ['A single ',strong('Newznab'),' indexer needs its API URL and your API key, found on the profile or API page of the indexer’s website. Pasting a link that contains ',code('apikey=…'),' is enough.'],
    [strong('Prowlarr'),': base URL plus the key from Settings → General. It also brings torrent indexers.'],
    [strong('NZBHydra2'),': base URL plus the key from Config → Main.'],
    ['Addresses start with ',code('https://'),'. For ',code('http://'),' or home network addresses, the server owner adds them to ',code('INDEXER_ORIGINS'),' and restarts.']]),
   indexer.box),
  card('TorBox','Optional cloud download service.',torbox,
   el('details',{},el('summary',{text:'Set a TorBox key'}),torboxForm()),
   el('p',{class:'muted small'},'Your key is under Settings on ',link('https://torbox.app/settings','torbox.app'),'.')),
  comics);
 paint()
}

// Comic and manga sources: MangaDex, Cubari, Aidoku source lists and OPDS catalogs.
function comicSources(stale){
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
   const d=await api('/sources',{action,...params});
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
 const card=el('section',{class:'card stack'},el('div',{},el('h2',{text:'Comics and manga'}),el('p',{class:'muted small',text:'Where chapters and pages come from.'})),list,form,
  tips('Setup tips',[
   [strong('MangaDex'),': one button, no account. A link to a single ',code('mangadex.org/title/…'),' adds just that series.'],
   [strong('Cubari'),': paste a ',code('cubari.moe/read/…'),' link or the address of a series JSON file.'],
   [strong('Aidoku'),': paste a source list link (',code('https://…/index.min.json'),' or ',code('aidoku://…'),') and pick a source. Extensions other than MangaDex and Cubari are installed by the host only.'],
   [strong('OPDS'),' (Komga ',code('/opds/v1.2/catalog'),', Kavita’s OPDS link, Calibre-Web ',code('/opds'),'): paste the link; you are asked for a sign-in if needed. A server at home must be listed in ',code('SOURCE_ORIGINS'),'.']]));
 manage('list');
 return card
}

// ---- Metadata ----
async function metadata(view,stale){
 let data=await api('/metadata-settings',{action:'load'});
 if(stale())return;
 let values=structuredClone(data.values),saved=JSON.stringify(values);
 const note=message();note.setAttribute('aria-live','polite');
 const save=btn('Save preferences',()=>run(save,note,'Saving …',async()=>{
  data=await api('/metadata-settings',{action:'save',values});
  if(stale())return;
  values=structuredClone(data.values);saved=JSON.stringify(values);paint();say(note,'✓ Saved','good');bar.classList.add('floating')}),'primary');
 const discard=btn('Discard',()=>{values=JSON.parse(saved);paint();say(note)},'ghost');
 const groups=el('div',{class:'stack'}),presets=el('div',{class:'presets'});
 const bar=el('div',{class:'saveBar'},note,el('div',{class:'actions'},discard,save));
 const changed=()=>{
  const dirty=JSON.stringify(values)!==saved;
  save.disabled=discard.disabled=!dirty;bar.classList.toggle('floating',dirty);say(note,dirty?'Unsaved changes':'All changes saved');
  data.presets.forEach((p,i)=>presets.children[i].setAttribute('aria-pressed',Object.entries(p.values).length>0&&Object.entries(p.values).every(([kind,fields])=>Object.entries(fields).every(([id,v])=>JSON.stringify(values[kind]?.[id])===JSON.stringify(v)))))
 };
 presets.replaceChildren(...data.presets.map(p=>el('button',{type:'button',class:'preset',onclick:()=>{
  for(const [kind,fields] of Object.entries(p.values))values[kind]={...values[kind],...structuredClone(fields)};
  paint();if(JSON.stringify(values)!==saved)say(note,'“'+p.label+'” applied. Save to keep it.')
 }},el('strong',{text:p.label}),el('small',{text:p.hint||''}))));

 function orderField(kind,field){
  const list=el('ul',{class:'order'}),labels=new Map(field.options.map(o=>[o.value,o.label]));
  function draw(focus){
   const chosen=(values[kind][field.id]||[]).filter(v=>labels.has(v));
   const rest=field.options.map(o=>o.value).filter(v=>!chosen.includes(v));
   const set=(next,focus)=>{values[kind][field.id]=next;draw(focus);changed()};
   const move=(i,by)=>{const next=[...chosen];[next[i],next[i+by]]=[next[i+by],next[i]];set(next,[next[i+by],by<0?'up':'down'])};
   list.replaceChildren(...[...chosen,...rest].map(value=>{
    const i=chosen.indexOf(value),on=i>=0,label=labels.get(value);
    const box=el('input',{type:'checkbox',checked:on,onchange:()=>set(on?chosen.filter(v=>v!==value):[...chosen,value],[value,'box'])});
    const arrow=(dir,by)=>el('button',{type:'button',class:'btn tiny',text:by<0?'↑':'↓',disabled:!on||i+by<0||i+by>=chosen.length,'aria-label':'Move '+label+' '+dir,title:'Move '+dir,onclick:()=>move(i,by)});
    const up=arrow('up',-1),down=arrow('down',1);
    const row=el('li',{class:on?'':'off'},el('span',{class:'rank','aria-hidden':'true',text:on?i+1:''}),el('label',{},box,el('span',{text:label})),up,down);
    if(focus?.[0]===value)queueMicrotask(()=>{const target={box,up,down}[focus[1]];(target.disabled?(focus[1]==='up'?down:up):target).focus()});
    return row
   }))
  }
  draw();
  return list
 }
 function fieldRow(kind,field){
  const hint=field.hint?el('p',{text:field.hint}):null;
  if(field.type==='toggle'){
   const box=el('input',{type:'checkbox',checked:!!values[kind][field.id],onchange:()=>{values[kind][field.id]=box.checked;changed()}});
   return el('div',{class:'field'},el('label',{class:'switch'},box,el('span',{text:field.label})),hint)
  }
  if(field.type==='order')return el('div',{class:'field'},el('div',{class:'label',text:field.label}),hint,orderField(kind,field),el('p',{text:'Unticked entries are not used.'}));
  if(field.type!=='select')return null;
  const select=el('select',{},field.options.map((o,i)=>el('option',{value:i,text:o.label})));
  select.selectedIndex=field.options.findIndex(o=>o.value===values[kind][field.id]);
  select.onchange=()=>{values[kind][field.id]=field.options[select.value].value;changed()};
  return el('div',{class:'field'},el('label',{class:'label'},field.label,select),hint)
 }
 function paint(){
  groups.replaceChildren(...data.schema.map(group=>{
   values[group.kind]||={};
   return el('section',{class:'card'},el('h2',{text:group.label}),...group.fields.map(f=>fieldRow(group.kind,f)))
  }));
  changed()
 }
 view.replaceChildren(
  head('Metadata','How titles are searched and which releases come first, for the profile '+me.username+'.'),
  data.presets.length?el('section',{class:'card stack'},el('h2',{text:'Presets'}),presets):'',
  groups,bar,
  pager(['connections','Connections'],['profiles','Profiles & apps']));
 paint();
 leaving=()=>JSON.stringify(values)!==saved&&!stale()
}
let leaving=()=>false;
addEventListener('beforeunload',e=>{if(leaving())e.preventDefault()});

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

async function profiles(view,stale){
 let portal,server,session;
 const load=async()=>[portal,server,session]=await Promise.all([api('/portal',{action:'load'}),me.host?api('/server'):null,api('/session')]);
 await load();
 if(stale())return;
 const reload=async()=>{await load();if(!stale())paint()};
 const change=(control,note,body,done)=>run(control,note,'Saving …',async()=>{
  server=await api('/server',body);await reload();done?.()});

 async function open(profile,control,note){
  if(profile.me)return location.assign('/app');
  await run(control,note,'Switching …',async()=>{
   if(profile.signedIn&&me.host){
    try{await api('/switch',{username:profile.name});return location.assign('/app')}catch(error){if(error.status!==409)throw error}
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
   await api('/Users/AuthenticateByName?aio=1',{Username:profile.name,Pw:$('passwordInput').value});location.assign('/app')})};
  box.showModal();$('passwordInput').focus()
 }

 function card(profile){
  const note=message(),links=portal.links,host=me.host&&server;
  const openButton=btn('Open web app',()=>open(profile,openButton,note),'primary');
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
  return el('section',{class:'card stack'},el('div',{},el('h2',{text:'Add a profile'}),el('p',{class:'muted small',text:'Every profile has its own library, progress and sign-in.'})),form)
 }

 const cards=el('div',{class:'cards'}),pending=el('section',{class:'card stack'});
 function paint(){
  // /portal carries the passwords, /server the sharing and role of every profile.
  const byName=new Map((server?.profiles||[]).map(p=>[p.name,{...p,me:p.name===server.me,signedIn:!!session.profiles.find(x=>x.name===p.name)?.signedIn}]));
  for(const p of portal.profiles)byName.set(p.name,{...byName.get(p.name),...p});
  cards.replaceChildren(...[...byName.values()].sort((a,b)=>b.me-a.me||b.host-a.host||a.name.localeCompare(b.name)).map(card));
  const waiting=server?.pending||[];
  pending.hidden=!waiting.length;
  pending.replaceChildren(el('h2',{text:'Waiting for approval'}),el('ul',{class:'items'},waiting.map(p=>{
   const note=message(),decide=(action,label,kind)=>{const b=btn(label,()=>change(b,note,{action,username:p.name}),'tiny '+kind);return b};
   return el('li',{class:'item'},el('div',{class:'info'},el('strong',{text:p.name}),el('small',{text:'Requested '+new Date(p.requestedAt*1000).toLocaleDateString('en',{dateStyle:'medium'})})),
    decide('approve','Approve','primary'),decide('reject','Reject','danger'),note)
  })))
 }
 const howto=el('section',{class:'card'},el('h2',{text:'Connect your apps'}),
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
 view.replaceChildren(
  head('Profiles & apps','Copy these details into your apps, or open the web app.'),
  pending,cards,me.host?addForm():'',howto,
  pager(['metadata','Metadata'],['/app','Open web app']));
 paint()
}

addEventListener('focus',async()=>{
 if(!me)return;
 // Another tab may have switched the profile.
 try{const d=await api('/session');if(me&&d.profileKey!==me.profileKey)boot()}catch{}
});
boot()
})();
