// Every comparison is relative to the last version both editors saw. Never
// infer a winner for two replacements of the same content.
import {canonicalReportRuns,reportBlockRuns,reportRunsText} from './report-rich-text.js';
const conflict=Symbol('conflict');
function equal(a,b) {
  if(Object.is(a,b))return true;
  if(!a || !b || typeof a!=='object'|| typeof b!=='object'||Array.isArray(a)!==Array.isArray(b))return false;
  const keys=Object.keys(a);
  return keys.length===Object.keys(b).length && keys.every(key=>Object.hasOwn(b,key)&&equal(a[key],b[key]));
}
function choose(base,local,remote) {
  if(equal(local,remote) || equal(remote,base))return local;
  if(equal(local,base))return remote;
  return conflict;
}
function fields(base,local,remote) {
  const result={};
  for(const key of new Set([base,local,remote].flatMap(Object.keys))) {
    const value=choose(base[key],local[key],remote[key]);
    if(value===conflict)return conflict;
    if(value!==undefined)result[key]=value;
  }
  return result;
}

// Compute a bounded diff of code points. Split edits around substantial
// unchanged passages. Large, ambiguous replacements stay a single edit.
function differences(before,after) {
  const edits=[];
  let budget=500000;
  function diff(i,end,j,limit) {
    while(i<end && j<limit && before[i]===after[j]){i++;j++;}
    while(i<end && j<limit && before[end-1]===after[limit-1]){end--;limit--;}
    if(i===end && j===limit)return;
    const work=(end-i)*(limit-j);
    if(work && work<=budget) {
      budget-=work;
      const lengths=new Uint16Array(limit-j+1);
      let best=0,x,y;
      for(let a=i;a<end;a++)for(let b=limit-1;b>=j;b--) {
        const n=lengths[b-j+1]=before[a]===after[b]?lengths[b-j]+1:0;
        if(n>best){best=n;x=a+1-n;y=b+1-n;}
      }
      if(best>=5) {
        diff(i,x,j,y);
        diff(x+best,end,y+best,limit);
        return;
      }
    }
    edits.push({start:i,end,from:j,to:limit});
  }
  diff(0,before.length,0,after.length);
  return edits;
}

export function mappedReportOffset(previous,next,offset) {
  if(previous===next)return offset;
  const before=Array.from(previous),after=Array.from(next);
  const pos=Array.from(previous.slice(0,offset)).length;
  let moved=pos;
  for(const edit of differences(before,after)) {
    if(edit.start>pos)break;
    if(pos<edit.end){moved=edit.from+Math.min(pos-edit.start,edit.to-edit.from);break;}
    moved+=edit.to-edit.from-(edit.end-edit.start);
  }
  return after.slice(0,moved).join('').length;
}

function characters(block) {
  const text=[],marks=[];
  for(const {text:value,...style} of reportBlockRuns(block)) {
    for(const char of value){text.push(char);marks.push(style);}
  }
  return {text,marks};
}
function changes(base,side) {
  const edits=differences(base.text,side.text);
  let start=0,delta=0;
  const marks=[];
  for(const edit of [...edits,{start:base.text.length}]) {
    for(let i=start;i<edit.start;i++)marks[i]=side.marks[i+delta];
    start=edit.end;
    delta=edit.to-edit.end;
  }
  return {marks,edits:edits.map(({start,end,from,to})=>({
    start,end,text:side.text.slice(from,to),marks:side.marks.slice(from,to)
  }))};
}
function combineRuns(blocks) {
  const [base,local,remote]=blocks.map(characters);
  const a=changes(base,local),b=changes(base,remote);
  const runs=[];
  function add(text,marks) {
    if(!runs.length || !equal(runs.at(-1).marks,marks))runs.push({text,marks});
    else runs.at(-1).text+=text;
  }
  let cursor=0,prior;
  const unchanged=end=>{
    for(;cursor<end;cursor++) {
      const marks=fields(base.marks[cursor],a.marks[cursor],b.marks[cursor]);
      if(marks===conflict)return false;
      add(base.text[cursor],marks);
    }
    return true;
  };
  for(const edit of [...a.edits,...b.edits].sort((x,y)=>x.start-y.start)) {
    if(equal(prior,edit))continue;
    if(edit.start<cursor || edit.start===prior?.start || !unchanged(edit.start))return conflict;
    // A deletion must not silently eat another author's formatting change.
    for(let i=edit.start;i<edit.end;i++) {
      const other=a.marks[i]??b.marks[i];
      if(other && !equal(other,base.marks[i]))return conflict;
    }
    edit.text.forEach((char,i)=>add(char,edit.marks[i]));
    prior=edit;cursor=edit.end;
  }
  if(!unchanged(base.text.length))return conflict;
  return runs.map(({text,marks})=>({text,...marks}));
}

