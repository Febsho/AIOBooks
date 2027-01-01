const {readFileSync}=require('node:fs');
const {join}=require('node:path');
const assert=require('node:assert/strict');
const {test}=require('node:test');
const {runInNewContext}=require('node:vm');

const source=readFileSync(join(__dirname,'media.js'),'utf8');
const grouping=source.slice(source.indexOf('function groupChapters('),source.indexOf('const seriesAction='));
const library=source.slice(source.indexOf('const libraryText='),source.indexOf('const libraryPreference='));
function render(value,view){
 const chapter={id:'series',title:'Étoile',author:'Müller'};
 const collection=[{id:'a',kind:'manga',title:'One',chapter},{id:'b',kind:'manga',title:'Two',chapter},
   {id:'c',kind:'ebook',title:'Zoo'}];
 const noop=()=>{};
 const children=[];
 const by=()=>({value,children:[],dataset:{},replaceChildren:noop,append:row=>children.push(row)});
 runInNewContext(grouping+library+';drawLibrary()',{
   collection,seriesFolders:[{id:'series',chapters:['b','a']}],navigator:{onLine:false},
   by,arrangeLibrary:noop,drawWishlist:noop,libraryFeatures:{collectionRow:noop},
   window:{},filter:'',profilePrefs:{library:()=>({view,sort:'title'})},
   Option:class {},titleVersions:{single:rows=>rows},quantity:noop,
   libraryCard:item=>item,text:(_,title)=>title
 });
 return children
}

test('mixed library separates manga and keeps user chapter order',()=>{
 for(const view of ['grid','list']){
   const rows=render('',view);
   assert.deepEqual(rows.map(row=>row.id||row),['c','Manga · 1','series']);
   assert.equal(rows[2].chapters.map(row=>row.id).join(','),'b,a')
 }
});
test('series search combines author, title and chapter in any order',()=>{
 const rows=render('muller  two ETOILE','grid');
 assert.deepEqual(rows.map(row=>row.id),['series']);
 assert.equal(rows[0].chapters.length,2)
});
