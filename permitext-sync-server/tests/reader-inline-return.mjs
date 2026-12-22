import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import vm from "node:vm";

const source = await readFile(new URL("../public/app.js", import.meta.url), "utf8");
const panel = {append(button) { this.back = button; }};
let marked, heading, motion, reduced = false;
const content = {
  scrollTop: 310, closest: () => panel, getBoundingClientRect: () => ({top: 100}),
  querySelector: () => marked, querySelectorAll: () => marked ? [marked] : [],
  scrollTo({top, behavior}) { this.scrollTop = top; motion = behavior; }
};
const trigger = position => ({
  isConnected: true, focus() {}, closest: selector => selector === ".reader-content" ? content : null,
  getBoundingClientRect: () => ({top: position - content.scrollTop})
});
const reader = {codePrefix:"BC", codeVersion:"2022", chapterID:1, sectionNumber:"101"};
const env = vm.createContext({
  document: {createElement: () => ({setAttribute() {}, remove() { delete panel.back; }})},
  matchMedia: () => ({matches:reduced}), cancelReaderScrollRestore() {}, cancelReaderSectionAlignment() {},
  updateReaderLocationTitle: (_, fields) => { heading = fields.sectionNumber; },
   watchReaderSourcePosition() {}, readerSectionTitleNode: node => node, highlightReaderDestination: (_, node) => { marked = node; },
  scrollReaderContentToNode: (_, node, behavior) => content.scrollTo({top:node.position, behavior}),
  activeCodeSourcesController:{isCurrent: () => true}, readerFieldsForSectionDetail: item => item,
  readerReferenceNeedsPassage: () => false, savedReaderTarget: (_, fields) => fields,
  resolveSectionDetail: async () => { throw new Error("preview requested"); }
});
vm.runInContext(source.slice(source.indexOf("function jumpToReaderReference("),source.indexOf("function linkInlineCodeReferences(")), env);
const link = (sectionNumber, position) => ({...reader, sectionID:sectionNumber, sectionNumber, position, isConnected:true,
  classList:{remove() { marked = null; }, add() { marked = this.section; }, section:null}});
const a = link("101.4.1", 900), b = link("101.4.6", 1900);
a.classList.section = a;
const follow = (fields, anchor, current = () => true) =>
  env.handleReaderReference(reader, fields, {}, anchor, "follow", current);
await follow(a, trigger(521));
assert.equal(motion, "smooth");
assert.equal(heading, "101.4.1");
await follow(b, trigger(1200));
assert.equal(content.scrollTop, 1900);
assert.equal(heading, "101.4.6");
panel.back.onclick();
assert.equal(content.scrollTop, 900);
assert.equal(marked, a);
assert.equal(heading, "101.4.1");
panel.back.onclick();
assert.equal(content.scrollTop, 310);
assert.equal(heading, "101");
assert.equal(panel.back, undefined);
await assert.rejects(follow({...b, chapterID:2}, trigger(521)), /preview requested/);
await assert.rejects(follow({...b, codeVersion:"2014"}, trigger(521)), /preview requested/);
let valid = true;
content._loadReferenceSection = async () => { valid = false; };
await follow(b, trigger(521), () => valid);
assert.equal(content.scrollTop, 310);
reduced = true;
await follow(b, trigger(521));
assert.equal(motion, "instant");
console.log("Reader inline references passed: stacked Return, headings, highlights, edition isolation, stale loads and reduced motion.");
