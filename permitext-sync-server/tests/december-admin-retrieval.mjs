import assert from "node:assert/strict";
import { searchResearchPassages } from "../research-passage-index.mjs";
globalThis.fetch = async () => { throw Error("Offline test"); };
const { researchCorpusPlanForTurn, researchCorpusResources } = await import("../app.mjs");
for (const [question, id, phrase] of [
  ["Administrative Code 26-2703 veteran preference", 31005299, "surviving spouses"],
  ["Title 28 biannual cooling tower certification", 31002860, "January and July"],
  ["Title 26 rent increase exemption 26-509", 31000707, /75,000|seventy-five thousand/i]
]) {
  const plan = await researchCorpusPlanForTurn({ question });
  const titles = plan.selected.find(c => c.id === "nyc-administrative-titles");
  assert(titles, question);
  const { passageIndex } = await researchCorpusResources({ ...plan, passageSearch:true });
  const hits = searchResearchPassages(passageIndex, question, {limit:10});
  assert.equal(Number(hits[0]?.sectionID), id, JSON.stringify(hits.map(h => h.sectionID)));
  assert([...passageIndex.passages.values()].some(hit => Number(hit.sectionID) === id &&
    (phrase instanceof RegExp ? phrase.test(hit.text) : hit.text.includes(phrase))), question);
  console.log(question, hits.slice(0,3).map(h => h.sectionID));
}
