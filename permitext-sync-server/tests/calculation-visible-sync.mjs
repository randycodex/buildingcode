import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
import {calculationProjectSync} from '../public/calculation-project-sync.js';

const source = await readFile(new URL('../public/app.js',import.meta.url),'utf8');
const from = source.indexOf('function visibleCalculation(');
const context = vm.createContext({document:{visibilityState:'visible'},window:{innerWidth:800,innerHeight:600}});
vm.runInContext(source.slice(from,source.indexOf('\n}',from)+2),context);
const rect = {width:300,height:100,left:40,right:340,top:10,bottom:110};
const view = {card:{isConnected:true,getBoundingClientRect:()=>rect}};
const visible = () => context.visibleCalculation(view);
assert.equal(visible(),true);
view.intersecting=false;assert.equal(visible(),false);
view.intersecting=true;rect.left=900;assert.equal(visible(),false);
rect.left=40;context.document.visibilityState='hidden';assert.equal(visible(),false);
context.document.visibilityState='visible';
let timer, merges=0, requests=[], records=[];
const original=globalThis.setTimeout;
try {
  globalThis.setTimeout = callback => {timer=callback;return 1;};
  const controller=calculationProjectSync({projectID:'p',visible,isCurrent:()=>true,
    store:{projectRecords:()=>records,pending:()=>[],merge:(_,rows)=>{merges++;records=rows;}},
    request:async (_,body)=>{
      requests.push(body);
      return body.knownRevision==='v1' ? {unchanged:true,revision:'v1'} :
        {revision:'v1',calculations:[{id:'a',serverVersion:1}]};
    }});
  await controller.refresh();
  assert.equal(merges,1);
  view.intersecting=false;
  timer();
  assert.equal(requests.length,1,'a scheduled check must recheck visibility');
  view.intersecting=true;
  await controller.refresh();
  assert.equal(requests[1].knownRevision,'v1');
  assert.equal(merges,1,'unchanged calculations are not remerged');
  records=[];
  await controller.refresh();
  assert.equal(merges,2,'local eviction requires full recovery');
  controller.dispose();
} finally { globalThis.setTimeout=original; }

{
  let delay, callback, calls=0, interval=30000;
  globalThis.setTimeout=(fn,ms)=>{callback=fn;delay=ms;return 1;};
  try {
    const sync=calculationProjectSync({projectID:'p',visible:()=>true,isCurrent:()=>true,
      store:{pending:()=>[]},interval:()=>interval,
      request:async()=>{if(++calls===1)throw Error('offline');return {unchanged:true};}});
    await sync.refresh();
    assert.equal(delay,60000);
    await sync.refresh();
    assert.equal(delay,30000);
    interval=0;callback();
    assert.equal(calls,2,'A paused server policy cancels even an already scheduled check');
    sync.dispose();
  } finally {globalThis.setTimeout=original;}
}
