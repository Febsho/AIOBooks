// "Who's reading?": the profiles of the signed-in account.
(()=>{
let state=null,managing=false,editing=null;
const screen=document.createElement('div');screen.id='profiles';screen.hidden=true;
screen.setAttribute('role','dialog');screen.setAttribute('aria-modal','true');screen.setAttribute('aria-label','Profiles');
document.addEventListener('DOMContentLoaded',()=>document.body.append(screen));
function button(label,action,cls=''){const b=text('button',label,cls);b.type='button';b.onclick=action;return b}
function avatar(profile,el=text('span','','profileAvatar')){
 el.textContent=Array.from(profile.name)[0].toUpperCase();el.style.background=profile.color;return el
}
function show(j){
 state=j;window.profileKey=j.key;$('user').textContent=j.name;
 const current=j.profiles.find(p=>p.id===j.profile);if(current)avatar(current,$('userAvatar'));
 close()
}
function close(){screen.hidden=true;managing=false;editing=null}
function open(j){
 state=j;document.querySelectorAll('dialog[open]').forEach(d=>d.close());
 if(!screen.isConnected)document.body.append(screen);
 screen.hidden=false;draw()
}
async function choose(id,message){
 // A running page holds the other profile's data, so it starts over.
 const running=!!userKey();
 if(running&&id===state.profile)return close();
 try{
   const next=await api('/profiles',{action:'select',id});
   localStorage.setItem('aio.switched',Date.now());
   if(running)location.reload();else signedIn(next)
 }catch(e){message.textContent=e.message}
}
function form(profile,message){
 const box=text('form','','profileForm'),input=text('input');
 input.value=profile?.name||'';input.placeholder='Profile name';input.maxLength=30;input.required=true;
 input.setAttribute('aria-label','Profile name');
 box.append(input,text('button','Save','btn primary'),button('Cancel',()=>{editing=null;draw()},'btn'));
 if(profile?.id&&profile.id!==state.profile)box.append(button('Delete',async()=>{
   if(await ask('Delete '+profile.name+'?','Its positions, history and connections are removed. This cannot be undone.','Delete'))
     change({action:'remove',id:profile.id},message)
 },'btn danger'));
 box.onsubmit=e=>{e.preventDefault();change(profile?{action:'rename',id:profile.id,name:input.value}:{action:'add',name:input.value},message)};
 setTimeout(()=>input.focus());
 return box
}
async function change(data,message){
 try{
   state=await api('/profiles',data);editing=null;
   // The header follows a new name of the profile in use.
   const current=state.profiles.find(p=>p.id===state.profile);
   if(userKey()&&current){$('user').textContent=current.name;avatar(current,$('userAvatar'));window.refreshDashboard?.()}
   draw()
 }catch(e){message.textContent=e.message}
}
function draw(){
 const message=text('p','','error'),list=text('div','','profileList');
 for(const profile of state.profiles){
   const tile=button('',()=>{if(managing){editing=profile;draw()}else choose(profile.id,message)},'profileTile');
   if(userKey()&&profile.id===state.profile)tile.setAttribute('aria-current','true');
   tile.append(avatar(profile),text('span',profile.name));
   if(managing)tile.append(text('small','Edit'));
   list.append(tile)
 }
 if(state.profiles.length<6){
   const tile=button('',()=>{editing='new';draw()},'profileTile add');
   tile.append(text('span','+','profileAvatar'),text('span','Add profile'));list.append(tile)
 }
 const actions=text('div','','profileActions');
 actions.append(button(managing?'Done':'Manage profiles',()=>{managing=!managing;editing=null;draw()},'btn'));
 if(userKey())actions.append(button('Back',close,'btn'));
 actions.append(button('Sign out',()=>{$('logout').click()},'btn'));
 screen.replaceChildren(text('h2',managing?'Manage profiles':"Who's reading?"),list);
 if(editing)screen.append(form(editing==='new'?null:editing,message));
 screen.append(message,actions)
}
window.profiles={show,open,close};
document.addEventListener('DOMContentLoaded',()=>{
 $('profileBtn').onclick=async()=>{try{open(await api('/profiles',{action:'list'}))}catch(e){notify(e.message)}}
});
})();
