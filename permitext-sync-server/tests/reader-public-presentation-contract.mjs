import { createReaderEvidenceSection } from "../public/reader-evidence-selection.js";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";

const source = await readFile(new URL("../public/app.js", import.meta.url), "utf8");
function actual(name) {
  const start = source.search(new RegExp(`(?:async )?function ${name}\\(`));
  const end = source.indexOf("\n}", start);
  assert.ok(start >= 0 && end > start, name);
  return source.slice(start, end + 2);
}
class Node {
  constructor(tag) { this.tagName=tag; this.className=""; this.dataset={}; this.children=[]; this.attrs={}; this.events={}; this.hidden=false; this.disabled=false; this.parentNode=null; this.style={setProperty(){}}; }
  get firstElementChild() { return this.children[0] ?? null; }
  get classList() {
    return { contains:name=>this.className.split(/\s+/).includes(name),
      add:(...names)=>{this.className=[...new Set([...this.className.split(/\s+/).filter(Boolean),...names])].join(" ");},
      toggle:(name,value)=>{const list=new Set(this.className.split(/\s+/).filter(Boolean)); if(value)list.add(name);else list.delete(name);this.className=[...list].join(" ");} };
  }
  append(...nodes) { for(const node of nodes) { if(node.parentNode)node.parentNode.children=node.parentNode.children.filter(n=>n!==node);node.parentNode=this;this.children.push(node); } }
  matches(selector) {return selector.startsWith(".") && this.classList.contains(selector.slice(1));}
  querySelector(selector) {for(const node of this.children){if(node.matches(selector))return node;const nested=node.querySelector(selector);if(nested)return nested;}return null;}
  querySelectorAll(selector) { return this.children.flatMap(node=>[...(node.matches(selector)?[node]:[]),...node.querySelectorAll(selector)]); }
  closest(selector) {return this.matches(selector)?this:this.parentNode?.closest(selector)||null;}
  setAttribute(name,value){this.attrs[name]=value;}
  getAttribute(name){return this.attrs[name];}
  removeAttribute(name){delete this.attrs[name];}
  remove(){if(this.parentNode)this.parentNode.children=this.parentNode.children.filter(n=>n!==this);}
  addEventListener(name,fn){this.events[name]=fn;}
  async click(){await this.events.click?.();}
  get isConnected(){return Boolean(this.parentNode)||this.connected===true;}
}
const listeners=[], noteCalls=[]; let permitted=false, reads=0, writes=0;
const gate={get allowed(){return permitted;},subscribe(fn){listeners.push(fn);return()=>{};}};
const panel=new Node("article");panel.className="reader-panel workspace-panel";panel.__workspaceAccessGate=gate;panel.connected=true;
const reader={id:"reader",codePrefix:"BC",codeVersion:"2022",chapterID:"chapter",sectionID:"section"};
const section={id:"section",sectionNumber:"1",title:"Public heading",readerAliasSectionIDs:[],blocks:[{id:"paragraph",plainText:"Complete public enacted text"}]};
const target={sectionID:"section",codeVersion:"2022",blockID:"paragraph"};
const context=vm.createContext({
  createReaderEvidenceSection, workspaceSavedEvidenceKeys: () => new Set(),
  hasCapability:()=>true,
  document:{createElement:tag=>new Node(tag)}, window:{setTimeout:fn=>fn()},
  syncCodeVersion:value=>value, syncCodeVersionForPrefix:()=>"2022", markResearchSelectable(){}, savedEvidenceKey: item => item.sectionID,
  sectionDisplayTitle:(_number,title)=>title, readerAnnotatedBlocksForSection:value=>value.blocks,
  annotationTargetForSection:()=>({...target,blockID:""}), annotationTargetForBlock:()=>target,
  renderCodeBlock(block){const node=new Node("p");node.textContent=block.plainText;return node;},
  renderOccupantLoadCalculation:()=>null,
  linkInlineCodeReferences(){},decorateReaderDefinitions(){},
  savedSectionRecord(){reads++;return {saved:true};},
  workingResearchNote(){reads++;return null;},
  bookmarkIconSVG:saved=>saved?"saved":"save", bookmarkActionLabel:saved=>saved?"Remove passage":"Save passage",
  checkActionIconSVG:()=>"check",
  readerPassagePayload:(_section,_reader,source)=>source,persistSectionBookmark:async()=>{writes++;return true;},
  captureCodeBlocksForNotebook(blocks){assert.equal(blocks,section.blocks);return {exact:blocks[0].plainText,blocks:[{type:"paragraph"}]};},
  addPassageToNotebook(...args){noteCalls.push(args);},
  saveReaderPassage:async()=>{writes++;return true;},syncReaderNoteBookmarkButtons(){},
  clear(host){host.children=[];}, readerSectionIdentityValues:()=>new Set(["section"]),
  readerProjectsForSection(){reads++;return [];},isSectionSaved(){reads++;return true;},readerSectionHasNote(){reads++;return false;}
});
const subscriptionLifecycle = source.slice(source.indexOf("const workspaceNodeAccessRecords"), source.indexOf("function readerPrivateContentAllowed"));
vm.runInContext(subscriptionLifecycle + ["readerHeadingLinkButton","noteAddIconSVG","readerPrivateContentAllowed","renderReaderChapterSection", "buildReaderChapterSection","renderAnnotatedCodeBlock","renderInlineCommentBox","renderReaderSectionProjectContext","setResearchNoteActionLabel"].map(actual).join("\n"),context);
const rendered=context.renderReaderChapterSection(panel,reader,section,new Map());panel.append(rendered);
const body=rendered.querySelector(".annotated-code-block").children[0];
assert.equal(rendered.querySelector(".reader-link-marker").attrs["aria-label"], "Copy link to 1");
const bookmark=rendered.querySelector(".reader-section-saved-marker");
const sectionNote=rendered.querySelector(".reader-section-note-marker");
const inline=rendered.querySelector(".annotated-code-block").querySelector(".inline-comment");
const addNote=inline.querySelector(".inline-note-toggle");
assert.equal(addNote.hidden,true);
assert.equal(reads,0,"Pending Reader construction must not read saved records or private Research labels.");
assert.equal(body.textContent,"Complete public enacted text");assert.equal(bookmark.hidden,true);
assert.equal(bookmark.parentNode,rendered.querySelector(".reader-section-heading-row"),"Whole-section extraction retains a real stable bookmark node.");
assert.equal(sectionNote.parentNode,bookmark.parentNode);
assert.equal(sectionNote.hidden,true);
const host=new Node("div");panel.append(host);context.renderReaderSectionProjectContext(host,section,reader,panel);
assert.equal(reads,0,"Project context must not read Project membership, names or note presence while pending.");assert.equal(host.hidden,true);
await bookmark.click();await addNote.click();await sectionNote.click();assert.equal(writes,0);assert.equal(noteCalls.length,0);

