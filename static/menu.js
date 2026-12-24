'use strict';
// The one menu of the app: a glass popover with sections, icons and check marks.
// glassMenu.open(anchor or {x,y,host}, [{title,items:[{label,hint,icon,checked,danger,disabled,action}]}], {label})
// Native selects stay in the page as state holders; pressing one opens this menu in place of the system list.
(()=>{
let box=null,anchor=null,typed='',typedAt=0;
const CHECK='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg>';
const make=(tag,cls,label)=>{const node=document.createElement(tag);if(cls)node.className=cls;if(label!=null)node.textContent=label;return node};

function close(refocus=false){
 if(!box)return;
 const old=box,from=anchor;box=anchor=null;
 from?.setAttribute?.('aria-expanded','false');
 if(old.matches(':popover-open'))old.hidePopover();
 old.remove();
 if(refocus)from?.focus?.({preventScroll:true})
}

// Below the button if there is room, else above it; always inside the window.
function place(from){
 // A dropdown is as wide as its button.
 if(from.classList?.contains('pickerButton'))box.style.width=box.style.maxWidth=Math.min(from.offsetWidth,innerWidth-20)+'px';
 const gap=8,edge=10,width=box.offsetWidth,rect=from.getBoundingClientRect?.()||{left:from.x,right:from.x,top:from.y,bottom:from.y,width:0};
 const below=innerHeight-rect.bottom-gap-edge,above=rect.top-gap-edge,up=below<Math.min(box.scrollHeight,240)&&above>below;
 box.style.maxHeight=Math.max(120,Math.min(up?above:below,520))+'px';
 const onRight=rect.left+rect.width/2>innerWidth/2&&rect.width;
 const left=Math.max(edge,Math.min(onRight?rect.right-width:rect.left,innerWidth-width-edge));
 const top=up?Math.max(edge,rect.top-gap-box.offsetHeight):Math.min(rect.bottom+(rect.width?gap:0),innerHeight-edge-box.offsetHeight);
 box.style.left=left+'px';box.style.top=Math.max(edge,top)+'px';
 box.style.transformOrigin=(rect.left+rect.width/2-left)+'px '+(up?'100%':'0')
}

function open(from,sections,{label='Menu',search=false}={}){
 const again=box&&anchor===from;close();
 if(again)return;
 anchor=from.nodeType?from:null;
 box=make('div','glassMenu');box.setAttribute('role','menu');box.setAttribute('aria-label',label);box.tabIndex=-1;
 for(const section of sections){
   if(!section?.items?.length)continue;
   const group=make('div','menuGroup');group.setAttribute('role','group');
   if(section.title){group.append(make('div','menuTitle',section.title));group.setAttribute('aria-label',section.title)}
   const checks=section.items.some(item=>item.checked!=null);
   for(const item of section.items){
     const row=make('button','menuRow'+(item.danger?' danger':''));row.type='button';row.tabIndex=-1;
     row.setAttribute('role',item.checked!=null?'menuitemradio':'menuitem');
     if(checks){const mark=make('span','menuCheck');if(item.checked)mark.innerHTML=CHECK;row.append(mark)}
     if(item.checked!=null)row.setAttribute('aria-checked',!!item.checked);
     const words=make('span','menuWords');words.append(make('span','',item.label));
     if(item.hint)words.append(make('small','',item.hint));
     row.append(words);
     if(item.icon){const icon=make('span','menuIcon');icon.append(glyph(item.icon));row.append(icon)}
     row.disabled=!!item.disabled;
     row.onclick=e=>{e.stopPropagation();close(true);item.action?.()};
     group.append(row)
   }
   box.append(group)
 }
 let field=null;
 if(search){
   field=make('input','menuSearch');field.type='search';field.placeholder='Search';field.setAttribute('aria-label','Search '+label);
   field.inputMode=sections.every(s=>s.items.every(i=>!isNaN(i.label.split(' ').pop())))?'decimal':'search';
   field.oninput=()=>{
     const words=field.value.trim().toLowerCase();
     for(const row of box.querySelectorAll('.menuRow'))row.hidden=!row.querySelector('.menuWords').textContent.toLowerCase().includes(words);
     for(const group of box.querySelectorAll('.menuGroup'))group.hidden=!group.querySelector('.menuRow:not([hidden])')
   };
   field.onkeydown=e=>{if(e.key==='Enter'){e.preventDefault();box.querySelector('.menuRow:not([hidden]):not(:disabled)')?.click()}};
   box.prepend(field)
 }
 // A modal dialog makes everything outside of it inert, so the menu lives inside the dialog.
 (from.host||anchor?.closest('dialog[open]')||document.body).append(box);
 if(box.showPopover){box.popover='manual';box.showPopover()}
 place(from);anchor?.setAttribute('aria-expanded','true');
 const chosen=box.querySelector('[aria-checked=true]'),start=chosen||box.querySelector('.menuRow:not(:disabled)');
 // On touch screens the keyboard opens only when the field is pressed.
 if(field&&matchMedia('(pointer:fine)').matches)field.focus({preventScroll:true});else if(!field)start?.focus({preventScroll:true});
 (field?chosen:start)?.scrollIntoView({block:'nearest'})
}

const rows=()=>[...box.querySelectorAll('.menuRow:not(:disabled):not([hidden])')];
addEventListener('keydown',e=>{
 if(!box)return;
 const list=rows(),at=list.indexOf(document.activeElement);
 const focus=index=>{const row=list[(index+list.length)%list.length];row?.focus();row?.scrollIntoView({block:'nearest'})};
 if(document.activeElement?.classList.contains('menuSearch')&&!['Escape','Tab','ArrowDown','ArrowUp'].includes(e.key)){return}
 if(e.key==='Escape'||e.key==='Tab')close(true);
 else if(e.key==='ArrowDown')focus(at+1);
 else if(e.key==='ArrowUp')focus(at<0?list.length-1:at-1);
 else if(e.key==='Home')focus(0);
 else if(e.key==='End')focus(list.length-1);
 else if(e.key.length===1&&e.key!==' '&&!e.metaKey&&!e.ctrlKey){
   typed=Date.now()-typedAt>700?e.key:typed+e.key;typedAt=Date.now();
   list.find(row=>row.querySelector('.menuWords').textContent.toLowerCase().startsWith(typed.toLowerCase()))?.focus()
 }else{e.stopPropagation();return}
 e.preventDefault();e.stopPropagation()
},true);
// A press outside only closes the menu; it does not also press what is below.
let swallow=false;
document.addEventListener('pointerdown',e=>{
 swallow=false;
 if(!box||box.contains(e.target))return;
 swallow=!(anchor&&anchor.contains(e.target));
 if(swallow){close();e.preventDefault();e.stopPropagation()}
},true);
document.addEventListener('click',e=>{if(swallow){swallow=false;e.preventDefault();e.stopPropagation()}},true);
for(const name of ['wheel','touchmove'])addEventListener(name,e=>{if(box&&!box.contains(e.target))close()},{passive:true,capture:true});
addEventListener('scroll',e=>{if(box&&anchor&&!box.contains(e.target)&&e.target!==box){const r=anchor.getBoundingClientRect();if(r.bottom<0||r.top>innerHeight)close()}},true);
addEventListener('resize',()=>{if(!document.activeElement?.classList.contains('menuSearch'))close()});
document.addEventListener('close',()=>close(),true);

// Native selects ---------------------------------------------------------------------------
const pick=(select,option)=>{
 if(select.value===option.value&&option.selected)return;
 select.value=option.value;
 select.dispatchEvent(new Event('input',{bubbles:true}));select.dispatchEvent(new Event('change',{bubbles:true}))
};
function openSelect(select){
 const item=option=>({label:option.textContent,checked:option.selected,disabled:option.disabled,action:()=>pick(select,option)});
 const sections=[];let loose=null;
 for(const child of select.children){
   if(child.hidden)continue;
   if(child.tagName==='OPTGROUP'){loose=null;sections.push({title:child.label,items:[...child.children].filter(o=>!o.hidden).map(item)})}
   else{if(!loose)sections.push(loose={items:[]});loose.items.push(item(child))}
 }
 open(select,sections,{label:select.getAttribute('aria-label')||select.closest('label')?.firstChild?.textContent?.trim()||'Options'})
}
const selectAt=e=>{const select=e.target.closest?.('select');return select&&!select.disabled&&!select.multiple&&!(select.size>1)?select:null};
// In the settings the whole row opens its choices.
document.addEventListener('click',e=>{
 const select=!e.target.closest?.('select')&&e.target.closest?.('label.prefRow')?.querySelector('select');
 if(select&&!select.disabled){e.preventDefault();openSelect(select)}
});
let touchAt=null,openedAt=0;
document.addEventListener('mousedown',e=>{
 const select=e.button===0&&selectAt(e);if(!select)return;
 e.preventDefault();
 if(Date.now()-openedAt<500)return;// the mouse event that follows a tap
 select.focus({preventScroll:true});openSelect(select)
},true);
document.addEventListener('touchstart',e=>{const t=e.touches[0];touchAt=selectAt(e)?{x:t.clientX,y:t.clientY}:null},{passive:true,capture:true});
document.addEventListener('touchend',e=>{
 const select=selectAt(e),t=e.changedTouches[0];
 if(!select||!touchAt||Math.hypot(t.clientX-touchAt.x,t.clientY-touchAt.y)>10)return;
 e.preventDefault();openedAt=Date.now();openSelect(select)
},{passive:false,capture:true});
document.addEventListener('keydown',e=>{
 const select=!box&&selectAt(e);
 if(select&&['Enter',' ','ArrowDown','ArrowUp'].includes(e.key)){e.preventDefault();e.stopPropagation();openSelect(select)}
},true);

// Chromium alone can bend a backdrop with an SVG filter.
if(navigator.userAgentData?.brands?.some(brand=>brand.brand==='Chromium'))document.documentElement.classList.add('refracts');
window.glassMenu={open,close,openSelect,get visible(){return !!box}}
})();
