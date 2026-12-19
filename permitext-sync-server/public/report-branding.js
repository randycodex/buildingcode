import {reportStarters,templateHeadings} from './report-templates.js';
// Rasterize in an isolated image element. SVG markup never enters the document.
export async function readLogo(file) {
  if (!file || !['image/png','image/jpeg','image/svg+xml'].includes(file.type) || file.size>8000000)
    throw Error('Choose a PNG, JPEG or SVG under 8 MB.');
  const url = URL.createObjectURL(file);
  try {
    const image = new Image();
    image.src = url;
    await image.decode();
    const canvas = document.createElement('canvas');
    for (let scale=Math.min(1,1200/image.naturalWidth,600/image.naturalHeight); scale*image.naturalWidth>=1; scale*=.75) {
      canvas.width = Math.max(1,Math.round(image.naturalWidth*scale));
      canvas.height = Math.max(1,Math.round(image.naturalHeight*scale));
      canvas.getContext('2d').drawImage(image,0,0,canvas.width,canvas.height);
      const png = canvas.toDataURL('image/png');
      if (png.length<295000) return png;
    }
    throw Error('Choose a smaller logo.');
  } finally {URL.revokeObjectURL(url);}
}

export function openReportBranding({current,library,save,apply,host,pageFormat,headings=[]}) {
  const dialog = document.createElement('dialog');
  dialog.className='report-branding';
  dialog.setAttribute('aria-label','Report branding and page setup');
  dialog.innerHTML = `<form>
    <header><h2>Branding & page setup</h2><button type="button" data-close aria-label="Close">×</button></header>
    <section>
      <label>Account template<select data-library></select></label>
      <label>Template name<input name="name" maxlength="100" placeholder="Company letterhead"></label>
      <div class="wide brand-tools"><label><input type="checkbox" data-default> Account default</label>
        <label><input type="checkbox" data-project-default> Default for this project</label>
        <button type="button" data-save>Save template</button><button type="button" data-delete>Delete</button></div>
      <details class="wide report-template-sections">
        <summary>Starting sections</summary>
        <label>Report type<select data-starter></select></label>
        <label>Headings, one per line<textarea data-headings rows="5"></textarea></label>
        <button type="button" data-copy-headings>Use this report’s headings</button>
        <small>Only empty reports receive these headings. Applying branding preserves existing writing.</small>
      </details>
      <h3>Company logo</h3>
      <small class="wide">Use a logo you have permission to share. Keep confidential details out of reports and templates.</small>
      <div class="wide brand-tools"><img alt="Company logo" hidden><label>Logo<input type="file" accept="image/png,image/jpeg,image/svg+xml"></label>
      <button type="button" data-remove>Remove logo</button></div>
      <label>Show on<select name="placement"><option value="header">Every header</option><option value="first">First page only</option><option value="footer">Every footer</option><option value="cover">Cover only</option><option value="none">Hide logo</option></select></label>
      <label>Alignment<select name="align"><option value="left">Left</option><option value="center">Center</option><option value="right">Right</option></select></label>
      <label>Height<select name="size"><option value="28">28 pt</option><option value="40">40 pt</option><option value="56">56 pt</option><option value="80">80 pt</option></select></label>
      <label>Spacing<select name="gap"><option value="8">8 pt</option><option value="16">16 pt</option><option value="24">24 pt</option></select></label>
      <h3>Company details</h3>
      <label>Company name<input name="company" maxlength="160"></label>
      <label>Accent color<input name="accent" type="color" value="#244661"></label>
      <label class="wide">Address<input name="address" maxlength="300"></label>
      <label>Email<input name="email" maxlength="150"></label>
      <label>Phone<input name="phone" maxlength="60"></label>
      <label>Website<input name="website" maxlength="160"></label>
      <label>License information<input name="license" maxlength="120"></label>
      <h3>Typography</h3>
      <label>Body font<select name="bodyFont"><option value="sans">Sans serif</option><option value="serif">Serif</option><option value="mono">Monospace</option></select></label>
      <label>Body size<select name="bodySize"><option>10</option><option>11</option><option>12</option><option>14</option></select></label>
      <label>Heading font<select name="headingFont"><option value="sans">Sans serif</option><option value="serif">Serif</option><option value="mono">Monospace</option></select></label>
      <label>Heading size<select name="headingScale"><option value="1">Standard</option><option value="0.9">Compact</option><option value="1.15">Large</option><option value="1.3">Extra large</option></select></label>
      <label class="wide"><input type="checkbox" name="coloredHeadings"> Use accent color for headings</label>
      <h3>Page layout</h3>
      <label class="wide">Paper size<select data-paper><option value="letter">Letter</option><option value="a4">A4</option><option value="legal">Legal</option><option value="tabloid">Tabloid</option></select></label>
      <label>Orientation<select name="orientation"><option value="portrait">Portrait</option><option value="landscape">Landscape</option></select></label>
      <label>Margins<select name="margin"><option value="54">0.75 in</option><option value="36">0.5 in</option><option value="72">1 in</option><option value="90">1.25 in</option></select></label>
      <label><input name="cover" type="checkbox"> Include cover page</label>
      <label><input name="numbers" type="checkbox" checked> Page numbers</label>
      <label>Cover label<input name="coverLabel" maxlength="120" placeholder="Project report"></label>
      <label>Project number<input name="projectNumber" maxlength="60"></label>
      <label class="wide">Header<input name="header" maxlength="180" placeholder="{project}"></label>
      <label class="wide">Footer<input name="footer" maxlength="180" placeholder="{number}   /   {date}"></label>
      <small class="wide">Use {title}, {project}, {number}, {date}, {page} or {pages} in the header and footer.</small>
    </section>
    <output role="status"></output>
    <footer><button type="button" data-reset>Restore standard layout</button><button type="button" data-close>Cancel</button><button type="submit">Apply to report</button></footer>
  </form>`;
  const find = selector=>dialog.querySelector(selector);
  const form=find('form'), select=find('[data-library]'), file=find('[type=file]'), img=find('img');
  const status=find('output'), defaultBox=find('[data-default]'),projectBox=find('[data-project-default]');
  const fields=[...form.querySelectorAll('[name]')];
  const starter=find('[data-starter]'),outline=find('[data-headings]'),paper=find('[data-paper]');
  starter.append(...Object.keys(reportStarters).map(name=>new Option(name,name)),new Option('Custom',''));
  const showSections=sections=>{
    starter.value=Object.keys(reportStarters).find(name=>reportStarters[name].join('\n')===sections.join('\n'))||'';
    outline.value=sections.join('\n');
  };
  starter.onchange=()=>{
    if(starter.value) {
      outline.value=reportStarters[starter.value].join('\n');
      if(!form.elements.namedItem('name').value)form.elements.namedItem('name').value=starter.value;
    }
  };
  outline.oninput=()=>{starter.value='';};
  find('[data-copy-headings]').disabled=!headings.length;
  find('[data-copy-headings]').onclick=()=>showSections(headings);
  let logo='', busy=false;
  const showLogo = value=>{
    logo=value;
    img.hidden=find('[data-remove]').hidden=!logo;
    if(logo) img.src=logo; else img.removeAttribute('src');
    file.value='';
  };
  const load = value=>{
    form.reset();
    select.replaceChildren(new Option('Current report',''),...library.templates.map(t=>new Option(t.name+(library.defaultName===t.name?' (default)':''),t.name)));
    select.value=library.templates.some(t=>t.name===value?.name) ? value.name : '';
    projectBox.checked=Boolean(select.value && library.projectDefault===select.value);
    defaultBox.checked=Boolean(select.value && library.defaultName===select.value);
    find('[data-delete]').disabled=!select.value;
    for(const el of fields) if(value?.[el.name]!=null) el[el.type==='checkbox'?'checked':'value']=value[el.name];
    const saved=library.templates.find(t=>t.name===select.value);
    showSections(value?.sections||saved?.sections||[]);
    paper.value=value?.paper||pageFormat||'letter';
    showLogo(value?.logo || '');
    status.textContent='';
  };
  const read = ()=>{
    const sections=templateHeadings(outline.value.split('\n').filter(line=>line.trim()));
    const value={logo,sections,paper:paper.value};
    for(const el of fields) value[el.name]=el.type==='checkbox'?el.checked:
      ['size','gap','margin','bodySize','headingScale'].includes(el.name)?Number(el.value):el.value.trim();
    if (logo && value.placement==='cover') value.cover=true;
    return value;
  };
  const run = async action=>{
    if(busy) return;
    busy=form.inert=true;
    status.textContent='';
    try {await action();}
    catch(error) {status.textContent=error.message;}
    finally {busy=form.inert=false;}
  };
  file.onchange=()=>run(async()=>{if(file.files[0]) showLogo(await readLogo(file.files[0]));});
  form.elements.placement.onchange=()=>{
    if(form.elements.placement.value==='cover')form.elements.cover.checked=true;
  };
  find('[data-remove]').onclick=()=>showLogo('');
  select.onchange=()=>load(library.templates.find(t=>t.name===select.value)||current);
  const update = removing=>run(async()=>{
    const item=read();
    const name=removing?select.value:item.name;
    if(!name) throw Error('Enter a template name.');
    if(removing && !confirm('Delete this account template? Existing reports will keep their branding.')) return;
    if(!removing && name!==select.value && library.templates.some(t=>t.name===name) && !confirm('Replace the existing template with this name?')) return;
    const templates=library.templates.filter(t=>t.name!==name);
    if(!removing) templates.push(item);
    const defaultName=!removing && defaultBox.checked ? name : library.defaultName===name?'':library.defaultName;
    const projectDefault=!removing && projectBox.checked ? name : library.projectDefault===name?'':library.projectDefault;
    library=await save({version:library.version,templates,defaultName,projectDefault});
    load(removing?current:library.templates.find(t=>t.name===name));
    status.textContent=removing?'Template deleted.':'Template saved to your account.';
  });
  find('[data-save]').onclick=()=>update(false);
  find('[data-delete]').onclick=()=>update(true);
  const finish = value=>{dialog.close();apply(value);};
  find('[data-reset]').onclick=()=>finish(null);
  for(const close of dialog.querySelectorAll('[data-close]')) close.onclick=()=>dialog.close();
  form.onsubmit=event=>{event.preventDefault(); void run(()=>finish(read()));};
  dialog.oncancel=event=>{if(busy)event.preventDefault();};
  dialog.onclose=()=>dialog.remove();
  dialog.addEventListener('keydown',event=>event.stopPropagation());
  load(current);
  host.append(dialog);
  dialog.showModal();
}
