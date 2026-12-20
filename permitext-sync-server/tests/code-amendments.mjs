import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {amendments, amendmentStatus, amendmentDisclosure, nycDay} from "../public/code-amendments.js";
const source = JSON.parse(readFileSync(new URL("../../docs/legal/2026-12-19/effective-dates.json",import.meta.url)));
assert.deepEqual(Object.keys(amendments),Object.keys(source));
for (const [id,rule] of Object.entries(amendments)) {
  const {chapterID,path,title,notice,...expected}=source[id];
  assert.deepEqual(rule,expected);
  assert.equal(amendmentDisclosure({id,sectionNumber:rule.section},"OTHER"),null);
  assert.equal(amendmentDisclosure({id,sectionNumber:"other"},rule.code),null);
  const midnight = Date.parse(rule.date+"T00:00:00"+(rule.date.endsWith("01-01")?"-05:00":"-04:00"));
  assert.equal(nycDay(new Date(midnight)),rule.date);
  const prior=nycDay(new Date(midnight-1));
  assert.equal(amendmentStatus(rule,prior),"Scheduled amendment");
  assert.equal(amendmentStatus(rule,rule.date),rule.filing?"Filing date required":"Effective date reached");
  if (rule.filing) {
    assert.equal(amendmentStatus(rule,rule.date,prior),"Filing predates this amendment");
    assert.equal(amendmentStatus(rule,rule.date,rule.date),"Filing meets the date condition");
    assert.equal(amendmentStatus(rule,rule.date,"2031-01-01"),"Filing is in the future");
    assert.equal(amendmentStatus(rule,rule.date,"2030-02-29"),"Check the date");
  }
}
console.log("Verified source text and date boundaries for seven provisions");
