export const reportElementLabels={pageBreak:'Page break',rule:'Horizontal line',logo:'Company logo',contents:'Table of contents',table:'Table',image:'Image'};

export function normalizeReportElement(block) {
  if(typeof block.element!=='string' || !Object.hasOwn(reportElementLabels,block.element)) throw Error('Choose a report element.');
  const result={element:block.element,label:reportElementLabels[block.element]};
  if(block.element==='table') {
    if(!Array.isArray(block.rows) || !block.rows.length || block.rows.length>100 ||
        !Array.isArray(block.rows[0]) || !block.rows[0].length || block.rows[0].length>12) throw Error('Tables support up to 100 rows and 12 columns.');
    result.rows=block.rows.map(row=>{
      if(!Array.isArray(row) || row.length!==block.rows[0].length) throw Error('Use the same number of cells in every row.');
      return row.map(cell=>{
        if(typeof cell!=='string' || cell.length>2000) throw Error('Limit table cells to 2,000 characters.');
        return cell;
      });
    });
  }
  if(block.element==='image') {
    if(typeof block.image!=='string' || block.image.length>300000 || !/^data:image\/png;base64,iVBORw0KGgo[A-Za-z0-9+/]+=*$/.test(block.image))
      throw Error('Choose a smaller image.');
    result.image=block.image;
    result.caption=String(block.caption||'').slice(0,250);
  }
  return result;
}

export function renderReportElement(host,block,draft) {
  const {element}=block;
  host.classList.add('report-writing-element');
  if(element==='contents') {
    const list=document.createElement('ol');
    list.className='report-contents';
    host.append(list);
  } else if(element==='table') {
    const table=document.createElement('table');
    for(const row of block.rows) {
      const tr=table.insertRow();
      for(const text of row) tr.insertCell().textContent=text;
    }
    host.append(table);
  } else if(element==='logo'||element==='image') {
    const src=element==='image'?block.image:draft.letterhead?.logo;
    if(!src) return;
    const img=document.createElement('img');img.src=src;img.alt=block.caption || block.label;
    if(element==='logo') {
      img.style.height=draft.letterhead.size+'pt';
      img.style.objectPosition=draft.letterhead.align;
    }
    host.append(img);
    if(block.caption) host.append(document.createTextNode(block.caption));
  } else if(element==='rule') host.append(document.createElement('hr'));
}

export function editReportTable(host,block,apply) {
  const dialog=document.createElement('dialog');dialog.className='report-branding report-table-dialog';
  dialog.innerHTML=`<form><header><h2>Table</h2><button type="button" data-close>Cancel</button></header>
    <section><div class="wide brand-tools"><button type="button" data-row>Add row</button><button type="button" data-column>Add column</button>
    <button type="button" data-less-row>Remove last row</button><button type="button" data-less-column>Remove last column</button></div>
    <small class="wide">Paste tab-separated cells from a spreadsheet. The first row is the header.</small>
    <div class="wide" style="overflow:auto"><table></table></div></section>
    <footer><button type="submit">Apply table</button></footer></form>`;
  const table=dialog.querySelector('table');
  let rows=structuredClone(block?.rows || [['','',''],['','',''],['','','']]);
  const paint=()=>{
    table.replaceChildren();
    rows.forEach((row,r)=>{
      const tr=table.insertRow();
      row.forEach((value,c)=>{
        const input=document.createElement('input');input.maxLength=2000;input.value=value;
        input.setAttribute('aria-label','Row '+(r+1)+' column '+(c+1));
        input.oninput=()=>rows[r][c]=input.value;
        input.onpaste=event=>{
          const text=event.clipboardData.getData('text/plain');
          if(!text.includes('\t'))return;
          event.preventDefault();
          const cells=text.trimEnd().split(/\r?\n/).map(line=>line.split('\t'));
          const width=Math.max(rows[0].length,...cells.map(line=>line.length+c));
          if(width>12 || cells.length+r>100 || cells.some(line=>line.some(v=>v.length>2000))) {
            window.alert('Paste up to 100 rows, 12 columns and 2,000 characters per cell.');return;
          }
          while(rows.length<cells.length+r) rows.push([]);
          for(const line of rows) while(line.length<width) line.push('');
          cells.forEach((line,i)=>line.forEach((value,j)=>rows[r+i][c+j]=value));
          paint();
        };
        tr.insertCell().append(input);
      });
    });
  };
  for(const [key,action] of Object.entries({row:()=>rows.length<100 && rows.push(Array(rows[0].length).fill('')),
    column:()=>rows[0].length<12 && rows.forEach(row=>row.push('')),
    'less-row':()=>rows.length>1 && rows.pop(),'less-column':()=>rows[0].length>1 && rows.forEach(row=>row.pop())})) {
    dialog.querySelector('[data-'+key+']').onclick=()=>{action();paint();};
  }
  dialog.querySelector('[data-close]').onclick=()=>dialog.close();
  dialog.querySelector('form').onsubmit=e=>{e.preventDefault();dialog.close();apply(rows);};
  dialog.onclose=()=>dialog.remove();
  dialog.onkeydown=e=>e.stopPropagation();
  paint();host.append(dialog);dialog.showModal();
}

export function chooseReportEvidence(host,sources,compare,accept) {
  const dialog=document.createElement('dialog');dialog.className='report-branding';
  dialog.innerHTML=`<form><header><h2></h2><button type="button">Cancel</button></header><section></section>
    <output role="status"></output><footer><button type="submit">Insert</button></footer></form>`;
  dialog.querySelector('h2').textContent=compare?'Compare saved passages':'Insert code citation';
  const section=dialog.querySelector('section'),output=dialog.querySelector('output'),submit=dialog.querySelector('[type=submit]');
  const options=sources.filter(s=>s.kind==='evidence' && s.sectionID && !s.unavailableReason);
  const controls=[];
  for(const title of compare?['Left column','Right column']:['Saved passage']) {
    const label=document.createElement('label');label.className='wide';label.textContent=title;
    const select=document.createElement('select');
    options.forEach((s,i)=>select.append(new Option(s.label,i)));
    select.selectedIndex=controls.length;controls.push(select);label.append(select);section.append(label);
  }
  const info=document.createElement('small');info.className='wide';section.append(info);
  info.textContent=compare?'Insert a table with the citations and text of both passages. This copy will stay as inserted.':'The citation links to its section in Per Codes.';
  if(options.length<controls.length) {
    output.textContent=compare?'Save at least two code passages in this project.':'Save a passage in this project first.';
    submit.disabled=true;
  }
  dialog.querySelector('form').onsubmit=async e=>{
    e.preventDefault();
    if(submit.disabled)return;
    const selected=controls.map(c=>options[c.selectedIndex]);
    if(selected.length===2 && selected[0]===selected[1]) {output.textContent='Choose two different passages.';return;}
    submit.disabled=true;
    try {
      const commit=await accept(selected);
      if(dialog.open) {dialog.close();commit();}
    } catch(error){output.textContent=error.message;submit.disabled=false;}
  };
  dialog.onkeydown=e=>e.stopPropagation();
  dialog.querySelector('button').onclick=()=>dialog.close();
  dialog.onclose=()=>dialog.remove();host.append(dialog);dialog.showModal();
}
