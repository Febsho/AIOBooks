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
 for(const [key,name] of [['overview','Overview'],['users','Users'],['analytics','Analytics'],['sources','Sources'],['errors','Errors'],['server','Server']]){
   const b=button(name,()=>{tab=key;draw()},'');
   b.setAttribute('aria-pressed',String(tab===key));nav.append(b)
 }
 return nav
}
function overviewView(data){
 const root=text('div'),grid=text('div','','adminGrid'),machine=data.machine||{},memory=machine.memory||{};
 const disk=(machine.disks||[])[0];
 grid.append(
   card('Active streams',String((data.streams||[]).length),'Titles opened in the last 15 minutes'),
   card('Active jobs',String((data.jobs|| []).length),'Downloads and repairs'),
   card('Library',String(data.library?.total||0),(data.library?.streamed||0)+' streamed'),
   card('CPU load',machine.load==null?'—':String(machine.load),(machine.cpus||1)+' cores'),
   card('Memory',memory.total?(memory.used==null?bytes(memory.total):bytes(memory.used)+' / '+bytes(memory.total)):'—'),
   card('Uptime',uptime(machine.uptime)),
   card('Events today',String(data.eventsToday||0),(data.errorsToday||0)+' errors'),
   card('Profiles',String(data.users||0),(data.pending||0)+' waiting')
 );
 root.append(grid);
 if(disk){
   const meter=text('div','','adminCard'),used=disk.total?Math.round(disk.used/disk.total*100):0;
   meter.append(text('h3',disk.name+' storage'),text('strong',bytes(disk.free)+' free'),text('small',bytes(disk.used)+' used of '+bytes(disk.total)));
   const bar=text('div','','adminMeter'),fill=text('span');fill.style.width=used+'%';bar.append(fill);meter.append(bar);root.append(meter)
 }
 const live=text('section','','adminSection');live.append(text('h2','Now playing'));
 const streams=text('div','','adminList');
 if(data.streams?.length)for(const item of data.streams)streams.append(row(item.title||item.title_id,item.name+' · '+when(item.at),item.source));
 else streams.append(empty('No title is being read or played right now.'));
 live.append(streams);root.append(live);
 const jobs=text('section','','adminSection');jobs.append(text('h2','Jobs'));
 const list=text('div','','adminList');
 if(data.jobs?.length)for(const job of data.jobs)list.append(row(job.title, [job.name,job.status,job.detail].filter(Boolean).join(' · '),job.progress!=null?Math.round(job.progress)+'%':''));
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
function serverView(){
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
 root.append(actions);return root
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
 copy.append(text('p','Host','eyebrow'),text('h1','Admin'));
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
   else if(tab==='users')body.append(usersView(await load('/admin/users')));
   else if(tab==='analytics')body.append(analyticsView(await load('/admin/analytics')));
   else if(tab==='sources')body.append(sourcesView(await load('/admin/sources')));
   else if(tab==='errors')body.append(errorsView(await load('/admin/errors')));
   else body.append(serverView())
 }catch(error){body.append(empty(error.message))}
}
window.syncAdminNav=()=>{
 const entry=document.querySelector('#sections [data-view=Admin]');
 if(entry)entry.hidden=!window.isHost;
 if(!window.isHost){clearTimeout(refreshTimer);panel.replaceChildren();panel.hidden=true}
 if(!window.isHost&&document.body.dataset.view==='Admin')document.querySelector('[data-view=Overview]')?.click()
};
window.showAdmin=()=>{tab=tab||'overview';panel.hidden=false;draw()};
window.syncAdminNav();
})();
