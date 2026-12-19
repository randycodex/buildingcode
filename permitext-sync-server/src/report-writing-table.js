import {computeReportTableWidths} from '../public/report-table-layout.js';

const measurements=new WeakMap();
const px=pt=>pt*4/3;

// Authored tables are non-editable node views. Only adjust their rendered
// grid, leaving the document's rows and the user's current selection intact.
export function planWritingTable(dom,block,contentWidth,capacity,used,pageHeight) {
  const table=dom.querySelector('table');
  const rows=[...table.rows].filter(r=>!r.dataset.decoration);
  const columns=block.rows[0].length,padding=columns>=7?3:5;
  const ready=document.fonts.check('8pt "Permitext Document"');
  const key=contentWidth+':'+ready;
  if(measurements.get(table)!==key) {
    const cells=block.rows.map((row,r)=>row.map((text,c)=>({row:r,column:c,colSpan:1,content:[{text}]})));
    const context=document.createElement('canvas').getContext('2d');
    const sizeAt=size=>computeReportTableWidths(cells,columns,contentWidth,padding,(text,row)=>{
      context.font=(row===0?'bold ':'')+size+'pt "Permitext Document",sans-serif';
      return context.measureText(text).width*3/4;
    });
    let size=8,sizing=sizeAt(size);
    if(!sizing.fits){size=7;sizing=sizeAt(size);}
    const group=document.createElement('colgroup');
    for(const w of sizing.widths) {
      const col=document.createElement('col');col.style.width=w/contentWidth*100+'%';group.append(col);
    }
    table.querySelector('colgroup')?.remove();table.prepend(group);
    table.style.fontSize=size+'pt';
    table.style.setProperty('--table-padding',padding+'pt');
    table.style.setProperty('--table-leading',size*1.3+'pt');
    measurements.set(table,key);
  }
  const scale=table.getBoundingClientRect().width/(px(contentWidth));
  const heights=rows.map(row=>row.getBoundingClientRect().height/scale);
  const total=heights.reduce((a,b)=>a+b,0);
  const limit=capacity-px(2);
  const first=heights[0]+(heights[1]||0);
  const startFresh=used>0 && used+(total<=limit?total:first)>limit;
  if(startFresh)used=0;
  let overflow=0;
  const breaks=[];
  for(let i=0;i<heights.length;i++) {
    if(i>1 && used+heights[i]>limit) {
      breaks.push({row:i,height:pageHeight-used});
      overflow++;
      used=heights[0];
    }
    used+=heights[i];
  }
  const signature=JSON.stringify(breaks);
  if(table.dataset.breaks!==signature) {
    table.querySelectorAll('tr[data-decoration]').forEach(el=>el.remove());
    for(const {row,height} of breaks) {
      const spacer=document.createElement('tr');spacer.dataset.decoration='gap';spacer.setAttribute('aria-hidden','true');
      const cell=spacer.insertCell();cell.colSpan=columns;cell.style.height=height+'px';
      const header=rows[0].cloneNode(true);header.dataset.decoration='header';header.setAttribute('aria-hidden','true');
      rows[row].before(spacer,header);
    }
    table.dataset.breaks=signature;
  }
  return {used,overflow,startFresh};
}
