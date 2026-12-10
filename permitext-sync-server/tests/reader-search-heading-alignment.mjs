import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";

const source = await readFile(new URL("../public/app.js", import.meta.url), "utf8");
function actual(name) {
  const start = source.indexOf(`function ${name}(`);
  assert.ok(start >= 0, name);
  return source.slice(start, source.indexOf("\n}", start) + 2);
}
const context = vm.createContext({ getComputedStyle: panel => ({ height: String(panel.fadeHeight) }) });
vm.runInContext(["readerSearchMatchScrollTarget", "scrollReaderContentToNode"].map(actual).join("\n"), context);

function reader({ height = 600, contentTop = 70, fadeHeight = 126, matchY = 942, title = true } = {}) {
  const panel = { fadeHeight, classList: { contains: () => false }, getBoundingClientRect: () => ({ top: 70 }) };
  const content = { scrollTop: 0, closest: () => panel, hasAttribute: () => false,
    getBoundingClientRect: () => ({ top: contentTop, bottom: contentTop + height }),
    scrollTo({ top }) { this.scrollTop = top; } };
  const node = (y, nodeHeight) => ({ getBoundingClientRect: () => ({ top: 70 + y - content.scrollTop, bottom: 70 + y + nodeHeight - content.scrollTop }) });
  const heading = node(900, 22), match = node(matchY, 20);
  const section = { querySelector: () => title ? heading : null };
  const target = context.readerSearchMatchScrollTarget(content, section, match);
  context.scrollReaderContentToNode(content, target);
  return { content, heading, match, section, panel, target, fadeBottom: 70 + fadeHeight };
}

for (const height of [240, 600, 1000]) {
  const result = reader({ height });
  assert.equal(result.target, result.heading, "A nearby section heading accompanies the matching paragraph.");
  assert.ok(result.heading.getBoundingClientRect().top >= result.fadeBottom, "The Plumbing heading must land below the complete fade.");
  assert.ok(result.match.getBoundingClientRect().bottom <= result.content.getBoundingClientRect().bottom, "The matching words remain visible too.");
}
const deep = reader({ matchY: 2000 });
assert.equal(deep.target, deep.match, "A distant match in a long section stays the scroll destination.");
assert.ok(deep.match.getBoundingClientRect().top >= deep.fadeBottom);
const untitled = reader({ title: false });
assert.equal(untitled.target, untitled.match, "Missing headings retain the exact match destination.");
const earlierMatch = reader({ matchY: 880 });
assert.equal(earlierMatch.target, earlierMatch.match, "A heading after the match cannot hide earlier matching text.");

// Detail links highlight the exact passage while scrolling a nearby heading
// clear of the fade. Both Search details and saved Evidence use this reveal.
vm.runInContext(['cancelReaderSectionAlignment', 'highlightReaderDestination', 'revealReaderSourceTarget'].map(actual).join('\n'), context);
for (const preferPassage of [false, true]) for (const height of [240, 600, 1000]) {
  const result = reader({height});
  result.content.scrollTop = 0;
  result.match.closest = () => result.section;
  const highlighted = [];
  result.match.classList = {add:name=>highlighted.push(name)};
  result.content.querySelectorAll = () => [];
  result.panel.querySelector = () => result.content;
  Object.assign(context, {
    paneIDForReader:()=> 'reader:test', crypto:{randomUUID:()=> 'reveal'}, CSS:{escape:value=>value},
    window:{setTimeout:callback=>callback()}, track:{querySelector:()=>result.panel},
    savedReaderTarget:()=>result.match,
    stabilizeReaderSectionAtHeader:(content,target)=>context.scrollReaderContentToNode(content,target)
  });
  context.revealReaderSourceTarget({}, {}, null, {preferPassage});
  assert.ok(result.heading.getBoundingClientRect().top >= result.fadeBottom, 'Open in Reader must keep the nearby section heading below the fade');
  assert.ok(result.match.getBoundingClientRect().bottom <= result.content.getBoundingClientRect().bottom);
  assert.deepEqual(highlighted,['is-source-target'],'Heading alignment must not change the exact highlighted passage');
}
{
  const result = reader({matchY:2000}); result.content.scrollTop = 0;
  result.match.closest=()=>result.section; result.match.classList={add(){}};
  result.content.querySelectorAll=()=>[]; result.panel.querySelector=()=>result.content;
  context.track={querySelector:()=>result.panel}; context.savedReaderTarget=()=>result.match;
  context.revealReaderSourceTarget({}, {}, null, {preferPassage:true});
  assert.equal(result.match.getBoundingClientRect().top,result.fadeBottom,'A deep passage remains the destination instead of jumping to a distant heading');
}