permitted=true;listeners.forEach(fn=>fn());
assert.equal(rendered.querySelector(".annotated-code-block").children[0],body,"Upgrade retains the exact enacted-text node.");
assert.equal(rendered.querySelector(".reader-section-saved-marker"),bookmark,"Upgrade retains the extracted bookmark node.");
assert.equal(bookmark.hidden,false);assert.equal(bookmark.disabled,false);assert.equal(bookmark.attrs["aria-label"],"Remove section from Evidence");
assert.equal(host.hidden,false);
assert.equal(addNote.hidden,false);assert.equal(addNote.attrs['aria-label'],'Add to note');
assert.equal(sectionNote.hidden,false);assert.equal(sectionNote.attrs['aria-label'],'Add whole section to note');
await sectionNote.click();
assert.equal(noteCalls.length,1);
assert.equal(noteCalls[0][1].scope,'section');
assert.equal(noteCalls[0][1].blockID,'');
assert.equal(noteCalls[0][2],body.textContent);
assert.equal(body.textContent,"Complete public enacted text");
const writesBefore=writes,readsBefore=reads;permitted=false;bookmark.disabled=false;addNote.disabled=false;
await bookmark.click();await addNote.click();await sectionNote.click();assert.equal(noteCalls.length,1);assert.equal(writes,writesBefore,"Revoked gate blocks private mutations even if control is still enabled.");assert.equal(reads,readsBefore);

