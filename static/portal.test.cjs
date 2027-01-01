const {readFileSync}=require('node:fs');
const {join}=require('node:path');
const assert=require('node:assert/strict');
const {test}=require('node:test');
const {runInNewContext}=require('node:vm');
const {setImmediate:flush}=require('node:timers/promises');

// Run the actual portal, with just enough DOM for the two settings screens.
class Element {
 constructor(tag){this.tag=tag;this.children=[];this.classList={add(){},toggle(){}}}
 append(...nodes){this.children.push(...nodes)}
 replaceChildren(...nodes){this.children=nodes}
 setAttribute(key,value){this[key]=value}
 matches(selector){return selector.split(',').includes(this.tag)}
 querySelectorAll(){return []}
 querySelector(){return this.find(n=>n.tag==='input')}
 focus(){}
 find(match){
  if(match(this))return this;
  for(const node of this.children){const found=node.find?.(match);if(found)return found}
 }
}
function settings(limit,rank=0){
 return {values:{books:{limit,rank}},schema:[{kind:'books',fields:[
  {id:'limit',label:'Limit',type:'number'}, {id:'rank',label:'Rank',type:'number',group:'Sorting'}
 ]}]}
}
async function portal(){
 const ids={},events={},location={hash:'#filters'},writes=[];
 let profileKey='one';
 const get=id=>ids[id]??=new Element('div');
 get('confirmBox').showModal=()=>{};
 get('confirmBox').addEventListener=(_,close)=>{get('confirmBox').returnValue='yes';close()};
 const document={getElementById:get,createElement:tag=>new Element(tag),createElementNS:(_,tag)=>new Element(tag)};
 const fetch=async(path,options)=>{
  const body=JSON.parse(options.body);
  if(path==='/session')return Response.json({profileKey,username:'Test'});
  if(path==='/connections')return Response.json({active:[],sources:[],builtins:[],warnings:[]});
  if(path==='/sources')return Response.json({entries:[]});
  if(path==='/metadata-settings')return Response.json(settings(2));
  assert.equal(path,'/release-settings');
  if(body.action==='load')return Response.json(settings(0));
  return new Promise(resolve=>writes.push({body,reply:(data,status=200)=>resolve(Response.json(data,{status}))}))
 };
 runInNewContext(readFileSync(join(__dirname,'portal.js'),'utf8'),{
  document,fetch,AbortSignal,structuredClone,location,navigator:{},localStorage:{getItem(){}},
  matchMedia:()=>({addEventListener(){}}),addEventListener:(name,fn)=>events[name]=fn,scrollTo(){},setTimeout(){}
 });
 await flush();
 const find=match=>get('view').find(match),field=()=>find(n=>n.tag==='input'&&n.type==='number');
 return {async switchProfile(){profileKey='two';await events.focus();await flush()},writes,field,button:text=>find(n=>n.textContent===text),note:()=>find(n=>n.role==='status').textContent,
  edit(value){field().value=value;field().oninput()},go(name){location.hash='#'+name;events.hashchange()}}
}

test('save keeps later edits and uses the server result as the discard baseline',async()=>{
 const p=await portal();
 p.edit(10);
 const saving=p.button('Save changes').onclick();
 p.edit(20);
 p.writes[0].reply(settings(9));
 await saving;
 assert.equal(p.field().value,20);
 assert.equal(p.note(),'Unsaved changes');
 assert.equal(p.button('Save changes').disabled,false);
 p.button('Discard').onclick();
 assert.equal(p.field().value,9);
});

test('pending save stays locked across a revert and navigation; retry sends only later edits',async()=>{
 const p=await portal();
 p.edit(10);
 const saving=p.button('Save changes').onclick();
 assert.deepEqual(p.writes[0].body,{action:'save',values:{books:{limit:10}}});
 p.edit(0);
 p.go('sorting');
 await flush();
 p.edit(5);
 for(const label of ['Save changes','Discard','Reset filters and sorting'])assert.equal(p.button(label).disabled,true,label);
 assert.equal(p.note(),'Saving …');
 p.writes[0].reply(settings(10));
 await saving;
 assert.equal(p.note(),'Unsaved changes');
 p.go('filters');
 assert.equal(p.field().value,0);
 const retry=p.button('Save changes').onclick();
 assert.deepEqual(p.writes[1].body.values,{books:{limit:0,rank:5}});
 p.writes[1].reply(settings(0,5));
 await retry;
 assert.equal(p.note(),'✓ Saved');
});

test('failed save unlocks the current screen without losing edits',async()=>{
 const p=await portal();
 p.edit(10);
 const saving=p.button('Save changes').onclick();
 p.go('sorting');
 p.edit(2);
 p.writes[0].reply({error:'Not saved'},500);
 await saving;
 assert.equal(p.note(),'Not saved');
 assert.equal(p.button('Save changes').disabled,false);
 assert.equal(p.field().value,2);
});

test('reset drops previous edits but keeps edits made while waiting',async()=>{
 const p=await portal();
 p.edit(10);
 const resetting=p.button('Reset filters and sorting').onclick();
 await flush();
 assert.deepEqual(p.writes[0].body,{action:'reset'});
 p.go('sorting');
 p.edit(4);
 assert.equal(p.button('Save changes').disabled,true);
 p.writes[0].reply(settings(0));
 await resetting;
 const saving=p.button('Save changes').onclick();
 assert.deepEqual(p.writes[1].body.values,{books:{rank:4}});
 p.writes[1].reply(settings(0,4));
 await saving;
});

test('late save from the previous profile cannot replace the new draft',async()=>{
 const p=await portal();
 p.edit(10);
 const saving=p.button('Save changes').onclick();
 await p.switchProfile();
 assert.equal(p.field().value,0);
 p.edit(3);
 p.writes[0].reply(settings(10));
 await saving;
 const next=p.button('Save changes').onclick();
 assert.deepEqual(p.writes[1].body.values,{books:{limit:3}});
 p.writes[1].reply(settings(3));
 await next;
});

test('review links back to unsaved sorting and only offers launch after saving',async()=>{
 const p=await portal();
 p.go('sorting');await flush();
 p.edit(3);
 p.go('review');await flush();
 assert.equal(p.button('Filters & sorting · Unsaved changes').href,'#sorting');
 assert.equal(p.button('Open web app →'),undefined);
 p.go('sorting');
 const saving=p.button('Save changes').onclick();
 p.go('review');
 assert.ok(p.button('Filters & sorting · Saving …'));
 p.writes[0].reply(settings(0,3));
 await saving;await flush();
 assert.equal(p.button('Open web app →').href,'/app');
 assert.ok(p.button('Rank'));
});

test('overview leads to setup or review without a direct launch link',async()=>{
 const p=await portal();
 p.go('overview');await flush();
 assert.equal(p.button('Templates →').href,'#templates');
 assert.equal(p.button('Review existing setup').href,'#review');
 assert.equal(p.button('Open web app →'),undefined);
});
