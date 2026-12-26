(()=>{
'use strict';
const by=id=>document.getElementById(id);
const panel=by('adminPanel');
if(!panel)return;
const text=(tag,value,cls)=>{const el=document.createElement(tag);if(value)el.textContent=value;if(cls)el.className=cls;return el};
const button=(label,action,cls='btn')=>{const b=text('button',label,cls);b.type='button';b.onclick=action;return b};
let tab='overview',refreshTimer;

function bytes(n){
 if(n==null||!isFinite(n))return '—';
 const units=['B','KB','MB','GB','TB'];let i=0,v=Number(n);
 while(v>=1024&&i<units.length-1){v/=1024;i++}
 return (v>=10||i===0?Math.round(v):v.toFixed(1))+' '+units[i]
}
function duration(seconds){
 seconds=Math.max(0,Math.round(seconds||0));
 const h=Math.floor(seconds/3600),m=Math.floor(seconds%3600/60);
 return h?h+'h '+m+'m':m?m+' min':seconds+' sec'
}
function when(ts){
 if(!ts)return 'Never';
 const ms=ts>1e12?ts:ts*1000,delta=Date.now()-ms;
 if(delta<60000)return 'Just now';
 if(delta<3600000)return Math.round(delta/60000)+' min ago';
 if(delta<86400000)return Math.round(delta/3600000)+' h ago';
 return new Date(ms).toLocaleString()
}
function uptime(seconds){
 if(seconds==null)return '—';
 const d=Math.floor(seconds/86400),h=Math.floor(seconds%86400/3600);
 return d?d+'d '+h+'h':h+'h '+Math.floor(seconds%3600/60)+'m'
}
function card(label,value,hint){
 const box=text('article','','adminCard');
 box.append(text('h3',label),text('strong',value));
 if(hint)box.append(text('small',hint));
 return box
}
function empty(message){return text('p',message,'adminEmpty')}
function row(title,detail,aside){
 const line=text('div','','adminRow'),info=text('div','','info');
 info.append(text('strong',title),text('span',detail||'','small'));
 line.append(info);if(aside)line.append(text('span',aside,'small'));
 return line
}
function chart(values,label){
 const svg=document.createElementNS('http://www.w3.org/2000/svg','svg');
 svg.setAttribute('viewBox','0 0 320 140');svg.setAttribute('class','adminChart');
 svg.setAttribute('role','img');svg.setAttribute('aria-label',label);
 const max=Math.max(1,...values.map(v=>v||0)),w=values.length?300/values.length:300;
 values.forEach((value,i)=>{
   const h=Math.round((value||0)/max*100),rect=document.createElementNS(svg.namespaceURI,'rect');
   rect.setAttribute('class','bar');rect.setAttribute('x',String(12+i*w));
   rect.setAttribute('y',String(118-h));rect.setAttribute('width',String(Math.max(3,w-4)));
   rect.setAttribute('height',String(h));rect.setAttribute('rx','2');svg.append(rect)
 });
 return svg
}
async function load(path){
 return api(path)
}
function tabs(){
 const nav=text('nav','','adminTabs');nav.setAttribute('aria-label','Admin sections');
 for(const [key,name] of [['overview','Overview'],['streams','Streams'],['engine','Engine'],['users','Users'],['analytics','Analytics'],['sources','Sources'],['errors','Errors'],['server','Settings']]){
   const b=button(name,()=>{tab=key;draw()},'');
   b.setAttribute('aria-pressed',String(tab===key));nav.append(b)
 }
 return nav
}
function providersView(engine){
 const box=text('section','','adminEngine'),list=text('div','','adminList');
 box.append(text('h2','Download servers'),text('small','Configured Usenet servers stay listed even before the first article.'));
 if(engine.servers?.length){
   for(const server of engine.servers){
     const role=server.priority?'Backup '+server.priority:'Primary';
     const host=server.host?(server.host+(server.port?':'+server.port:'')):'';
     const detail=[role,host,server.connections?server.connections+' connections':'',
       (server.idle||0)+' idle',bytes(server.bytes)+' · '+(server.articles||0)+' articles',
       server.failed?(server.failed+' failed'):null].filter(Boolean).join(' · ');
     list.append(row(server.name||'Download server',detail))
   }
 } else list.append(empty('No download server is configured.'));
 box.append(list);return box
}
function overviewView(data){
 const root=text('div'),grid=text('div','','adminGrid'),machine=data.machine||{},memory=machine.memory||{};
 const disk=(machine.disks||[])[0];
 grid.append(
   card('Live streams',String((data.streams||[]).filter(s=>s.active).length),'Open engine transfers'),
   card('Active jobs',String((data.jobs|| []).length),'Downloads and repairs'),
   card('Library',String(data.library?.total||0),(data.library?.streamed||0)+' streamed'),
   card('CPU load',machine.load==null?'—':String(machine.load),(machine.cpus||1)+' cores'),
   card('Memory',memory.total?(memory.used==null?bytes(memory.total):bytes(memory.used)+' / '+bytes(memory.total)):'—'),
   card('Uptime',uptime(machine.uptime)),
   card('Events · 24h',String(data.eventsToday||0),(data.errorsToday||0)+' errors'),
   card('Profiles',String(data.users||0),(data.pending||0)+' waiting')
 );
 const e=data.engine||{},total=e.hits+e.misses,engine=text('section','','adminEngine'),metrics=text('div','','adminGrid');
 engine.append(text('h2','Usenet engine'),text('small','Provider traffic over the last minute · Cache statistics since startup'));
 metrics.append(card('Received · 1 min',bytes(e.bytes),bytes(e.speed||e.bytes)+'/min'),card('Streamed',bytes(e.streamedBytes),'Since start'),
   card('Downloaded',bytes(e.downloadedBytes),'Full Usenet jobs'),card('Received · total',bytes(e.totalBytes),String(e.totalArticles||0)+' articles'),
   card('Articles · 1 min',String(e.articles||0)),card('In flight',String(e.pending||0)),
   card('Cache hits',total?Math.round(e.hits/total*100)+'%':'—'),card('RAM cache',bytes(e.cache),bytes(e.limit)+' limit'),card('Failed articles',String(e.failed||0)));
 engine.append(metrics);
 const t=data.torrent||{},torrent=text('section','','adminEngine'),torrentMetrics=text('div','','adminGrid');
 torrent.append(text('h2','Torrent engine'),text('small',t.available?'qBittorrent streams pieces while a title is played or read':'qBittorrent is not reachable'));
 torrentMetrics.append(card('Torrents',String(t.torrents||0),t.available?'In the engine':'Unavailable'),
   card('Download',bytes(t.download)+'/s','Current'),card('Upload',bytes(t.upload)+'/s','Current'),
   card('Fetched',bytes(t.downloaded),bytes(t.size)+' total'));
 torrent.append(torrentMetrics);
 if(t.items?.length){
   const list=text('div','','adminList');
   for(const item of t.items){
     const wrap=text('div','','adminJob');
     wrap.append(row(item.name||'Torrent',[item.state,Math.round((item.progress||0)*100)+'%',bytes(item.downloaded)+' / '+bytes(item.size)].filter(Boolean).join(' · '),bytes(item.dlspeed)+'/s'));
     const bar=text('progress');bar.max=1;bar.value=item.progress||0;wrap.append(bar);list.append(wrap)
   }
   torrent.append(list)
 }
 root.append(grid,providersView(e),engine,torrent);
 if(disk){
   const meter=text('div','','adminCard'),used=disk.total?Math.round(disk.used/disk.total*100):0;
   meter.append(text('h3',disk.name+' storage'),text('strong',bytes(disk.free)+' free'),text('small',bytes(disk.used)+' used of '+bytes(disk.total)));
   const bar=text('div','','adminMeter'),fill=text('span');fill.style.width=used+'%';bar.append(fill);meter.append(bar);root.append(meter)
 }
 const live=text('section','','adminSection');live.append(text('h2','Stream activity · 15 min'));
 const streams=text('div','','adminList');
 if(data.streams?.length)for(const item of data.streams){
   const wrap=text('div','','adminJob');
   const line=row(item.title||item.title_id,[item.name,item.source,item.page!=null?'Page '+(item.page+1):null,item.sent?bytes(item.sent)+' · '+item.chunks+' chunks':null].filter(Boolean).join(' · '),item.active?'● Live':when(item.at));
   line.classList.toggle('transferring',!!item.active);wrap.append(line);
   if(item.size){const bar=text('progress');bar.max=item.size;bar.value=Math.min(item.size,item.sent||0);bar.setAttribute('aria-label',(item.title||'Stream')+' progress');wrap.append(bar)}
   streams.append(wrap)
 }
 else streams.append(empty('No title is being read or played right now.'));
 live.append(streams);root.append(live);
 const jobs=text('section','','adminSection');jobs.append(text('h2','Jobs'));
 const list=text('div','','adminList');
 if(data.jobs?.length)for(const job of data.jobs){
   const t=job.transfer,rate=t?(t.dlspeed!=null?'↓ '+bytes(t.dlspeed)+'/s  ↑ '+bytes(t.upspeed)+'/s · '+t.num_seeds+' seeds':bytes(t.downloaded)+' fetched'):'';
   const wrap=text('div','','adminJob');
   wrap.append(row(job.title,[job.name,job.source||job.engine,job.status,job.detail,rate].filter(Boolean).join(' · '),job.progress!=null?Math.round(job.progress)+'%':''));
   const bar=text('progress');bar.max=100;bar.setAttribute('aria-label',job.title);
   if(job.progress!=null)bar.value=job.progress;wrap.append(bar);list.append(wrap)
 }
 else list.append(empty('No download or repair is running.'));
 jobs.append(list);root.append(jobs);
 const kinds=text('section','','adminSection');kinds.append(text('h2','Library'));
 const counts=text('div','','adminGrid');
 for(const [key,label] of [['audio','Audiobooks'],['ebook','Books'],['comic','Comics'],['manga','Manga']])
   counts.append(card(label,String(data.library?.[key]||0)));
 kinds.append(counts);root.append(kinds);
 return root
}
function usersView(data){
 const root=text('div');
 if(data.pendingCount){
   const wait=text('section','','adminSection');wait.append(text('h2','Waiting for approval'));
   const list=text('div','','adminList');
   for(const item of data.pending||[])list.append(row(item.name,'Requested '+when(item.requestedAt)));
   wait.append(list,button('Review in Settings',()=>window.openAccountSettings?.()));root.append(wait)
 }
 const section=text('section','','adminSection');section.append(text('h2','Profiles'));
 const list=text('div','','adminList');
 for(const user of data.users||[]){
   list.append(row(user.name+(user.host?' · Host':user.admin?' · Admin':''),
     [duration(user.seconds), (user.pages||0)+' pages', user.shared?'Uses host connections':'Own connections only'].join(' · '),
     when(user.last)))
 }
 if(!list.children.length)list.append(empty('No profiles yet.'));
 section.append(list);root.append(section);return root
}
function analyticsView(data){
 const root=text('div'),split=text('div','','adminSplit');
 const time=text('section','','adminCard');time.append(text('h3','Time per day'),chart((data.days||[]).map(d=>d.seconds),'Reading and listening time per day'));
 const pages=text('section','','adminCard');pages.append(text('h3','Pages per day'),chart((data.days||[]).map(d=>d.pages),'Pages per day'));
 split.append(time,pages);root.append(split);
 const titles=text('section','','adminSection');titles.append(text('h2','Most read titles'));
 const list=text('div','','adminList');
 if(data.titles?.length)for(const item of data.titles)list.append(row(item.title,duration(item.seconds),(item.pages||0)+' pages'));
 else list.append(empty('Reading history appears here after someone opens a title.'));
 titles.append(list);root.append(titles);
 const people=text('section','','adminSection');people.append(text('h2','Per profile'));
 const users=text('div','','adminList');
 if(data.users?.length)for(const user of data.users)users.append(row(user.name,duration(user.seconds),(user.pages||0)+' pages'));
 else users.append(empty('No profile has recorded time yet.'));
 people.append(users);root.append(people);return root
}
function sourcesView(data){
 const root=text('div'),summary=text('div','','adminGrid'),controls=text('div','','adminActions');
 const filter=text('input'),failed=text('input'),label=text('label'),results=text('div');
 filter.type='search';filter.placeholder='Filter by source';filter.setAttribute('aria-label',filter.placeholder);
 failed.type='checkbox';label.append(failed,document.createTextNode(' Errors only'));
 controls.append(filter,label);root.append(controls,summary,results);
 function render(){
   const term=filter.value.trim().toLowerCase();
   const matches=item=>(item.source||'').toLowerCase().includes(term)&&(!failed.checked||item.errors>0);
   const queries=(data.queries||[]).filter(matches),pulls=(data.pulls||[]).filter(matches);
   const total=(rows,key)=>rows.reduce((n,r)=>n+(r[key]||0),0).toLocaleString();
   summary.replaceChildren(card('Queries',total(queries,'queries')),card('Results',total(queries,'results')),
     card('Pulls',total(pulls.filter(r=>r.event==='pull'),'n')),card('Fallbacks',total(pulls.filter(r=>r.event==='fallback'),'n')),
     card('Errors',total([...queries,...pulls],'errors')));
   results.replaceChildren(queries.length||pulls.length?sourceRows({queries,pulls}):empty(term||failed.checked?'No matching sources.':'No source activity yet.'))
 }
 filter.oninput=failed.onchange=render;render();return root
}
function sourceRows(data){
 const root=text('div'),queries=text('section','','adminSection');queries.append(text('h2','Indexer and source queries'));
 const list=text('div','','adminList');
 if(data.queries?.length)for(const item of data.queries)
   list.append(row(item.source,item.queries+' queries · '+(item.latency||0)+' ms · '+Math.round((item.error_rate||0)*100)+'% errors','Last success '+when(item.last_success)));
 else list.append(empty('Outbound source queries will show up after the next search.'));
 queries.append(list);root.append(queries);
 const pulls=text('section','','adminSection');pulls.append(text('h2','Pulls and fallbacks'));
 const rows=text('div','','adminList');
 if(data.pulls?.length)for(const item of data.pulls)
   rows.append(row((item.source||'Source')+' · '+item.event,item.n+' attempts · '+(item.latency||0)+' ms · '+Math.round((item.error_rate||0)*100)+'% errors','Last success '+when(item.last_success)));
 else rows.append(empty('No download or stream pull has been recorded yet.'));
 pulls.append(rows);root.append(pulls);return root
}
function errorsView(data){
 const root=text('section','','adminSection');root.append(text('h2','Recent errors'));
 const list=text('div','','adminList');
 if(data.errors?.length)for(const item of data.errors)
   list.append(row(item.source||item.title||item.event,[item.name,item.event,item.detail].filter(Boolean).join(' · '),when(item.ts)));
 else list.append(empty('No errors in the event log.'));
 root.append(list);return root
}
function serverView(data){
 const root=text('section','','adminSection');
 root.append(text('h2','Server, users and connections'),
   text('p','These stay in Settings so the same forms keep working.','small'));
 const actions=text('div','','adminActions');
 actions.append(
   button('Server and users',()=>window.openAccountSettings?.(),'btn primary'),
   button('Connections',()=>{by('settings')?.click()}),
   button('Export events',exportEvents),
   button('Clear event log',clearEvents,'btn')
 );
 root.append(actions);
 const engine=text('section','','adminEngine'),form=text('form','','adminActions');
 engine.append(text('h2','Docker · Streaming'),text('p','Applied immediately and saved in /settings. Use Compose to change volume mappings.','small'));
 function field(name,value,min,max){
   const label=text('label',name),input=text('input');input.type='number';input.required=true;
   input.min=min;input.max=max;input.value=value;label.append(input);form.append(label);return input
 }
 const mb=field('RAM cache (MiB)',data.engine.limit/1048576,16,512),ahead=field('Read ahead (articles)',data.engine.ahead,0,8);
 const agentLabel=text('label','Indexer User-Agent'),agent=text('input');agent.type='text';agent.maxLength=200;agent.value=data.userAgent||'AIOBooks/1.1';agent.placeholder='AIOBooks/1.1';
 agentLabel.append(agent);form.append(agentLabel);
 const save=text('button','Apply','btn primary'),status=text('span','','small');status.setAttribute('role','status');
 form.append(save,status);form.onsubmit=async ev=>{
   ev.preventDefault();save.disabled=true;
   try{await api('/admin/engine',{cacheMB:mb.valueAsNumber,ahead:ahead.valueAsNumber,userAgent:agent.value.trim()});status.textContent='Saved'}
   catch(error){status.textContent=error.message}finally{save.disabled=false}
 };
 engine.append(form);root.append(engine,text('h2','Container paths'));
 for(const m of data.mounts)root.append(row(m.path,'',m.writable?'Writable':'Missing or read-only'));
 return root
}
async function exportEvents(){
 try{
   const data=await api('/admin/export');
   const blob=new Blob([JSON.stringify(data,null,2)],{type:'application/json'});
   const link=document.createElement('a');link.href=URL.createObjectURL(blob);link.download='aiobooks-events.json';link.click();
   URL.revokeObjectURL(link.href)
 }catch(error){notify(error.message)}
}
async function clearEvents(){
 if(!await ask('Clear the event log?','Queries, pulls, jobs, streams and errors recorded for the dashboard are removed. Reading history stays.','Clear'))return;
 try{await api('/admin/clear');draw()}catch(error){notify(error.message)}
}
async function draw(){
 clearTimeout(refreshTimer);
 if(!window.isHost){panel.hidden=true;return}
 panel.replaceChildren();
 const head=text('div','','adminHead'),copy=text('div');
 copy.append(text('p','AIOBooks  /  Admin','eyebrow'),text('h1','Server activity'));
 head.append(copy,button('Refresh',()=>{draw()}));
 panel.append(head,tabs());
 const body=text('div');panel.append(body);
 try{
   if(tab==='overview'){
     const stamp=text('small','','small');copy.append(stamp);
     async function refresh(){
       if(!body.isConnected||panel.hidden||!window.isHost)return;
       if(!document.hidden){
         try{
           const data=await load('/admin/overview');
           if(!body.isConnected||panel.hidden||!window.isHost)return;
           body.replaceChildren(overviewView(data));
           stamp.textContent='Updated '+new Date().toLocaleTimeString()+' · Refreshes every 30s'
         }catch(error){stamp.textContent=error.message}
       }
       if(body.isConnected&&!panel.hidden&&window.isHost)refreshTimer=setTimeout(refresh,30000)
     }
     await refresh()
   }
   else if(tab==='streams'||tab==='engine'){
     const data=await load('/admin/overview');
     if(tab==='engine'){
       const wrap=text('div');
       const engines=[...overviewView(data).querySelectorAll('.adminEngine')];
       wrap.append(...(engines.length?engines:[empty('Engine statistics are unavailable.')]));
       body.append(wrap)
     } else {
       const live=text('section','','adminSection');live.append(text('h2','Live streams'));
       const list=text('div','','adminList');
       if(data.streams?.length)for(const item of data.streams){
         const wrap=text('div','','adminJob');
         wrap.append(row(item.title||item.title_id,[item.name,item.source,item.sent?bytes(item.sent)+' sent':null,item.page!=null?'Page '+(item.page+1):null].filter(Boolean).join(' · '),item.active?'● Live':when(item.at)));
         if(item.size){const bar=text('progress');bar.max=item.size;bar.value=Math.min(item.size,item.sent||0);wrap.append(bar)}
         list.append(wrap)
       } else list.append(empty('No title is being read or played right now.'));
       live.append(list);body.append(live);
       const jobs=text('section','','adminSection');jobs.append(text('h2','Engine jobs'));
       const jobList=text('div','','adminList');
       if(data.jobs?.length)for(const job of data.jobs){
         const wrap=text('div','','adminJob');
         wrap.append(row(job.title,[job.engine,job.status,job.detail].filter(Boolean).join(' · '),job.progress!=null?Math.round(job.progress)+'%':''));
         const bar=text('progress');bar.max=100;if(job.progress!=null)bar.value=job.progress;wrap.append(bar);jobList.append(wrap)
       } else jobList.append(empty('No engine job is running.'));
       jobs.append(jobList);body.append(jobs)
     }
   }
   else if(tab==='users')body.append(usersView(await load('/admin/users')));
   else if(tab==='analytics')body.append(analyticsView(await load('/admin/analytics')));
   else if(tab==='sources')body.append(sourcesView(await load('/admin/sources')));
   else if(tab==='errors')body.append(errorsView(await load('/admin/errors')));
   else body.append(serverView(await load('/admin/engine')))
 }catch(error){body.append(empty(error.message))}
}
window.syncAdminNav=()=>{
 if(!window.isHost){clearTimeout(refreshTimer);panel.replaceChildren();panel.hidden=true}
 if(!window.isHost&&document.body.dataset.view==='Admin')document.querySelector('[data-view=Overview]')?.click()
};
window.showAdmin=()=>{tab=tab||'overview';panel.hidden=false;draw()};
window.syncAdminNav();
})();
