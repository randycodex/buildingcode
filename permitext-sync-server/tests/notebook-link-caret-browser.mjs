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
  await click("Notes");
  const body=role("Note body","textbox");
  await body.click();
  const select=()=>body.press("ControlOrMeta+a");
  await select();
  const sample="Office 603 linked sample";
  await page.keyboard.insertText(sample);
  for(const name of ["Bold","Italic","Underline","Strikethrough","Numbered list","Link"]){
    await select();
    await click(name);
  }
  await role("Link URL","textbox").fill("https://per.codes/");
  await click("Apply link");
  const link=body.getByRole("link",{name:sample});
  assert.equal(await link.getAttribute("href"),"https://per.codes/");
  assert.equal(await page.evaluate(()=>window.getSelection().isCollapsed),true);
  for(const key of ["ControlOrMeta+End","Enter","Enter"]) await body.press(key);
  await click("Table");
  await click("Insert 2 × 2 table","menuitem");
  await body.getByRole("cell").first().click();
  const saved=page.waitForResponse(async response=>new URL(response.url()).pathname==="/notebook/cards/save" && response.ok() && response.request().postData()?.includes("603-A"));
  await page.keyboard.insertText("603-A");
  await saved;
  await page.reload();
  await link.waitFor();
  assert.ok(await link.evaluate(a=>["strong","em","s","u"].every(tag=>a.closest(tag)||a.querySelector(tag))));
  await body.getByText("603-A",{exact:true}).waitFor();
  assert.deepEqual(errors,[]);
  console.log("Linked formatting and table text survived save and reload.");
} finally {await browser.close();}