function clean(block) {
  if(!block)return undefined;
  const {order,sourceClassification,...value}=block;
  if(value.richText?.every(run=>Object.keys(run).length===1))delete value.richText;
  if(value.listStyle==='bullet')delete value.listStyle;
  if(value.kind==='heading' && !value.headingLevel)value.headingLevel=1;
  return value;
}
function reconcileBlock(...blocks) {
  const normalized=blocks.map(clean);
  const value=choose(...normalized);
  if(value!==conflict)return blocks[normalized.indexOf(value)];
  if(!blocks.every(b=>b && b.kind===blocks[0].kind && ['paragraph','heading','list'].includes(b.kind) &&
    !b.derivedFrom && !b.notebookDocument))return conflict;
  const options=fields(...normalized.map(({text,items,richText,...rest})=>rest));
  if(options===conflict)return conflict;
  const merged=combineRuns(blocks);
  if(merged===conflict)return conflict;
  const list=options.kind==='list',paragraph=options.kind==='paragraph';
  let richText;
  try {richText=canonicalReportRuns(merged,{list,paragraph});}catch{return conflict;}
  const text=reportRunsText(richText);
  if(!text || text!==reportRunsText(merged))return conflict;
  const block={...options,sourceClassification:'user-authored'};
  if(list)block.items=text.split('\n');else block.text=text;
  if(richText.some(run=>Object.keys(run).length>1))block.richText=richText;
  return block;
}

function mergeOrder([original,local,remote],kept) {
  const existing=map=>[...map.keys()].filter(id=>kept.has(id)&&original.has(id));
  const base=existing(original);
  const order=choose(base,existing(local),existing(remote));
  if(order===conflict)return null;
  const additions=new Map(),seen=new Map();
  for(const side of [remote,local]) {
    let anchor=null;
    for(const id of side.keys()) {
      if(!kept.has(id))continue;
      if(original.has(id)){anchor=id;continue;}
      if(seen.has(id)) {
        if(seen.get(id)!==anchor)return null;
        continue;
      }
      seen.set(id,anchor);
      if(!additions.has(anchor))additions.set(anchor,[]);
      additions.get(anchor).push(id);
    }
  }
  return [...(additions.get(null)||[]),...order.flatMap(id=>[id,...(additions.get(id)||[])])];
}

export function mergeReportEdits(base,local,remote,resolve) {
  if(!base?.id || local.id!==base.id || remote.id!==base.id || base.version!==local.version || remote.version<=base.version)return null;
  const result={...remote};
  for(const key of ['title','introduction','reportDate','pageFormat','letterhead']) {
    let value=choose(base[key]??null,local[key]??null,remote[key]??null);
    if(value===conflict && key==='introduction') {
      const runs=combineRuns([base,local,remote].map(d=>({text:d.introduction||''})));
      if(runs!==conflict)value=reportRunsText(runs);
    }
    if(value===conflict && resolve) {
      const side=resolve(key,local[key],remote[key],base[key]);
      if(side==='local' || side==='remote')value=(side==='local'?local:remote)[key]??null;
    }
    if(value===conflict)return null;
    result[key]=value;
  }
  const maps=[base,local,remote].map(d=>new Map(d.blocks.map(b=>[b.id,b])));
  const blocks=new Map();
  for(const id of new Set(maps.flatMap(m=>[...m.keys()]))) {
    const [original,mine,theirs]=maps.map(m=>m.get(id));
    let block=reconcileBlock(original,mine,theirs);
    if(block===conflict && resolve && mine && theirs) {
      const side=resolve('block:'+id,mine,theirs,original);
      if(side==='local' || side==='remote')block=side==='local'?mine:theirs;
    }
    if(block===conflict)return null;
    if(block)blocks.set(id,block);
  }
  const order=mergeOrder(maps,blocks);
  if(!order || order.length!==blocks.size)return null;
  result.blocks=order.map(id=>blocks.get(id));
  return structuredClone(result);
}
export const canEditSharedReport=project=>!project?.sharedOnly ||
  ['project.edit','report.download'].every(permission=>project.sharedPermissions?.includes(permission));

