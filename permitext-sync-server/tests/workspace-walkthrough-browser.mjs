// Exercise the shipped UI against a disposable, local synthetic project.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {fileURLToPath} from 'node:url';
const {chromium}=await import(process.env.PLAYWRIGHT_MODULE_PATH || 'playwright');
const fixture=spawn(process.execPath,[fileURLToPath(new URL('./populated-workspace-performance-fixture.mjs',import.meta.url)),
  '--port',process.env.PERMITEXT_WALKTHROUGH_PORT || '8946','--profile','small','--keep-alive','true','--research-workflow','true','--research-history','true'],{stdio:['ignore','pipe','pipe']});
let browser, page;
const errors=[];
try {
  const start=await new Promise((resolve,reject)=>{
    let output='';
    const timer=setTimeout(()=>reject(Error('Fixture startup timeout')),30000);
    fixture.stdout.on('data',chunk=>{
      output+=chunk;
      const match=output.match(/POPULATED_FIXTURE_READY (http[^\s]+)/);
      if(match){clearTimeout(timer);resolve(match[1]);}
    });
    fixture.stderr.on('data',chunk=>console.error(String(chunk).slice(-360)));
    fixture.once('exit',code=>{clearTimeout(timer);reject(Error('Fixture exited '+code));});
  });
  browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'});
  const origin=new URL(start).origin;
  for (const [width,colorScheme] of [[2048,'light'],[2200,'dark']]) {
    page=await browser.newPage({viewport:{width,height:980},colorScheme,serviceWorkers:'block'});
    page.setDefaultTimeout(7800);
    page.on('pageerror',error=>errors.push(error.message));
    await page.route(url=>url.origin!==origin,route=>route.abort());
    await page.goto(start);
    const menu=page.locator('#workspace-actions');
    if(!(await menu.innerText()).includes('Synthetic Project 1')){
      await menu.click();
      await page.getByRole('menuitemradio',{name:/Synthetic Project 1$/}).click();
    }
    await menu.filter({hasText:'Synthetic Project 1'}).waitFor();
    if(colorScheme==='light') {
      await page.locator('#toggle-notebook').click();
      const note=page.getByRole('button',{name:'Synthetic Note 2',exact:true});
      if(!(await note.isVisible()) && await page.getByRole('button',{name:'List',exact:true}).isVisible())
        await page.getByRole('button',{name:'List',exact:true}).click();
      await note.click();
      const body=page.getByRole('textbox',{name:'Note body'});
      await body.waitFor();
      await page.locator('#toggle-search').click();
      const search=page.getByRole('searchbox',{name:/Search codes/}).first();
      await search.fill('BC 1004.1');
      await search.press('Enter');
      await page.getByRole('button',{name:'Expand Building Code results'}).first().click();
      await page.getByRole('button',{name:/^1\.1004\.1 Design/}).first().click();
      const passage=page.locator('.is-source-target .rbox').first();
      await passage.waitFor();
      await passage.scrollIntoViewIfNeeded();
      const rect=await passage.boundingBox();
      await page.mouse.move(rect.x+2,rect.y+8);
      await page.mouse.down();
      await page.mouse.move(rect.x+275,rect.y+55,{steps:15});
      await page.mouse.up();
      const exact=await page.evaluate(()=>getSelection().toString().trim().slice(0,18));
      assert.ok(exact.length>4,'Select an excerpt from Reader');
      await page.getByRole('button',{name:/^Add to (Note|Synthetic Note)/i}).first().click();
      const dialog=page.getByRole('alertdialog',{name:'Add to Note'});
      const destination=dialog.getByRole('combobox',{name:'Destination Note'});
      assert.equal(await destination.locator('option:checked').textContent(),'Current · Synthetic Note 2');
      assert.ok(await destination.locator('option').count()>=5);
      await dialog.getByRole('button',{name:'Add to Note',exact:true}).click();
      await body.getByText(exact,{exact:false}).first().waitFor();
      console.log('Confirmed Reader excerpt in the selected open Note.');
    }
    await page.locator('#toggle-report').click();
    const report=page.locator('.report-screen:visible');
    const toggle=name=>report.getByRole('button',{name,exact:true});
    await toggle('Sources').waitFor();
    const paper=report.locator('.report-writing-paper');
    await paper.waitFor();
    const rails=['Sources','Outline','Reports'];
    async function setRail(name,show) {
      const button=toggle(name);
      if(await button.getAttribute('aria-expanded')===String(show))return;
      await button.click();
      await report.locator('.is-sidebar-toggling').waitFor({state:'detached'});
      assert.equal(await button.getAttribute('aria-expanded'),String(show));
    }
    for(const rail of rails)await setRail(rail,false);
    const sample=()=>report.evaluate(root=>{
      const sizes=[];
      const tick=()=>{
        sizes.push(['.report-document','.report-writing-paper','.report-library','.report-outline','.report-list-rail'].map(sel=>root.querySelector(sel).getBoundingClientRect().width));
        root.stopSampling=requestAnimationFrame(tick);
      };
      root.sizes=sizes;
      tick();
    });
    await sample();
    for(const rail of rails)await setRail(rail,true);
    const sizes=await report.evaluate(root=>{cancelAnimationFrame(root.stopSampling);return root.sizes;});
    console.log(width, colorScheme, sizes[0],sizes.at(-1),sizes.length, 'frames', Math.min(...sizes.map(s=>s[0])));
    for(const i of [0,1])assert.ok(Math.min(...sizes.map(s=>s[i]))>=sizes[0][i]-1,'Document must retain width while expanding each rail');
    assert.deepEqual(sizes.at(-1).slice(2).map(Math.round),[282,282,282]);
    for(const rail of rails)await setRail(rail,false);
    const doc=report.locator('.report-document');
    assert.ok(Math.abs((await doc.boundingBox()).width-sizes[0][0])<1);
    await setRail('Sources',true);
    const count=report.locator('.report-word-count');
    const before=parseInt(await count.textContent());
    await report.getByRole('button',{name:/^Notes/}).first().click();
    await report.getByRole('button',{name:/^Add to Report: Synthetic Note/}).first().click();
    await page.waitForFunction(n=>parseInt(document.querySelector('.report-word-count').textContent)>n,before);
    console.log('Report count',before,await count.textContent());
    await page.waitForFunction(()=>document.querySelector('.report-save-indicator')?.textContent==='Saved');
    const withSource=await count.textContent();
    await toggle('Print preview').click();
    await toggle('Write').waitFor();
    const previewWidth=(await doc.boundingBox()).width;
    for (const rail of ['Outline','Reports']) await setRail(rail,true);
    assert.ok((await doc.boundingBox()).width>=previewWidth-1,'Preview lost document width');
    await toggle('Write').click();
    await paper.waitFor();
    await page.waitForFunction(text=>document.querySelector('.report-word-count')?.textContent===text,withSource);
    if(colorScheme==='dark') {
      await page.locator('#toggle-calculator').click();
      const card=page.locator('.occupant-load-card:visible').first();
      const room=card.getByRole('textbox',{name:/Space . room name/});
      await card.locator('select').filter({hasText:'Business areas'}).first().waitFor({state:'attached'});
      const saved=page.waitForResponse(response=>response.url().endsWith('/projects/calculations/save') && response.ok());
      await room.fill('Cedar');
      const {calculation}=await (await saved).json();
      const status=await page.evaluate(async calculation=>{
        // Simulate the phone attaching a Note without changing any of the fields.
        const {userID,sessionToken}=JSON.parse(localStorage.getItem('permitext:webAccount:v1'));
        const response=await fetch('/projects/calculations/save',{method:'POST',
          headers:{'content-type':'application/json',authorization:'Bearer '+sessionToken},
          body:JSON.stringify({auth:{accountUserID:userID},projectID:'performance-project-1',calculationID:calculation.id,
            expectedVersion:calculation.version,context:calculation.context,input:calculation.input,
            savedNote:{id:'phone',title:'Synthetic phone note'},savedFingerprint:'phone-snapshot'})});
        return response.status;
      },calculation);
      assert.ok(status>=200 && status<300,'Simulated phone save '+status);
      const updated=page.waitForResponse(response=>response.url().endsWith('/projects/calculations/list') && response.ok());
      await page.evaluate(()=>window.dispatchEvent(new Event('focus')));
      await updated;
      await page.waitForFunction(()=>Object.keys(localStorage).filter(key=>key.endsWith(':calculator-drafts:v1'))
        .some(key=>JSON.parse(localStorage.getItem(key)).records.some(r=>r.savedNote?.id==='phone')));
      assert.ok(await room.isEditable());
      assert.equal(await room.inputValue(),'Cedar');
      const next=page.waitForResponse(response=>response.url().endsWith('/projects/calculations/save') && response.ok());
      await room.fill('Cedar revised');
      assert.equal((await (await next).json()).calculation.savedNote.id,'phone');
      assert.doesNotMatch(await card.innerText(),/Device draft not saved|Updated in another view/);
      console.log('Calculator kept the phone Note reference through a focused web edit.');
    }
    if (colorScheme==='dark') {
      const openHistory=async tab=>{
        await tab.locator('#toggle-analysis').click();
        await tab.locator('.rv2-question-link').first().waitFor();
      };
      await openHistory(page);
      const composer=page.getByRole('textbox',{name:'Research question',exact:true});
      await composer.fill('Preserve my unsent question');
      const phone=await browser.newPage({viewport:{width:1600,height:940},serviceWorkers:'block'});
      phone.setDefaultTimeout(10000);
      await phone.route(url=>url.origin!==origin,route=>route.abort());
      await phone.goto(start);
      const project=phone.locator('#workspace-actions');
      if (!(await project.innerText()).includes('Synthetic Project 1')) {
        await project.click();
        await phone.getByRole('menuitemradio',{name:/Synthetic Project 1$/}).click();
      }
      await project.filter({hasText:'Synthetic Project 1'}).waitFor();
      await openHistory(phone);
      const row=phone.locator('.rv2-question-row').first();
      const title=await row.locator('.rv2-question-link').innerText();
      await row.getByRole('button',{name:/^Options for /}).click();
      await phone.getByRole('menuitem',{name:'Pin',exact:true}).click();
      const pinned=tab=>tab.getByRole('region',{name:'Pinned',exact:true}).getByText(title,{exact:true});
      await pinned(phone).waitFor();
      await page.bringToFront();
      await page.getByRole('button',{name:'Show Assistant',exact:true}).click();
      await pinned(page).waitFor({timeout:15000});
      assert.equal(await composer.inputValue(),'Preserve my unsent question');
      await phone.close();
      console.log('Pin on another client reached the open Assistant with its draft intact, without a reload.');
    }
    const newChat=page.getByRole('button',{name:'New Chat +',exact:true});
    if(!await newChat.isVisible()) await page.locator('#toggle-analysis').click();
    await newChat.click();
    const question=page.getByRole('textbox',{name:'Research question',exact:true});
    const send=page.getByRole('button',{name:'Send question',exact:true});
    await page.locator('.rv2-welcome').waitFor();
    await page.waitForFunction(()=>document.querySelector('.rv2-input:enabled'));
    await question.blur();
    // Reproduce a partially visible column with Send flush against the
    // sticky right edge. A locator click alone can scroll away the defect.
    await send.evaluate(button=>{
      const track=document.querySelector('#panel-track');
      track.scrollBy({left:button.getBoundingClientRect().right-track.getBoundingClientRect().right,behavior:'instant'});
    });
    const draft='What is the project address?';
    await question.fill(draft);
    const hit=await send.evaluate(button=>{
      const rect=button.getBoundingClientRect();
      const x=rect.left+rect.width/2,y=rect.top+rect.height/2;
      return {x,y,receivesClick:document.elementFromPoint(x,y)===button};
    });
    assert.ok(hit.receivesClick,'A focused composer must keep Send clear of the right resize handle');
    // This fixture has no live AI provider. Check the actual request at the
    // local server boundary, including duplicate submissions from one click.
    const submitted=[];
    const isMessage=request=>request.url()===origin+'/research/conversations/message' && request.method()==='POST';
    page.on('request',request=>{if(isMessage(request))submitted.push(request.postDataJSON().question);});
    const finished=page.waitForResponse(response=>isMessage(response.request()));
    await page.mouse.click(hit.x,hit.y);
    await finished;
    assert.deepEqual(submitted,[draft]);
    console.log('One pointer click sent exactly one question in',colorScheme);
    await page.close();
  }
  assert.deepEqual(errors,[]);
} catch (error) {
  console.error(errors);
  if(page&&!page.isClosed())console.error((await page.locator('body').innerText()).slice(-1300));
  throw error;
} finally {
  await browser?.close();
  fixture.kill('SIGTERM');
}