// An already-visible control can receive a click as a fresh pull verifies.
// A still-mounted bookmark should complete that click once access is settled.
let finishPull;
gate.phase = "pending";
gate.ready = new Promise(resolve => { finishPull = resolve; });
const pendingClick = bookmark.click();
assert.equal(writes, writesBefore);
permitted = true;
gate.phase = "verified";
finishPull();
await pendingClick;
assert.equal(writes, writesBefore + 1);

// Null gate retains existing explicit bookmark behavior without a new saved read.
const legacyReads=reads;const legacy=context.renderInlineCommentBox(section,reader,target,{showBookmark:true});
assert.equal(legacy.querySelector(".inline-bookmark-toggle").hidden,false);assert.equal(legacy.querySelector(".inline-bookmark-toggle").classList.contains("is-saved"),true);
assert.equal(reads,legacyReads,"An explicit bookmark needs no additional private reads.");
const readerSource=actual("renderReader");assert.ok(readerSource.indexOf("panel.__workspaceAccessGate = options.accessGate || null")<readerSource.indexOf("renderReaderTrust(panel, reader)"));
console.log("Reader public presentation passed: no pending saved/research/project reads, complete public text, extracted bookmark identity, in-place private upgrade, Note access and revoked mutation guard.");

// Run the actual linker after a suspended section is rebuilt in the SAME root.
// The release step discards event-bearing children but retains root datasets.
const priorMatches=Node.prototype.matches;
Node.prototype.matches=function(selector){return selector==='[data-code-jump-anchor]'
  ? Boolean(this.dataset.codeJumpAnchor) : priorMatches.call(this,selector);};
Object.assign(context,{NodeFilter:{SHOW_TEXT:4,FILTER_REJECT:2,FILTER_ACCEPT:1},
  inlineCodeReferencePhrases:()=>[],openStructuredCodeReference:(_reader,anchor)=>{context.clickedReference=anchor;}});
context.document.createTreeWalker=()=>({nextNode:()=>false});
context.renderCodeBlock=()=>{const body=new Node('div');const link=new Node('button');link.dataset.codeJumpAnchor='T28C001';body.append(link);return body;};
vm.runInContext(actual('linkInlineCodeReferences'),context);
panel._shareChapter = {firstID:"section", title:"Chapter 2: Definitions", number:"2"};
const groups = new Map([["section", "Section BC 201: General"]]);
for(let cycle=0;cycle<3;cycle++){
  rendered.dataset.inlineReferencesLinked='true';rendered.children=[];
  context.buildReaderChapterSection(panel,reader,section,groups,{host:rendered});
  const headings = rendered.children.filter(node => node.classList.contains("reader-section-heading-row"));
  assert.deepEqual(headings.map(row => row.children[1].dataset.headingFragment), ["2", "201", "1"],
    "Chapter, main-section, and subsection headings each put their own link next to the title in the shared row.");
  assert.ok(headings.slice(0, 2).every(row => row.classList.contains("authored-section-label")));
  const link=rendered.querySelector('[data-code-jump-anchor]');
  assert.equal(link.dataset.codeJumpBound,'true','Fresh links are rebound on the retained section root');
  context.clickedReference='';await link.events.click({detail:1});
  assert.equal(context.clickedReference,'T28C001','The restored link actually dispatches navigation');
}
console.log('Restored Reader link handlers passed across three suspend/rebuild cycles.');
