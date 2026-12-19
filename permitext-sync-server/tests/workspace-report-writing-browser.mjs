// Run with PERMITEXT_UX_FIXTURE_URL from a disposable populated workspace.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {getDocument,OPS} from 'pdfjs-dist/legacy/build/pdf.mjs';
import {unzipSync,strFromU8} from 'fflate';
import {readFile} from 'node:fs/promises';
const fixture=new URL(process.env.PERMITEXT_UX_FIXTURE_URL);
assert.equal(fixture.hostname,'127.0.0.1');
assert.equal(fixture.pathname,'/fixture/start');
const {chromium}=await import(process.env.PLAYWRIGHT_MODULE_PATH||'playwright');
const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'});
const errors=[];
const title='Concurrent report '+randomUUID().slice(0,8);
const body=page=>page.locator('.report-writing-paper .ProseMirror');
async function session(colorScheme) {
  const page=await browser.newPage({viewport:{width:1680,height:1024},colorScheme,reducedMotion:'reduce'});
  page.setDefaultTimeout(8500);
  page.on('pageerror',error=>errors.push(error.message));
  await page.goto(fixture.href);
  await page.locator('#toggle-report').waitFor();
  return page;
}
async function open(page,name) {
  await page.locator('#toggle-report').click();
  await page.getByText('Synthetic Project 1',{exact:true}).first().click();
  await page.getByRole('button',{name:'Sources',exact:true}).waitFor();
  await page.locator('.report-list-choice').getByText(name,{exact:true}).or(page.locator('.report-list-choice').filter({hasText:name})).first().click();
  await body(page).waitFor();
  await page.waitForFunction(name=>document.querySelector('.report-writing-name')?.value===name,name);
}
async function seed(page,name,blocks) {
  const status=await page.evaluate(async ({title,blocks})=>{
    const {userID,sessionToken}=JSON.parse(localStorage.getItem('permitext:webAccount:v1'));
    const response=await fetch('/reports/drafts/save',{method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+sessionToken},
      body:JSON.stringify({auth:{accountUserID:userID},projectID:'performance-project-1',title,blocks,letterhead:null,expectedVersion:0,reportDate:new Date().toISOString()})});
    return response.status;
  },{title:name,blocks});
  assert.equal(status,201);
}
async function select(page,search) {
  await page.bringToFront();
  const p=body(page).locator('p').first();
  await p.click();
  await page.waitForFunction(()=>document.activeElement?.classList.contains('ProseMirror'));
  await page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
  const offset=(await p.innerText()).indexOf(search);
  assert.ok(offset>=0);
  await page.keyboard.press('Meta+ArrowLeft');
  for(let i=0;i<offset;i++)await page.keyboard.press('ArrowRight');
  for(let i=0;i<search.length;i++)await page.keyboard.press('Shift+ArrowRight');
  await page.waitForFunction(text=>getSelection().toString()===text,search);
  // Browser selectionchange is delivered once per frame, after the last key.
  await page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
}
async function waitForSave(page) {
  await page.waitForFunction(()=>document.querySelector('.report-save-indicator')?.textContent==='Saved');
}
async function replace(page,from,to) {
  await select(page,from);
  assert.equal(await page.evaluate(()=>getSelection().toString()),from);
  await page.keyboard.insertText(to);
  await page.waitForFunction(text=>document.querySelector('.report-writing-paper .ProseMirror').innerText.includes(text),to);
}
try {
  const [a,b]=await Promise.all([session('light'),session('dark')]);
  await seed(a,title,[{kind:'paragraph',id:'room',text:'The room with windows.'}]);
  await Promise.all([open(a,title),open(b,title)]);
  await select(a,'room');await a.keyboard.press('Meta+b');await body(a).locator('strong').waitFor();await waitForSave(a);
  await replace(b,'windows','two windows');await waitForSave(b);
  assert.equal(await body(b).locator('strong').innerText(),'room');
  assert.equal(await body(b).innerText(),'The room with two windows.');
  await b.keyboard.press('Meta+z');await waitForSave(b);
  assert.equal(await body(b).innerText(),'The room with windows.');
  assert.equal(await body(b).locator('strong').innerText(),'room');
  await replace(a,'room','studio');await waitForSave(a);
  await replace(b,'room','office');
  await b.locator('.report-review-conflict').click();
  const dialog=b.locator('.report-merge-dialog');
  assert.match(await dialog.innerText(),/studio/);
  assert.match(await dialog.innerText(),/office/);
  await dialog.getByText('My changes',{exact:true}).click();
  await dialog.getByText('Save combined report').click();
  await waitForSave(b);
  assert.equal(await body(b).innerText(),'The office with windows.');
  const pagesTitle='Pagination '+randomUUID().slice(0,8);
  const c=await session('light');
  const lines=(start,count)=>Array.from({length:count},(_,i)=>'Line '+(i+start)+' of this report.').join('\n');
  await seed(c,pagesTitle,[{id:'p1',kind:'paragraph',text:lines(1,25),richText:[{text:lines(1,25),textColor:'blue',fontFamily:'serif'}]},{id:'p2',kind:'paragraph',text:lines(26,28)}]);
  await open(c,pagesTitle);
  await c.locator('.report-writing-seam').first().waitFor();
  const measure=()=>c.evaluate(()=>{
    const root=document.querySelector(".report-writing-paper .ProseMirror");
    const paper=root.parentElement;
    const scale=paper.getBoundingClientRect().width/paper.offsetWidth;
    const seams=[...paper.querySelectorAll('.report-writing-seam')].map(el=>el.getBoundingClientRect().top);
    const walker=document.createTreeWalker(root,NodeFilter.SHOW_TEXT);
    const lines={};
    while(walker.nextNode()) {
      const text=walker.currentNode;
      if(!text.data.startsWith('Line '))continue;
      const range=document.createRange();range.selectNodeContents(text);
      const box=range.getBoundingClientRect();
      const page=1+seams.filter(y=>box.top>y).length;
      const y=(box.top-paper.getBoundingClientRect().top)/scale-(page-1)*1080;
      lines[text.data]={page,y};
    }
    return lines;
  });
  const paperLines=await measure();
  const download=c.waitForEvent('download');
  await c.getByRole('button',{name:'Export',exact:true}).click();
  await c.getByText('Export PDF',{exact:true}).click();
  const pdf=await getDocument({data:new Uint8Array(await readFile(await (await download).path())),disableFontFace:true}).promise;
  const expected={};
  for(let i=1;i<=pdf.numPages;i++) {
    const content=await (await pdf.getPage(i)).getTextContent();
    for(const item of content.items)if(item.str.startsWith('Line '))expected[item.str]=i;
  }
  await pdf.destroy();
  assert.equal(Object.keys(expected).length,53);
  for(const zoom of ['fit','75','125']) {
    await c.locator('.report-writing-zoom').selectOption(zoom);
    await c.evaluate(()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve))));
    const visible=await measure();
    assert.equal(Object.keys(visible).length,53);
    for(const [text,page] of Object.entries(expected)) {
      assert.equal(visible[text].page,page,text+' page at '+zoom);
      assert.ok(visible[text].y>=70 && visible[text].y<980,text+' printed outside writing area '+visible[text].y);
    }
  }
  assert.equal(paperLines['Line 26 of this report.'].page,1);
  await body(c).locator('p').first().click();
  await c.keyboard.press('Meta+a');
  await c.waitForFunction(()=>getSelection().toString().includes('Line 53 of this report.'));
  const clipboard=await body(c).evaluate(root=>{
    const clipboardData=new DataTransfer();
    for(const type of ['cut','paste'])root.dispatchEvent(new ClipboardEvent(type,{clipboardData,bubbles:true,cancelable:true}));
    return clipboardData.getData('text/plain');
  });
  assert.match(clipboard,/Line 1 of this report\.[\s\S]*Line 53 of this report\./);
  await body(c).locator('span[data-text-color=blue][data-font-family=serif]').first().waitFor();
  assert.equal(((await body(c).innerText()).match(/Line \d+ of this report\./g)||[]).length,53);
  await waitForSave(c);
  console.log('Two-page cut and paste preserved all lines, font and color.');
  const wrapTitle='Wrapping '+randomUUID().slice(0,8);
  const wrapped=await session('dark');
  const words=Array.from({length:1350},(_,i)=>'Test'+String(i).padStart(4,'0'));
  const text=words.join(' ');
  await seed(wrapped,wrapTitle,[{kind:'heading',id:'section',text:'Office planning'},
    {kind:'paragraph',id:'first',text:text.slice(0,1800).trim()},
    {kind:'paragraph',id:'second',text:text.slice(1800)}]);
  await open(wrapped,wrapTitle);
  await wrapped.locator('.report-writing-seam').first().waitFor();
  const firstWords=()=>body(wrapped).evaluate(root=>[...root.querySelectorAll('.report-writing-break')].map(gap=>gap.nextSibling?.textContent.trim().slice(0,8)));
  const pageStarts=await firstWords();
  const downloadWordWrap=wrapped.waitForEvent('download');
  await wrapped.getByRole('button',{name:'Export',exact:true}).click();
  await wrapped.getByText('Export PDF',{exact:true}).click();
  const document=await getDocument({data:new Uint8Array(await readFile(await (await downloadWordWrap).path())),disableFontFace:true}).promise;
  const breaks=[];
  for(let page=2;page<=document.numPages;page++) {
    const contents=await (await document.getPage(page)).getTextContent();
    breaks.push(contents.items.find(t=>t.str.includes('Test')).str.trim().slice(0,8));
  }
  await document.destroy();
  assert.deepEqual(pageStarts,breaks);
  await wrapped.setViewportSize({width:840,height:820});
  await wrapped.waitForFunction(()=>document.querySelector('.report-writing-paper').getBoundingClientRect().width<816);
  assert.deepEqual(await firstWords(),breaks);
  console.log('Natural wrapping after a heading and a partial page matches PDF, including on a narrow screen.');
  const tableTitle='Tables '+randomUUID().slice(0,8);
  const tablePage=await session('light');
  const rows=[['Space','Description'],...Array.from({length:70},(_,i)=>['Room '+(i+1),'Unit '+(i+1)])];
  await seed(tablePage,tableTitle,[{kind:'paragraph',id:'text',text:lines(1,12)},
    {kind:'documentElement',element:'table',id:'table',rows},{id:'last',kind:'paragraph',text:'Final paragraph'}]);
  await open(tablePage,tableTitle);
  await tablePage.locator('tr[data-decoration=header]').first().waitFor();
  const grid=await body(tablePage).evaluate(root=>{
    const tops=[...root.parentElement.querySelectorAll('.report-writing-seam')].map(s=>s.getBoundingClientRect().top);
    const pages=Array.from({length:tops.length+1},()=>[]);
    for(const row of root.querySelectorAll('tr:not([data-decoration=gap])')) {
      const {top,bottom}=row.getBoundingClientRect();
      if(tops.some(y=>top<y && bottom>y))throw Error('Table row crosses a page boundary');
      pages[tops.filter(y=>y<top).length].push(row.cells[0].innerText);
    }
    return pages;
  });
  const tableDownload=tablePage.waitForEvent('download');
  await tablePage.getByRole('button',{name:'Export',exact:true}).click();
  await tablePage.getByText('Export PDF',{exact:true}).click();
  const printed=await getDocument({data:new Uint8Array(await readFile(await (await tableDownload).path())),disableFontFace:true}).promise;
  const printedRows=[];
  for(let page=1;page<=printed.numPages;page++){
    const content=await (await printed.getPage(page)).getTextContent();
    printedRows.push(content.items.map(t=>t.str).filter(s=>s==='Space'||s.startsWith('Room ')));
  }
  await printed.destroy();
  assert.deepEqual(grid,printedRows);
  assert.equal(grid.flat().filter(s=>s.startsWith('Room ')).length,70);
  console.log('Multi-page table rows and repeated headers match the exported PDF.');
  const contentsPage=await session('dark');
  const contentsTitle=title+' contents';
  await seed(contentsPage,contentsTitle,[{kind:'documentElement',element:'contents',id:'toc'},
    {kind:'documentElement',element:'pageBreak',id:'break'},
    {kind:'heading',id:'target',text:'Planning',headingLevel:2}]);
  await open(contentsPage,contentsTitle);
  const entry=body(contentsPage).locator('.report-contents button');
  await entry.waitFor();
  assert.equal(await entry.textContent(),'Planning2');
  await entry.click();
  await contentsPage.waitForFunction(()=>!!getSelection().anchorNode?.parentElement?.closest('h2'));
  await contentsPage.keyboard.insertText('Office ');
  await entry.filter({hasText:'Office Planning'}).waitFor();
  await waitForSave(contentsPage);
  const contentsDownload=contentsPage.waitForEvent('download');
  await contentsPage.getByRole('button',{name:'Export',exact:true}).click();
  await contentsPage.getByText('Export PDF',{exact:true}).click();
  const contentsFile=await getDocument({data:new Uint8Array(await readFile(await (await contentsDownload).path())),disableFontFace:true}).promise;
  const tocPage=await contentsFile.getPage(1);
  assert.match((await tocPage.getTextContent()).items.map(i=>i.str).join(' '),/Office Planning\s+2/);
  const destination=(await tocPage.getAnnotations()).find(link=>link.dest).dest;
  assert.equal(await contentsFile.getPageIndex((await contentsFile.getDestination(destination))[0]),1);
  await contentsFile.destroy();
  await contentsPage.close();
  console.log('Contents update after a heading edit and jump to page two in the editor and PDF.');
  const studio=await session('light');
  const blankTitle='Letterhead '+randomUUID().slice(0,8);
  await seed(studio,blankTitle,[]);
  await open(studio,blankTitle);
  const branding=studio.locator('.report-writing-titlebar').getByText('Page setup');
  await branding.click();
  const dialogBrand=studio.locator('dialog.report-branding');
  await dialogBrand.locator('[name=company]').fill('Synthetic Studio');
  await dialogBrand.locator('[name=name]').fill('Studio letterhead');
  await dialogBrand.locator('[data-project-default]').check();
  await dialogBrand.locator('[type=file]').setInputFiles({name:'studio.svg',mimeType:'image/svg+xml',buffer:Buffer.from(
    '<svg xmlns="http://www.w3.org/2000/svg" width="128" height="48"><rect width="128" height="48" fill="#297382"/></svg>')});
  await dialogBrand.locator('img').waitFor();
  await dialogBrand.getByText('Starting sections').click();
  await dialogBrand.locator('[data-starter]').selectOption('Client memorandum');
  await dialogBrand.locator('[data-paper]').selectOption('a4');
  await dialogBrand.locator('[name=placement]').selectOption('cover');
  await dialogBrand.getByText('Save template').click();
  await dialogBrand.getByText('Template saved to your account.').waitFor();
  await dialogBrand.getByText('Apply to report').click();
  await waitForSave(studio);
  assert.deepEqual(await body(studio).locator('h1').allTextContents(),['Purpose','Background','Findings','Next steps']);
  assert.equal(await studio.locator('.report-writing-edge img').count(),1);
  await studio.getByRole('button',{name:'New report',exact:true}).click();
  await studio.waitForFunction(t=>document.querySelector('.report-writing-name').value!==t,blankTitle);
  await studio.locator('.report-writing-cover').waitFor();
  assert.equal(await studio.locator('.report-paper-size').inputValue(),'a4');
  assert.equal(await body(studio).locator('h1').count(),4);
  await body(studio).locator('p').first().click();
  await studio.keyboard.insertText('Existing authored content.');
  await waitForSave(studio);
  await branding.click();
  await dialogBrand.getByText('Starting sections').click();
  await dialogBrand.locator('[data-starter]').selectOption('Zoning analysis');
  await dialogBrand.getByText('Apply to report').click();
  await waitForSave(studio);
  assert.equal(await body(studio).locator('h1').count(),4);
  assert.ok((await body(studio).innerText()).includes('Existing authored content.'));
  for(const label of ['Export PDF','Export Word']) {
    const pending=studio.waitForEvent('download');
    await studio.getByRole('button',{name:'Export',exact:true}).click();
  await studio.getByText(label,{exact:true}).click();
    const bytes=new Uint8Array(await readFile(await (await pending).path()));
    if(label==='Export PDF') {
      const file=await getDocument({data:bytes,disableFontFace:true}).promise;
      assert.equal(file.numPages,2);
      for(const page of [1,2]){
        const sheet=await file.getPage(page);
        assert.equal(Math.round(sheet.view[2]),595);
        assert.equal((await sheet.getOperatorList()).fnArray.includes(OPS.paintImageXObject),page===1);
        if(page===2)assert.match((await sheet.getTextContent()).items.map(t=>t.str).join(' '),/Existing authored content/);
      }
      await file.destroy();
    } else {
      const zip=unzipSync(bytes);
      assert.match(strFromU8(zip['word/document.xml']),/Existing authored content/);
      assert.match(strFromU8(zip['word/header1.xml']),/Synthetic Studio/);
      assert.ok(Object.keys(zip).some(name=>name.startsWith('word/media/')));
    }
  }
  console.log('Account templates, project defaults, SVG upload, cover-only logo, A4 size and preservation of existing writing verified in Chrome and both exports.');
  assert.deepEqual(errors,[]);
  console.log('Writing view and exported PDF place all 53 lines on matching pages at fit, 75% and 125%.');
  console.log('Separate Chrome contexts verified concurrent formatting and typing, local-only undo and explicit conflict resolution.');
} finally {await browser.close();}
