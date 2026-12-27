// Preferences of this device, and the reading trackers of the signed-in account.
(()=>{
const by=id=>document.getElementById(id);
const DEFAULTS={accent:'',theme:'ambient',themeChosen:false,motion:'full',start:'Overview',covers:'medium',shortTitles:true,player:'classic',backdrop:'off',backdropWhere:'overview',
 homeStats:true,homeGoal:true,homeRecent:true,homeWishlist:true,discoveryKind:'all',hideOwned:false,
 skip:'15',speed:'1',rewind:'0',turn:'flip',skipSilence:false,onlineChapters:true,sleep:'0',awake:true,textSize:'medium',readerSurround:'dark',
 autoPickSource:false};
const VALUES={theme:['ambient','graphite','black','midnight','forest','plum'],motion:['full','reduced'],
 start:['Overview','My Library','Discovery','Statistics'],covers:['small','medium','large'],
 discoveryKind:['all','audio','ebook','comic','manga'],
 player:['classic','spotify','vinyl','cd','cassette','minimal'],backdrop:['off','stars','aurora','bubbles'],backdropWhere:['overview','everywhere'],skip:['10','15','30','45'],
 speed:['0.8','1','1.15','1.25','1.5','1.75','2'],rewind:['0','5','10','30'],
 turn:['flip','fade','none'],sleep:['0','15','30','45','60'],textSize:['small','medium','large'],readerSurround:['dark','paper']};
let stored={};try{stored=JSON.parse(localStorage.getItem('aio.prefs'))||{}}catch{}
const prefs=window.prefs={...DEFAULTS};
for(const [key,fallback] of Object.entries(DEFAULTS)){
 const value=stored[key];
 if(VALUES[key]?.includes(value)||typeof fallback==='boolean'&&typeof value==='boolean'||
    key==='accent'&&typeof value==='string'&&/^#[0-9a-f]{6}$/i.test(value))prefs[key]=value
}
// Every setting was saved along with the old default, so a saved Graphite is not a choice.
if(!prefs.themeChosen&&prefs.theme==='graphite')prefs.theme='ambient';
const THEMES={ambient:['Ambient','#0e0e11'],graphite:['Graphite','#0e0e11'],black:['Black','#000000'],midnight:['Midnight','#0a0f1f'],forest:['Forest','#0a1411'],plum:['Plum','#150d18']};
const ACCENTS={'':'Automatic',"#f7bd83":'Peach','#ffd365':'Gold','#94dfce':'Mint','#8ab8ff':'Blue','#c6a4ff':'Lilac','#ff9bb3':'Rose','#ff8f70':'Coral','#a8e06c':'Lime'};
function apply(){
 const root=document.documentElement,theme=THEMES[prefs.theme]||THEMES.graphite;
 root.style.setProperty('--bg',theme[1]);
 document.querySelector('meta[name=theme-color]').content=theme[1];
 root.dataset.theme=prefs.theme;root.dataset.covers=prefs.covers;
 // Inline on body, so that it wins over the colour of the open category.
 if(/^#[0-9a-f]{6}$/i.test(prefs.accent))document.body.style.setProperty('--accent',prefs.accent);
 else{document.body.style.removeProperty('--accent');window.restoreAutomaticAccent?.()}
 root.classList.toggle('calm',prefs.motion==='reduced');
 root.dataset.player=prefs.player;
 window.applyPlayerPrefs?.();window.refreshAmbient?.();window.applyBackdrop?.()
}
function set(key,value){
 prefs[key]=value;
 if(key==='theme')prefs.themeChosen=true;
 try{localStorage.setItem('aio.prefs',JSON.stringify(prefs))}catch{}
 apply();
 if(['homeStats','homeGoal','homeRecent','homeWishlist'].includes(key))window.refreshDashboard?.();
 if(['shortTitles','hideOwned'].includes(key)&&!by('discovery').hidden)loadShelves();
 if(key==='discoveryKind'){showCategory(value);if(!by('discovery').hidden)loadShelves()}
}
window.setAppPref=set;
showCategory(prefs.discoveryKind);
apply();

const dialog=text('dialog','','prefs');dialog.id='prefsDialog';dialog.setAttribute('aria-label','Settings');document.body.append(dialog);
// A heading above one inset card with its rows, as in the Settings of the apps.
function group(title,...rows){
 const box=text('section','','prefGroup'),card=text('div','','insetGroup');
 card.append(...rows);box.append(text('h3',title,'groupTitle'),card);return box
}
const inside=box=>box.querySelector('.insetGroup');
function row(label,control,hint){
 const line=text(control.matches('input,select')?'label':'div','','prefRow groupRow'),name=text('span','','rowWords');
 name.append(text('span',label));if(hint)name.append(text('small',hint));
 line.append(name,control);return line
}
function choose(options,value,change){
 const select=text('select','','valuePicker');
 for(const [key,label] of options)select.add(new Option(label,key));
 select.value=value;select.onchange=()=>change(select.value);return select
}
// Two or three short choices are shown side by side.
function segmented(label,options,value,change){
 const box=text('div','','segments');box.setAttribute('role','group');box.setAttribute('aria-label',label);
 for(const [key,name] of options){
   const b=button(name,()=>{change(key);for(const other of box.children)other.setAttribute('aria-pressed',String(other===b))});
   b.setAttribute('aria-pressed',String(key===value));box.append(b)
 }
 return box
}
const sizes=[['small','Small'],['medium','Medium'],['large','Large']];
const flag=(label,key)=>row(label,Object.assign(text('input'),{type:'checkbox',checked:prefs[key],
 onchange:event=>set(key,event.target.checked)}));
const pref=(label,key,options,hint)=>row(label,(options.length<4?segmented.bind(null,label):choose)(options,prefs[key],v=>set(key,v)),hint);
function button(label,action,cls=''){const b=text('button',label,cls);b.type='button';b.onclick=action;return b}

const TICK='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg>';
function swatch(name,colour,cls=''){
 const b=text('button','',cls),dot=text('span','','dot');b.type='button';
 dot.innerHTML=TICK;if(colour)dot.style.background=colour;b.append(dot,text('span',name));return b
}
function appearance(){
 const themes=text('div','','swatches themes'),accents=text('div','','swatches accents');
 const mark=(root,on)=>{for(const option of root.children)option.setAttribute('aria-pressed',String(on(option)))};
 for(const [key,[name,color]] of Object.entries(THEMES)){
   const b=swatch(name,key==='ambient'?'linear-gradient(135deg,#815366,#303557,#38685d)':color);b.dataset.theme=key;
   b.onclick=()=>{set('theme',key);mark(themes,option=>option===b)};themes.append(b)
 }
 mark(themes,option=>option.dataset.theme===prefs.theme);
 for(const [color,name] of Object.entries(ACCENTS)){
   const b=swatch(name,color,color?'':'auto');b.dataset.color=color;
   b.onclick=()=>{set('accent',color);paintAccent()};accents.append(b)
 }
 const custom=text('label','','custom'),picker=text('input'),dot=text('span','','dot');
 picker.type='color';picker.setAttribute('aria-label','Own colour');dot.innerHTML=TICK;custom.append(dot,text('span','Own'),picker);accents.append(custom);
 function paintAccent(){
   const own=!!prefs.accent&&!(prefs.accent in ACCENTS);
   mark(accents,option=>option===custom?own:option.dataset.color===prefs.accent);
   custom.removeAttribute('aria-pressed');custom.classList.toggle('chosen',own);dot.style.background=own?prefs.accent:'';picker.value=prefs.accent||'#f7bd83'
 }
 picker.oninput=()=>{set('accent',picker.value);paintAccent()};paintAccent();
 return [group('Background',themes),group('Accent colour',accents,text('p','Automatic follows the cover in front on Overview, and the title you opened last.','prefLabel')),
   ...(window.lookSettings?.({pref,group,row,set,prefs})||[]),
   group('Display',pref('Cover size','covers',sizes),flag('Short titles','shortTitles'),
     pref('Animations','motion',[['full','Full'],['reduced','Reduced']]))]
}
function overview(){
 return [group('Overview',pref('Start page','start',[['Overview','Overview'],['My Library','My Library'],['Discovery','Discovery'],['Statistics','Statistics']]),
   row('Sections',button('Edit',libraryFeatures.editHome)))]
}
function discoveryPreferences(){
 const language=by('discoveryLanguage');
 return group('Discovery',pref('Start category','discoveryKind',[['all','For you'],...Object.entries(singular)]),
   row('Language',choose([...language.options].map(o=>[o.value,o.textContent]),language.value,value=>{
     language.value=value;language.onchange()
   })),flag('Hide titles in my library','hideOwned'))
}
function goals(saved){
 const current=profilePrefs.get('goal',{minutes:30}).minutes;
 const goal=choose([...new Set([15,30,45,60,90,120,current])].sort((a,b)=>a-b).map(n=>[String(n),n+' min']),String(current),
   value=>profilePrefs.set('goal',{minutes:Number(value)}));
 return [group('Daily goal',row('Reading and listening time',goal)),saved]
}
window.setSkipSilence=value=>set('skipSilence',value);
const listening=()=>[group('Playback',
 pref('Skip buttons','skip',[['10','10 sec'],['15','15 sec'],['30','30 sec'],['45','45 sec']]),
 pref('Playback speed','speed',[.8,1,1.15,1.25,1.5,1.75,2].map(n=>[String(n),n+'×'])),
 flag('Look up chapters online','onlineChapters'),
 pref('Rewind after a pause','rewind',[['0','Off'],['5','5 sec'],['10','10 sec'],['30','30 sec']],'When you resume after 30 seconds or more'),
 ...(window.AudioContext||window.webkitAudioContext?[flag('Skip silence','skipSilence')]:[])),
 group('Night',pref('Default sleep timer','sleep',[['0','Off'],...[15,30,45,60].map(n=>[String(n),n+' min'])],'Starts with playback between 22:00 and 05:00'))];
const reading=()=>group('Reader',pref('Page turn','turn',[['flip','Curl'],['fade','Fade'],['none','Instant']]),
 pref('Around the page','readerSurround',[['dark','Dark'],['paper','Page colour']]),
 ...('wakeLock' in navigator?[flag('Keep screen on while reading','awake')]:[]),pref('Default text size','textSize',sizes));
function storage(){
 const usage=text('p',quantity(previews.size,'cover preview')+' in memory','prefLabel');
 return group('Cover cache',usage,row('Clear cover cache',button('Clear',async()=>{
   if(!await ask('Clear cover cache?','Cached cover previews will be fetched again when needed.','Clear'))return;
   previews.clear();window.clearCoverPalettes?.();usage.textContent='Cover preview cache cleared.'
 })))
}
function reset(){
 return button('Reset',async()=>{
   if(!await ask('Reset settings to defaults?','This resets settings on this device. Your account, progress and history stay.','Reset'))return;
   for(const key of Object.keys(localStorage))if(key.startsWith('aio.goal.')||key.startsWith('aio.reader.'))localStorage.removeItem(key);
   for(const key of ['aio.prefs','aio.discoveryLanguage','aio.searchLanguage','sourceLanguage','sourceLanguageFallback'])localStorage.removeItem(key);
   location.reload()
 })
}

function backup(){
 const keys=()=>Object.keys(localStorage).filter(k=>k.startsWith('aio.')||k==='sourceLanguage'||k==='sourceLanguageFallback');
 const save=button('Export',()=>{
   const link=text('a'),data=Object.fromEntries(keys().map(k=>[k,localStorage.getItem(k)]));
   link.href=URL.createObjectURL(new Blob([JSON.stringify(data)],{type:'application/json'}));link.download='aiobooks-backup.json';link.click();
   setTimeout(()=>URL.revokeObjectURL(link.href),1000)
 });
 const file=text('input');file.type='file';file.accept='application/json,.json';file.hidden=true;
 file.onchange=async()=>{
   try{
     const data=Object.entries(JSON.parse(await file.files[0].text())).filter(([k,v])=>(k.startsWith('aio.')||k==='sourceLanguage'||k==='sourceLanguageFallback')&&typeof v==='string');
     if(!data.length)throw Error();
     if(!await ask('Import backup?','Progress, history and settings on this device are overwritten by the file.','Import'))return;
     for(const [k,v] of data)localStorage.setItem(k,v);location.reload()
   }catch{notify('This is not an AIOBooks backup.')}
 };
 const clear=button('Clear',async()=>{
   if(!await ask('Clear history?','Statistics and history are deleted on all your devices. Your reading positions stay.','Clear'))return;
   try{await window.clearHistory();location.reload()}catch(e){notify(e.message)}
 },'danger');
 return {save,restore:button('Import',()=>file.click()),file,clear}
}

// Trackers
let tracking=null,trackingUser='';
async function call(data){
 const user=by('user').textContent,result=await api('/tracking',data);
 if(user===by('user').textContent&&result.accounts){tracking=result;trackingUser=user;window.updateTrackerTabs?.(result.accounts)}
 return result
}
const SERVICES={
 anilist:{name:'AniList',what:'Manga and light novels'},
 hardcover:{name:'Hardcover',what:'Books, audiobooks and comics'}
};
function link(label,href){const a=text('a',label);a.href=href;a.target='_blank';a.rel='noopener';a.append(glyph('link'));return a}
function account(service){
 const {name,what}=SERVICES[service],card=text('div','','tracker '+service),head=text('div','','trackerHead');
 const who=tracking.accounts[service],title=text('span');title.append(text('strong',name),text('small',who!==undefined?'Connected as '+who:what));
 head.append(text('span',name[0],'avatar'),title);card.append(head);
 if(who!==undefined){
   head.append(button('Disconnect',async()=>{
     if(await ask('Disconnect '+name+'?','Progress is no longer sent. Your list on '+name+' stays as it is.','Disconnect')){await call({action:'disconnect',service});draw()}
   }));return card
 }
 const steps=text('ol'),form=text('form'),input=text('input'),message=text('p','','prefLabel');
 input.type='password';input.autocomplete='off';input.required=true;input.placeholder='Paste token';input.setAttribute('aria-label',name+' token');
 const step=(...parts)=>{const li=text('li');li.append(...parts);steps.append(li)};
 if(service==='anilist'){
   const id=text('input');id.inputMode='numeric';id.placeholder='Client ID';id.setAttribute('aria-label','AniList client ID');
   const get=link('Get your token','#');get.onclick=e=>{
     if(!/^\d+$/.test(id.value.trim())){e.preventDefault();message.textContent='Enter the client ID first.';return}
     get.href='https://anilist.co/api/v2/oauth/authorize?client_id='+id.value.trim()+'&response_type=token'
   };
   step(link('Create an API client','https://anilist.co/settings/developer'),' with the redirect URL https://anilist.co/api/v2/oauth/pin');
   step('Enter its ID: ',id);step(get,' and paste it below.')
 }else{
   step(link('Create an API key','https://hardcover.app/account/api/key/new?scope=read:me+read:me:content+read:catalog+read:library+write:library'),' with the preselected permissions.');
   step('Copy it and paste it below.')
 }
 const submit=text('button','Connect','primary');form.append(input,submit);
 form.onsubmit=async e=>{
   e.preventDefault();submit.disabled=true;message.textContent='Checking …';
   const token=input.value;
   try{await call({action:'connect',service,token});draw()}
   catch(err){message.textContent=err.message;submit.disabled=false}
 };
 card.append(steps,form,message);return card
}
// Choose the right entry by hand when the automatic match found none, or the wrong one.
function rematch(entry,service,holder){
 const form=text('form','','rematch'),input=text('input'),list=text('div');
 input.value=entry.title;input.setAttribute('aria-label','Search '+SERVICES[service].name);
 form.append(input,text('button','Search','primary'));holder.replaceChildren(form,list);
 form.onsubmit=async e=>{
   e.preventDefault();list.replaceChildren(text('p','Searching …','prefLabel'));
   try{
     const {found}=await call({action:'search',service,query:input.value});
     list.replaceChildren(...found.map(f=>{
       const b=button('',async()=>{await call({action:'link',service,item:entry.id,id:f.id,title:f.title});
         holder.replaceChildren(text('p','Saved. It applies the next time you read or listen.','prefLabel'))},'candidate');
       b.append(text('strong',f.title),text('small',f.detail));return b
     }));
     if(!found.length)list.append(text('p','Nothing found.','prefLabel'))
   }catch(err){list.replaceChildren(text('p',err.message,'prefLabel'))}
 };
 input.focus()
}
function trackedList(){
 const box=text('div','','tracked');
 for(const entry of tracking.log.slice(0,8)){
   for(const [service,result] of Object.entries(entry.services)){
     const item=text('div','','trackedItem'+(result.ok?'':' failed')),info=text('span'),holder=text('div');
     info.append(text('strong',entry.title),text('small',SERVICES[service].name+' · '+result.state+(result.match&&result.match!==entry.title?' · '+result.match:'')));
     item.append(info,button(result.ok?'Change':'Match',()=>rematch(entry,service,holder)),holder);box.append(item)
   }
 }
 return box
}
function trackers(){
 const box=group('Tracking',text('p','Your progress is sent while you read or listen. The token is stored on your server, for your account only.','prefLabel'));
 const content=text('div');inside(box).append(content);
 const fill=()=>{content.replaceChildren(account('anilist'),account('hardcover'));
   if(tracking.log.length)content.append(text('p','Recently tracked','prefLabel'),trackedList())};
 if(tracking&&trackingUser===by('user').textContent)fill();
 else content.append(text('p','Loading …','prefLabel'));
 return {box,load:()=>call({action:'status'}).then(fill).catch(e=>content.replaceChildren(text('p',e.message,'prefLabel')))}
}
// Audiobookshelf and BookOrbit share their positions with this app.
let syncing=null;
const SERVERS={
 audiobookshelf:{name:'Audiobookshelf',url:'http://audiobookshelf'},
 bookorbit:{name:'BookOrbit',url:'http://bookorbit-app:3000'}
};
function field(label,type,value=''){
 const input=text('input');input.type=type;input.value=value;input.placeholder=label;input.autocomplete=type==='password'?'new-password':'off';
 input.setAttribute('aria-label',label);return input
}
function server(service,redraw){
 const {name}=SERVERS[service],state=syncing.services[service],card=text('div','','tracker '+service);
 const head=text('div','','trackerHead'),title=text('span'),message=text('p','','prefLabel');
 let detail='Not connected';
 if(state.connected){
   const status=state.status;
   detail=state.signin?'Connected through your sign-in':'Connected'+(state.name?' as '+state.name:'');
   if(status&&!status.ok)message.textContent=status.error;
   else if(status)message.textContent=(status.matched===undefined?'':status.matched+' title'+(status.matched===1?'':'s')+' matched · ')+
     'last synced '+new Date(status.at).toLocaleTimeString([], {hour:'2-digit',minute:'2-digit'})
 }
 title.append(text('strong',name),text('small',detail));head.append(text('span',name[0],'avatar'),title);card.append(head);
 if(state.connected){
   head.append(button('Disconnect',async()=>{
     if(await ask('Disconnect '+name+'?','Positions are no longer exchanged. Nothing is deleted on either side.','Disconnect')){
       syncing=await api('/progress',{action:'disconnect',service});redraw()
     }
   }));card.append(message);return card
 }
 const form=text('form','','serverForm'),url=field('Server address','url',state.url),key=field('API key','password');
 form.append(url,key);
 let user,pass;
 if(service==='audiobookshelf'){
   user=field('or username','text');pass=field('and password','password');form.append(user,pass)
 }else if(syncing.serverKey){
   key.placeholder='API key (empty: use the server\'s key)'
 }
 const submit=text('button','Connect','primary');form.append(submit);
 form.onsubmit=async e=>{
   e.preventDefault();submit.disabled=true;message.textContent='Connecting and matching your library …';
   try{
     syncing=await api('/progress',{action:'connect',service,url:url.value,token:key.value,username:user?.value,password:pass?.value});redraw()
   }catch(err){message.textContent=err.message;submit.disabled=false}
 };
 card.append(form,message);return card
}
function servers(){
 const box=group('Sync',text('p','Reading and listening positions are the same on all your devices. Connect your servers to share them both ways; the newest position wins.','prefLabel'));
 const content=text('div');inside(box).append(content);
 const poll=()=>setTimeout(async()=>{
   if(!dialog.open||!content.isConnected)return;
   try{syncing=await api('/progress',{action:'status'})}catch{}
   if(syncing.syncing)poll();else fill()
 },3000);
 const fill=()=>{
   content.replaceChildren(...Object.keys(SERVERS).map(s=>server(s,fill)));
   if(Object.values(syncing.services).some(s=>s.connected)){
     const now=button('Sync now',async()=>{
       now.disabled=true;now.textContent='Syncing …';
       try{syncing=await api('/progress',{action:'syncnow'});fill()}catch(err){notify(err.message);fill()}
     });
     content.append(now);
     if(syncing.syncing){now.disabled=true;now.textContent='Syncing …';poll()}
   }
 };
 content.append(text('p','Loading …','prefLabel'));
 return {box,load:()=>api('/progress',{action:'status'}).then(result=>{syncing=result;fill()}).catch(e=>content.replaceChildren(text('p',e.message,'prefLabel')))}
}
// Downloader, folders, the optional Audiobookshelf server and user accounts.
let serverData=null;
const stacked=line=>{line.classList.add('stack');return line};
// A card for free content, with the same heading as the other groups.
function card(title,hint,...content){
 const box=group(title),body=inside(box);body.classList.add('groupBody');
 if(hint)body.append(text('p',hint,'prefLabel'));
 body.append(...content);return box
}
// Everyone's own picture stands where the first letter of the name stood.
function showAvatar(image){
 document.body.classList.toggle('hasAvatar',!!image);
 if(image)document.body.style.setProperty('--avatar','url(data:image/'+(image.startsWith('iVBOR')?'png':'jpeg')+';base64,'+image+')');
 else document.body.style.removeProperty('--avatar')
}
window.loadAvatar=()=>{showAvatar('');api('/profile/avatar',{}).then(d=>showAvatar(d.image)).catch(()=>{})};
function avatarForm(message){
 const box=text('div','','avatarRow'),preview=text('span','','avatarPreview'),pick=text('input'),choose=text('button','Choose picture','btn'),clear=text('button','Remove','btn');
 pick.type='file';pick.accept='image/*';pick.hidden=true;choose.type=clear.type='button';
 preview.textContent=(by('user').textContent||'').slice(0,1).toUpperCase();
 const send=async(body,done)=>{
   try{showAvatar((await api('/profile/avatar',body)).image);message.textContent=done}
   catch(error){message.textContent=error.message}
 };
 choose.onclick=()=>pick.click();clear.onclick=()=>send({action:'clear'},'Picture removed.');
 pick.onchange=async()=>{
   const file=pick.files[0];pick.value='';if(!file)return;
   try{
     const bitmap=await createImageBitmap(file),side=Math.min(bitmap.width,bitmap.height),canvas=document.createElement('canvas');
     canvas.width=canvas.height=192;
     canvas.getContext('2d').drawImage(bitmap,(bitmap.width-side)/2,(bitmap.height-side)/2,side,side,0,0,192,192);
     await send({action:'set',image:canvas.toDataURL('image/jpeg',.82).split(',')[1]},'Picture saved.')
   }catch{message.textContent='This picture could not be read.'}
 };
 box.append(preview,choose,clear,pick);return box
}
// Forms that are used rarely stay closed until asked for.
function fold(title,...content){
 const box=text('details','','fold'),body=text('div','','foldBody');
 body.append(...content);box.append(text('summary',title),body);return box
}
function serverSettings(){
 const box=text('div'),content=text('div','','serverPage');box.append(content);
 const fill=()=>{
   accountBadge(serverData.pendingCount);
   const message=text('p','','prefLabel');
   if(!serverData.host){
     content.replaceChildren(card('Your account','Your library, connections and progress are your own.',avatarForm(message),
       fold('Change username',renameForm(message,fill)),fold('Change password',passwordForm(message,fill)),message));return
   }
   const s=serverData.settings,form=text('form','','serverPage'),saved=text('p','','prefLabel');
   const downloader=choose([['builtin','Built in'],['sabnzbd','SABnzbd']],s.downloader,()=>show());
   const folder=field('Download folder','text',s.download_dir);
   const sabUrl=field('SABnzbd address','url',s.sab_url),sabKey=field(s.sab_key_set?'SABnzbd API key (saved)':'SABnzbd API key','password');
   const absUrl=field('Audiobookshelf address (empty: not used)','url',s.abs_url),absKey=field(s.abs_key_set?'API key (saved)':'Audiobookshelf API key','password');
   const absLib=field('Library ID (empty: first book library)','text',s.abs_library);
   const sab=text('div','','groupBody serverForm');sab.append(sabUrl,sabKey);
   const show=()=>{sab.hidden=downloader.value!=='sabnzbd'};show();
   const save=text('button','Save changes','btn primary');
   const downloads=group('Downloads',row('Downloader',downloader,'Built in needs your Usenet server under Connections'),
     stacked(row('Download folder',folder,'A folder inside the container')),sab);
   const abs=card('Audiobookshelf','Optional. The library there is updated after each download.',absUrl,absKey,absLib);
   abs.querySelector('.insetGroup').classList.add('serverForm');
   form.append(downloads,abs,save,saved);
   form.onsubmit=async e=>{
     e.preventDefault();save.disabled=true;saved.textContent='Checking …';
     try{serverData=await api('/server',{action:'save',downloader:downloader.value,download_dir:folder.value,sab_url:sabUrl.value,sab_key:sabKey.value,abs_url:absUrl.value,abs_key:absKey.value,abs_library:absLib.value});fill();notify('Server settings saved.')}
     catch(err){saved.textContent=err.message;save.disabled=false}
   };
   content.replaceChildren(form,...accounts(fill,message),seedingCard())
 };
 content.append(text('p','Loading …','prefLabel'));
 return {box,load:()=>api('/server').then(r=>{serverData=r;fill()}).catch(e=>content.replaceChildren(text('p',e.message,'prefLabel')))}
}
const formatSpeed=value=>(value>=1048576?(value/1048576).toFixed(1)+' MiB':Math.round(value/1024)+' KiB')+'/s';
const formatSpan=seconds=>{const d=Math.floor(seconds/86400),h=Math.floor(seconds%86400/3600),m=Math.floor(seconds%3600/60);return d?d+'d '+h+'h':h?h+'h '+m+'m':m+'m'};
const TORRENT_STATES={downloading:'Downloading',forcedDL:'Downloading',metaDL:'Reading metadata',stalledDL:'Waiting for seeders',uploading:'Uploading',forcedUP:'Uploading',
 stalledUP:'Seeding · nobody is downloading',stoppedDL:'Paused',stoppedUP:'Paused',queuedDL:'Queued',queuedUP:'Queued',checkingDL:'Checking',checkingUP:'Checking',
 moving:'Moving',error:'Error',missingFiles:'Files are missing'};
function seedingCard(){
 const rows=text('div','','seedRows'),message=text('p','','prefLabel');
 const magnet=field('Magnet link','text'),file=text('input');file.type='file';file.accept='.torrent,application/x-bittorrent';file.setAttribute('aria-label','Torrent file');
 const refresh=async()=>{
   message.textContent='Refreshing …';
   try{
     const {torrents}=await api('/seed',{action:'list'});rows.replaceChildren();
     for(const torrent of torrents){
       const line=text('div','','torrentRow'),info=text('div','','info'),actions=text('div','','actions');
       const done=torrent.completion_on>0;
       const details=[TORRENT_STATES[torrent.state]||torrent.state,done?'seeded for '+formatSpan(torrent.seeding_time||0):Math.round(torrent.progress*100)+'%',
         torrent.upspeed>0?'↑ '+formatSpeed(torrent.upspeed):''].filter(Boolean).join(' · ');
       info.append(text('strong',torrent.name),text('small',details));
       if(!done){const bar=text('progress','','libProgress');bar.max=1;bar.value=torrent.progress;bar.setAttribute('aria-label',torrent.name);info.append(bar)}
       const act=(label,name,cls)=>button(label,async()=>{
         if(name==='delete'&&!await ask('Remove torrent?',torrent.name+' stops seeding. The downloaded files are kept.','Remove'))return;
         try{await api('/seed',{action:name,hash:torrent.hash});await refresh()}catch(error){message.textContent=error.message}
       },cls);
       const paused=torrent.state==='stoppedDL'||torrent.state==='stoppedUP';
       actions.append(act(paused?'Resume':'Pause',paused?'resume':'pause','btn'),act('Remove','delete','btn danger'));
       line.append(info,actions);rows.append(line)
     }
     if(!torrents.length)rows.append(text('p','No torrents yet.','prefLabel'));
     message.textContent=''
   }catch(error){rows.replaceChildren();message.textContent=error.message}
 };
 const add=async(control,send)=>{
   control.disabled=true;message.textContent='Adding …';
   try{await send();await refresh()}catch(error){message.textContent=error.message}
   finally{control.disabled=false}
 };
 const addMagnet=button('Add magnet link',()=>add(addMagnet,async()=>{await api('/seed',{action:'add-magnet',url:magnet.value.trim()});magnet.value=''}),'btn');
 const addFile=button('Add torrent file',()=>add(addFile,async()=>{
   const chosen=file.files?.[0];if(!chosen)throw Error('Choose a .torrent file.');
   const body=new FormData();body.append('torrent',chosen);
   const response=await fetch('/seed/upload',{method:'POST',body});
   const result=await response.json().catch(()=>({error:'Invalid server response'}));
   if(!response.ok||result.error)throw Error(result.error||'Upload failed');
   file.value=''
 }),'btn');
 const forms=text('div','','serverForm');forms.append(magnet,addMagnet,file,addFile);
 const box=card('Seeding','Torrents from your search stay in qBittorrent and keep seeding.',rows,message,button('Refresh',refresh,'btn'),fold('Add a torrent',forms));
 refresh();return box
}
function sender(message,redraw){
 return async(data,done)=>{
   try{
     serverData=await api('/server',data);
     if(data.action==='rename'){location.reload();return}
     redraw();notify(done,'Account updated')
   }catch(err){message.textContent=err.message}
 }
}
function renameForm(message,redraw){
 const send=sender(message,redraw),form=text('form','','serverForm'),name=field('Username','text',serverData.me),pass=field('Current password','password');
 name.required=pass.required=true;name.maxLength=64;pass.autocomplete='current-password';
 form.append(name,pass,text('button','Change my username','primary'));
 form.onsubmit=e=>{e.preventDefault();send({action:'rename',current:pass.value,username:name.value},'Username changed.')};
 return form
}
function passwordForm(message,redraw){
 const send=sender(message,redraw),change=text('form','','serverForm'),old=field('Current password','password'),next=field('New password','password');
 old.required=next.required=true;next.minLength=8;next.maxLength=200;old.autocomplete='current-password';next.autocomplete='new-password';
 change.append(old,next,text('button','Change my password','primary'));
 change.onsubmit=e=>{e.preventDefault();send({action:'password',current:old.value,password:next.value},'Password changed.')};
 return change
}
function toggle(checked,label,change){
 const line=text('label','','toggle'),input=text('input');input.type='checkbox';input.checked=checked;if(change)input.onchange=()=>change(input.checked);
 line.append(input,' '+label);return [line,input]
}
function statusBox(status){
 const box=text('div');if(!status)return box;
 const size=n=>n>=1e12?(n/1e12).toFixed(2)+' TB':(n/1e9).toFixed(1)+' GB';
 const line=(label,value,share)=>{
   const row=text('div','','prefRow'),words=text('span','','rowWords');words.append(text('strong',label),text('small',value));row.append(words);
   if(share!=null){const bar=text('progress','','libProgress');bar.max=1;bar.value=share;bar.setAttribute('aria-label',label);row.append(bar)}
   box.append(row)
 };
 for(const disk of status.disks)line('Storage · '+disk.name,size(disk.free)+' free of '+size(disk.total),disk.used/disk.total);
 if(status.memory)line('Memory',size(status.memory.used)+' of '+size(status.memory.total),status.memory.used/status.memory.total);
 if(status.load!=null)line('Processor',status.load+' load on '+status.cpus+' cores',Math.min(1,status.load/status.cpus));
 if(status.uptime)line('Running for',Math.floor(status.uptime/86400)+' d '+Math.floor(status.uptime%86400/3600)+' h');
 return box
}
function accounts(redraw,message){
 const send=sender(message,redraw),cards=[];
 if(serverData.status){const status=group('Status');inside(status).append(statusBox(serverData.status));cards.push(status)}
 if(serverData.pendingCount){
   const waiting=group('Waiting for approval · '+serverData.pendingCount);
   for(const entry of serverData.pending){
     const line=text('div','','prefRow'),actions=text('div','','actions');
     actions.append(button('Approve',()=>send({action:'approve',username:entry.name},'Registration approved.')),
       button('Reject',()=>send({action:'reject',username:entry.name},'Registration rejected.'),'danger'));
     line.append(text('strong',entry.name),actions);inside(waiting).append(line)
   }
   cards.push(waiting)
 }
 const profiles=group('Profiles');
 for(const profile of serverData.profiles){
   const name=profile.name,own=name===serverData.me,control=text('span','','profileControls');
   if(!own){
     if(!profile.host){
       control.append(toggle(profile.admin,'Admin',admin=>send({action:'admin',username:name,admin},admin?name+' is now an admin.':name+' is no longer an admin.'))[0]);
       if(!profile.admin)control.append(toggle(profile.shared,'Uses my connections',share=>send({action:'share',username:name,share},'Profile updated.'))[0]);
     }
     if(!profile.host)control.append(button('Remove',async()=>{
       if(await ask('Remove '+name+'?','Its sign-in, connections, trackers and progress are deleted. Titles only this profile has move to your library.','Remove'))send({action:'removeuser',username:name},'Profile removed.')
     },'danger'))
   }
   // Not a label: clicking the name must not toggle anything.
   const line=text('div','','prefRow profileRow'),who=text('strong',name+(own?' · You':profile.host?' · Owner':''));line.append(who,control);inside(profiles).append(line)
 }
 const add=text('form','','serverForm'),name=field('New profile name','text'),pass=field('Password (8+ characters)','password');
 const [shareLine,share]=toggle(false,'Uses my Usenet, indexers and sources');
 add.append(name,pass,shareLine,text('button','Add profile','btn primary'));
 add.onsubmit=e=>{e.preventDefault();send({action:'adduser',username:name.value,password:pass.value,share:share.checked},'Profile added.')};
 const adding=text('div','','groupBody');adding.append(text('p','Each profile has its own library, progress, trackers and connections.','prefLabel'),fold('Add a profile',add));
 inside(profiles).append(adding);
 cards.push(profiles,card('Your account','',avatarForm(message),fold('Change username',renameForm(message,redraw)),fold('Change password',passwordForm(message,redraw)),message));
 return cards
}
// One page for each topic. Wide windows show the topics beside the page, phones open them from a list.
const PAGES=[
 ['appearance','Appearance','Background, colour and covers','M12 3a9 9 0 1 0 0 18c2 0 2-2 1-3s0-3 2-3h2a4 4 0 0 0 4-4c0-4-4-8-9-8ZM7.5 11h.1M10 7.5h.1M15 7.5h.1'],
 ['home','Overview and Discovery','Start page, sections and catalog','m3 10 9-7 9 7v10H3zM9 20v-6h6v6'],
 ['reading','Reading','Page turn, text and screen','M12 6v15M3 4c4 0 6 0 9 2 3-2 5-2 9-2v14c-4 0-6 0-9 3-3-3-5-3-9-3z'],
 ['listening','Listening','Speed, skipping and sleep timer','M4 14v-2a8 8 0 0 1 16 0v2M4 14h3v6H4zM17 14h3v6h-3z'],
 ['goals','Goals and saved','Daily and yearly goal, authors','M12 3a9 9 0 1 0 9 9M12 8a4 4 0 1 0 4 4M12 12l8-8M16 4v4h4'],
 ['sync','Sync and tracking','Other servers, AniList, Hardcover','M4 12a8 8 0 0 1 14-5l2 2M20 4v5h-5M20 12a8 8 0 0 1-14 5l-2-2M4 20v-5h5'],
 ['downloads','Downloads and sources','Offline storage and connections','M12 3v12m-5-5 5 5 5-5M4 17v4h16v-4'],
 ['data','Storage and backup','Backup, history and reset','M4 6c0-4 16-4 16 0v12c0 4-16 4-16 0zM4 6c0 4 16 4 16 0M4 12c0 4 16 4 16 0'],
 ['account','Account and server','Profiles, password and server','M16 8a4 4 0 1 1-8 0 4 4 0 0 1 8 0ZM4 21v-2a8 5 0 0 1 16 0v2'],
 ['about','About','Version and updates','M12 11v6M12 7h.1M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0Z']
];
// The tiles and groups of the Settings in the iOS app.
const TILES={appearance:'#a45ee8',home:'#f08c2e',reading:'#a2764a',listening:'#ee5a92',goals:'#e5484d',sync:'#34a853',downloads:'#2f7ef6',data:'#7d7d87',account:'#1f9fb5',about:'#5b5bd6'};
// The account has its own row on top, as in the apps.
const GROUPS=[['appearance','home'],['reading','listening','goals'],['sync','downloads','data'],['about']];
let chosenPage='appearance',listed=false;
function draw(){
 const top=dialog.querySelector('.prefPages')?.scrollTop||0,track=trackers(),sync=servers(),host=serverSettings();
 const saved=text('div'),year=text('div');saved.id='savedSettings';year.id='savedGoals';
 savedBooks.settings(saved,year);if(!year.childElementCount)year.hidden=true;
 const language=by('sourceLang'),data=backup();
 const content={
   appearance:appearance(),home:[...overview(),discoveryPreferences()],reading:[reading()],listening:listening(),goals:[...goals(year),saved],
   sync:[sync.box,track.box],
   downloads:[group('Downloads',row('Manage downloads',button('Open',offlineTitles.manager))),group('Sources',row('Connections',button('Manage',()=>{dialog.close();by('settings').click()}),'Usenet, indexers, debrid and sources'),
     row('Preferred source language',choose([...language.options].map(o=>[o.value,o.textContent]),language.value,setSourceLanguage)),
     row('Fallback language',choose([...language.options].map(o=>[o.value,o.textContent]),localStorage.getItem('sourceLanguageFallback')||'',code=>{localStorage.setItem('sourceLanguageFallback',code||'')}),'Used when the first language finds nothing'),
     row('Choose a source every time',toggle(!prefs.autoPickSource,'Choose a source every time',on=>set('autoPickSource',!on))[1],'Off starts the first matching source'))],
   data:[group('Backup',row('Export',data.save,'Progress, history, bookmarks and settings'),row('Restore',data.restore,'From an exported file'),data.file),storage(),
     group('Reset',row('History and statistics',data.clear,'On all your devices'),row('Settings on this device',reset()))],
   account:[host.box],
   about:[group('AIOBooks',text('p','Version 1.11.0','prefLabel'),Object.assign(link('Release notes and updates','https://github.com/Febsho/AIOBooks/releases'),{className:'prefRow groupRow'}))]
 };
 const nav=text('nav','','prefNav'),pages=text('div','','prefPages'),pageHead=text('div','','prefHead'),title=text('h2');
 nav.setAttribute('aria-label','Settings topics');
 const heading=text('div','','prefHead'),profile=button('',()=>{chosenPage='account';listed=false;place();dialog.querySelector('.prefPages').scrollTop=0},'insetGroup profileCard'),who=text('span','','rowWords');
 who.append(text('strong',by('user').textContent),text('small','Account settings'));profile.append(by('badge').cloneNode(true),who,glyph('right'));profile.querySelector('.badge').removeAttribute('id');
 const back=button('‹',()=>{listed=true;place();nav.querySelector('[aria-current=page]')?.focus()},'prefBack');back.setAttribute('aria-label','All settings');
 const shut=()=>{const b=button('×',()=>dialog.close(),'prefClose');b.setAttribute('aria-label','Close');return b};
 pageHead.append(back,title,shut());pages.append(pageHead);heading.append(text('h2','Settings'),shut());nav.append(heading,profile);
 const cards=GROUPS.map(()=>text('div','','insetGroup'));nav.append(...cards);
 if(window.isHost){
   const admin=button('',()=>{dialog.close();window.openHostPanel()},'prefTopic groupRow');
   const label=text('span','','rowWords'),tile=text('span','','iconTile');
   tile.style.setProperty('--tile','#148b81');tile.append(glyph('link'));
   label.append(text('strong','Admin'),text('small','Streams, users and Docker'));
   admin.append(tile,label,glyph('right'));cards[3].append(admin)
 }
 const sections={};
 for(const [key,name,hint,path] of PAGES){
   const b=button('',()=>{chosenPage=key;listed=false;place();pages.scrollTop=0},'prefTopic groupRow'),mark=glyph('link'),label=text('span','','rowWords'),tile=text('span','','iconTile');
   mark.firstChild.setAttribute('d',path);label.append(text('strong',name),text('small',hint));
   tile.style.setProperty('--tile',TILES[key]);tile.append(mark);b.append(tile,label,glyph('right'));b.dataset.page=key;cards[GROUPS.findIndex(keys=>keys.includes(key))]?.append(b);
   const section=text('div','','prefPage');section.append(...content[key]);sections[key]=section;pages.append(section)
 }
 function place(){
   dialog.classList.toggle('listed',listed);
   title.textContent=PAGES.find(([key])=>key===chosenPage)[1];
   for(const [key,section] of Object.entries(sections))section.hidden=key!==chosenPage;
   profile.setAttribute('aria-current',chosenPage==='account'?'page':'false');
   for(const b of nav.querySelectorAll('.prefTopic'))b.setAttribute('aria-current',b.dataset.page===chosenPage?'page':'false')
 }
 dialog.replaceChildren(nav,pages);place();pages.scrollTop=top;
 sync.load();host.load();return track
}
document.addEventListener('savedBooksChanged',()=>{
 const root=by('savedSettings');if(dialog.open&&root)savedBooks.settings(root,by('savedGoals'))
});
// The account menu leads to the same two places as in the apps.
window.openAccountSettings=()=>{by('prefsBtn').click();dialog.querySelector('.profileCard').click()};
by('prefsBtn').onclick=()=>{listed=innerWidth<=700;const track=draw();dialog.showModal();dialog.querySelector('.prefPages').scrollTop=0;track.load()};

// Send progress a few seconds after it changes; a title is not sent again until it moves on.
const sent=new Map(),timers=new Map();
window.trackProgress=(item,file,extra)=>{
 const user=by('user').textContent;
 if(!user||!item?.id||item.chapter)return;
 const done=Math.min(1,extra?.done||0),fileDone=!!extra?.fileDone;
 const state=user+':'+Math.floor(done*50)+':'+(fileDone?file:-1)+':'+(done>=.95);
 if(sent.get(item.id)===state)return;
 sent.set(item.id,state);clearTimeout(timers.get(item.id));
 timers.set(item.id,setTimeout(async()=>{
   try{
     if(!tracking||trackingUser!==user)await call({action:'status'});
     if(user!==by('user').textContent||!Object.keys(tracking?.accounts||{}).length)return;
     await call({action:'sync',item:{id:item.id,title:item.title,author:item.author,kind:item.kind,file:item.files[file]?.name,files:item.files.length,done,fileDone}})
   }catch{setTimeout(()=>sent.delete(item.id),120000)}
 },6000))
};
window.refreshTrackerTabs=()=>call({action:'status'}).catch(()=>{});
window.forgetTracking=()=>{tracking=null;sent.clear()};
window.addEventListener('mediaLogout',()=>{timers.forEach(clearTimeout);timers.clear();window.forgetTracking()})
})();
