// Run only with the disposable populated workspace fixture.
import assert from "node:assert/strict";
const {chromium} = await import(process.env.PLAYWRIGHT_MODULE_PATH || "playwright");
const fixture = new URL(process.env.PERMITEXT_UX_FIXTURE_URL);
assert.equal(fixture.hostname,"127.0.0.1");
assert.equal(fixture.pathname,"/fixture/start");
const browser = await chromium.launch({
  executablePath:process.env.CHROMIUM_PATH || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
});
try {
  const page = await browser.newPage({viewport:{width:1440,height:900},reducedMotion:"reduce"});
  page.setDefaultTimeout(7000);
  const errors = [];
  page.on("pageerror",error=>errors.push(error.message));
  const role=(name,role="button")=>page.getByRole(role,{name,exact:true});
  const click=(name,type)=>role(name,type).click();
  await page.goto(fixture.href);
  await click("Choose Workspace");
  await click("Synthetic Project 1","menuitemradio");
  await click("Search");
  await click("Project");
  await role("Search project","searchbox").fill("Synthetic");
  await page.locator(".project-search-result-card").filter({hasText:"Context"}).first().waitFor();
  await click("Codes");
  await click("Project");
  assert.equal(await role("Search project","searchbox").inputValue(),"Synthetic");
  await click("Assistant");
  if(process.env.PERMITEXT_RESEARCH_FIXTURE === "true"){
    const question=role("Research question","textbox");
    const include=role("Include project context and facts","switch");
    await question.fill("Keep this draft");
    const initial=await include.getAttribute("aria-checked");
    await include.click();
    await page.locator('.rv2-composer [role=switch][aria-checked="'+(initial==="true"?"false":"true")+'"]').waitFor();
    assert.equal(await question.inputValue(),"Keep this draft");
  }
  for (const name of ["Search","Assistant"]) {
    const header=role(name+" column header","group");
    await header.getByRole("button",{name:"Column options"}).click();
    const menu=page.locator(".column-group-menu");
    assert.match(await menu.innerText(),/Widen column/);
    assert.doesNotMatch(await menu.innerText(),/^Collapse$/m);
    await page.keyboard.press("Escape");
    await role("Collapse "+name).press("Enter");
    await role("Collapse "+name).waitFor({state:"hidden"});
  }
  await click("Notes");
  await click("List");
  const options=()=>click("Notes options");
  await options();
  assert.equal(await role("Select all","menuitem").count(),0);
  assert.equal(await role("Refresh notes","menuitem").count(),0);
  await click("Select notes","menuitem");
  await options();
  await click("Select all","menuitem");
  await options();
  await click("Deselect all","menuitem");
  const note="Synthetic Note 2";
  await click(note,"checkbox");
  await options();
  await click("Move selected notes to Trash","menuitem");
  await click("Move to Trash");
  await role("Synthetic Note 1").waitFor();
  assert.equal(await role(note).count(),0);
  await click("Open Synthetic Project 1 Workspace menu");
  await click("Manage workspaces","menuitem");
  await click("Deleted workspaces");
  const kind=role("Item type","combobox"),scope=role("Trash scope","combobox");
  await kind.waitFor();
  assert.equal(await kind.inputValue(),"workspaces");
  assert.equal(await scope.inputValue(),"all");
  await click("View all Trash");
  const trash=page.locator(".settings-trash[open]");
  await trash.getByRole("button",{name:note,exact:true}).waitFor();
  await scope.selectOption("project");
  await kind.selectOption("notebookCard");
  await trash.getByRole("button",{name:note,exact:true}).click();
  await trash.locator(".settings-trash-item-meta").first().waitFor();
  await trash.getByRole("button",{name:"Restore",exact:true}).click();
  await trash.getByRole("button",{name:note,exact:true}).waitFor({state:"hidden"});
  await page.reload();
  if (await role("List").isVisible()) await click("List");
  await role(note).waitFor();
  assert.deepEqual(errors,[]);
  console.log("Verified keyboard collapse, Notes selection, filtered Trash, preview and recovery after reload.");
} finally { await browser.close(); }