function describeChange(value) {
  if(value==null)return 'None';
  if(typeof value==='string')return value;
  if(value.logo!==undefined)return [value.name,value.company,value.header,value.footer,value.orientation].filter(Boolean).join(' · ') || 'Letterhead';
  if(value.rows)return value.rows.map(row=>row.join('   |   ')).join('\n');
  return value.text || value.items?.join('\n') || value.label || value.kind || 'Empty paragraph';
}

export function reviewReportChanges({host,base,local,remote,apply}) {
  const differences=new Map();
  const possible=mergeReportEdits(base,local,remote,(key,mine,theirs,original)=>{
    differences.set(key,{mine,theirs,original});return 'local';
  });
  if(!possible || !differences.size)return false;
  const dialog=document.createElement('dialog');
  dialog.className='report-branding report-merge-dialog';
  dialog.setAttribute('aria-label','Review report changes');
  dialog.innerHTML=`<form><header><h2>Review changes</h2><button type="button">Cancel</button></header>
    <section><small class="wide">Choose a version for each conflict. Independent edits from both versions are included automatically.</small></section>
    <footer><button type="submit">Save combined report</button></footer></form>`;
  const choices=new Map();
  const describe={title:'Title',introduction:'Introduction',reportDate:'Report date',pageFormat:'Paper size',letterhead:'Branding'};
  let index=0;
  for(const [key,{mine,theirs,original}] of differences) {
    const heading=document.createElement('h3');
    heading.textContent=describe[key] || 'Passage '+(++index);
    const before=document.createElement('small');before.className='wide';before.textContent='Original · '+describeChange(original);
    const section=dialog.querySelector('section');section.append(heading,before);
    for(const [side,value] of [['local',mine],['remote',theirs]]) {
      const label=document.createElement('label');
      const button=document.createElement('input');
      button.type='radio';button.name=key;button.required=true;
      button.onchange=()=>choices.set(key,side);
      const title=document.createElement('strong');title.textContent=side==='local'?'My changes':'Saved changes';
      const text=document.createElement('span');text.textContent=describeChange(value);
      label.append(button,title,text);
      const image=value?.image || value?.logo;
      if(image) {
        const img=document.createElement('img');img.src=image;img.alt='Selected image';label.append(img);
      }
      if(value && typeof value==='object') {
        const {text:body,image,logo,rows,items,order,sourceClassification,...details}=value;
        const attributes=document.createElement('details');
        const summary=document.createElement('summary');summary.textContent='Formatting and details';
        const pre=document.createElement('pre');pre.textContent=JSON.stringify(details,null,2);
        attributes.append(summary,pre);label.append(attributes);
      }
      section.append(label);
    }
  }
  dialog.querySelector('button').onclick=()=>dialog.close();
  dialog.querySelector('form').onsubmit=e=>{
    e.preventDefault();
    const merged=mergeReportEdits(base,local,remote,key=>choices.get(key));
    if(!merged)return;
    dialog.close();apply(merged);
  };
  dialog.onkeydown=e=>e.stopPropagation();
  dialog.onclose=()=>dialog.remove();
  host.append(dialog);dialog.showModal();
  return true;
}