{
  const result = reader({height:240,matchY:942});
  result.content.hasAttribute = name => name === 'data-scroll-fade';
  result.content.parentElement = {fadeHeight:24};
  const lastMatch = {getBoundingClientRect:()=>({bottom:result.match.getBoundingClientRect().top+62})};
  const target = context.readerSearchMatchScrollTarget(result.content,result.section,result.match,lastMatch);
  assert.equal(target,result.match,'Align to the excerpt when the heading would leave its last line in the fade.');
  context.scrollReaderContentToNode(result.content,target);
  assert.ok(lastMatch.getBoundingClientRect().bottom <= result.content.getBoundingClientRect().bottom-24);
  const wrappedMark = {getBoundingClientRect:()=>({top:result.match.getBoundingClientRect().top,bottom:lastMatch.getBoundingClientRect().bottom})};
  assert.equal(context.readerSearchMatchScrollTarget(result.content,result.section,wrappedMark,wrappedMark),wrappedMark,
    'A single mark spanning several lines also clears the bottom fade.');
}

// A Note excerpt uses the section or its saved block to find the quote, then
// positions the Reader without applying the normal whole-target styling.
for (const savedBlock of [false,true]) for (const located of [true,false]) {
  const result=reader({matchY:2000});
  result.heading.closest=()=>result.section;
  result.heading.matches=selector=>selector===".reader-section-title";
  result.match.closest=()=>result.section;
  result.match.matches=selector=>selector===".annotated-code-block";
  const actions=[];
  result.match.classList={add:name=>actions.push(name)};
  result.section.classList={add:name=>actions.push(name)};
  const previous={childNodes:["old quote"],parentNode:{normalize:()=>actions.push("normalized")},
    replaceWith:(...text)=>actions.push(...text)};
  result.content.querySelectorAll=selector=>({
    ".is-source-target":[{classList:{remove:name=>actions.push(`cleared ${name}`)}}],
    ".is-navigation-target":[{classList:{remove:name=>actions.push(`cleared ${name}`)}}],
    ".notebook-evidence-highlight":[previous],
    ".section-detail-evidence-status":[{remove:()=>actions.push("removed old status")}]
  })[selector]||[];
  result.panel.querySelector=()=>result.content;
  context.track={querySelector:()=>result.panel};
  context.savedReaderTarget=()=>savedBlock?result.match:result.heading;
  context.normalizeAnnotationBlockID=value=>value||"";
  const excerpt={passages:[{exact:"on shall con"}]};
  context.revealNotebookEvidencePassages=(root,anchor)=>{
    assert.equal(root,savedBlock?result.match:result.section);
    assert.equal(anchor,excerpt);
    return located?[result.match]:[];
  };
  context.revealReaderSourceTarget({},savedBlock?{blockID:"p1"}:{},excerpt);
  assert.deepEqual(actions,["cleared is-source-target","old quote","normalized","removed old status","cleared is-navigation-target"],
    "Following an excerpt clears old highlights and never colors its whole heading or paragraph.");
  const destination=located||savedBlock?result.match:result.heading;
  assert.equal(destination.getBoundingClientRect().top,result.fadeBottom);
}
console.log("Reader alignment passed: Find and detail links keep nearby headings below the fade at three viewport heights, preserve exact passage highlighting, and retain deep-match destinations.");
