import { readFileSync } from "node:fs";
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { entries } from "../public/nyc-supplement.js";

const native = new URL("../../NYC CC APP/permitext/Resources/CodeContent/nyc-supplement.json", import.meta.url);
assert.deepEqual(entries, JSON.parse(readFileSync(native)));
assert.equal(entries.length, 19);
const targets = {
  2260:"1010.1.4.4", 6324:"3307.6.2.1", 8841:"28-103.22", 9175:"28-116.4", 9181:"28-116.7",
  9260:"28-201.2.2", 9497:"28-302.2", 9684:"28-315.7.1", 9704:"28-317.5",
  31000411:"25-102.2", 31000681:"26-405", 31000707:"26-509", 31000732:"26-601",
  31000752:"26-617", 31000831:"26-2701", 31001911:"27-2045", 31001995:"27-2097",
  31001996:"27-2098", 31002112:"28-103.22", 31002399:"28-116.7", 31002474:"28-201.2.2",
  31002682:"28-302.2", 31002840:"28-315.7.1", 31002860:"28-317.5", 33000002:"103", 33000003:"104"
};
assert.deepEqual(new Set(entries.flatMap(e => e.ids)), new Set(Object.keys(targets).map(Number)));
function prepared(path) {
  return JSON.parse(readFileSync(new URL("./authored/new-york-city/"+path+".json", native)));
}
for (const [id, number] of Object.entries(targets)) {
  if (+id < 31000000) {
    const chapter = +id === 2260 ? 10 : +id === 6324 ? 33 : +id < 9260 ? 74 : +id === 9260 ? 75 : 76;
    const groups = prepared("2022-construction-codes/prepared/chapters/"+chapter).groups;
    assert.equal(groups.flatMap(g => g.sections).find(s => s.id === +id)?.sectionNumber, number);
  } else {
    const edition = +id < 33000000 ? "2026-enacted-administrative-code" : "2025-specialty-codes";
    const section = prepared(edition+"/prepared/sections/"+id);
    assert.equal(section.sectionID, +id);
    assert.equal(section.sectionNumber, number);
  }
}
const script = readFileSync(new URL("../public/nyc-supplement.js", import.meta.url));
const server = createServer((req, res) => {
  if (req.url === "/data.js") {
    res.setHeader("Content-Type", "text/javascript");
    return res.end(script);
  }
  res.setHeader("Content-Type", "text/html;charset=utf-8");
  res.end(`<!doctype html><body><script type="module">
    import { entries, appendSupplement } from "/data.js";
    for (const id of new Set([0,...entries.flatMap(e => e.ids)])) {
      const root = document.createElement("div");
      document.body.append(root);
      appendSupplement(root,id);
      const expected = entries.filter(e => e.ids.includes(id));
      if (root.children.length !== expected.length) throw Error(id);
      for (const [i, details] of [...root.children].entries()) {
        details.querySelector("summary").click();
        await new Promise(resolve => details.addEventListener("toggle", resolve, {once:true}));
        if (!details.open || details.querySelector("a").href !== expected[i].url ||
            details.querySelectorAll("p").length !== expected[i].paragraphs.length) throw Error(id);
      }
      root.remove();
    }
    document.body.textContent = "SUPPLEMENT_OK";
  </script>`);
});
server.listen(0,"127.0.0.1",async () => {
  try {
    const {stdout} = await promisify(execFile)("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
      ["--headless","--disable-background-networking","--disable-extensions","--dump-dom","--virtual-time-budget=5000",
       "http://127.0.0.1:"+server.address().port], {timeout:25000});
    assert.ok(stdout.includes("<body>SUPPLEMENT_OK</body>"));
    console.log("Chrome disclosures and native data parity passed");
  } finally { server.close(); }
});
