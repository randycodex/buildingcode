import {rewritePublishedLocalLawLinks} from "../public/code-reference-resolution.js";
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const source = await readFile(new URL('../public/app.js', import.meta.url), 'utf8');
let workflow = 'research';
const context = vm.createContext({
  state: { paneWeights: {}, readers: [], utilityInstances: [{id:'instance',key:'analysis',conversationID:'selected'}], paneWidthDefaultsVersion: 5 },
  researchDraftPaneIDs: new Set(), researchConversationPaneIsOpen: () => true,
  paneIDForUtilityInstance: item => `utility:${item.key}:${item.id}`,
  paneIDs: [],
  activePaneIDs() { return context.paneIDs; },
  detachedProjectWindow: false,
  currentColumnWorkflowView: () => workflow,
  isProjectWorkboardPaneID: id => id.startsWith('project:workboard:'),
  isCodeQuestionPaneID: () => false,
  isProjectCoordinationThreadPaneID: id => id.startsWith('project:coordination-thread:'),
  isProjectCoordinationPaneID: id => id.startsWith('project:coordination:'),
  isProjectDetailPaneID: id => id.startsWith('project:detail:'),
  isProAccount() { throw new Error('Reader layout must not depend on subscription'); }
});
vm.runInContext([
  ...source.matchAll(/const (?:(?:legacy|default)\w*PaneWidth|assistantHistoryWidth) = [^;]+;/g)
].map(match => match[0]).join('\n') + '\n' + [
  'isProjectNotebookPaneID', 'isProjectReportDraftPaneID', 'assistantHistoryOnlyPane', 'defaultPaneWidthForID',
  'minimumPaneWidthForID', 'maximumPaneWidthForID', 'constrainPaneWidth', 'migrateLegacyPaneWidth', 'normalizePaneWeights',
  'isFixedWidthPaneID', 'isFlexibleReaderPaneID', 'applyPaneWeight'
].map(actual).join('\n'), context);
function layout(id, ids, storedWidth = 600, linked = false, collapsed = false) {
  context.paneIDs = ids;
  context.state.paneWeights = { [id]: storedWidth };
  context.state.readers = [{id:id.replace('reader:', ''), savedSourcePaneID:linked ? 'saved:fixture' : ''}];
  const style = { setProperty(key, value) { this[key] = value; } };
  context.applyPaneWeight({
    dataset: {},
    classList: { contains: (name) => name === 'is-collapsed' && collapsed },
    style
  }, id);
  return style;
}
for (const storedWidth of [350, 400, 520, 600, 900, 1000]) {
  for (const linked of [false, true]) {
    assert.equal(layout('reader:a', ['reader:a'], storedWidth, linked).flex, `0 0 ${Math.max(630, storedWidth)}px`, 'Readers retain manual widths above 900px, including source-linked Readers');
  }
}
for (const ids of [['reader:a','reader:b'], ['reader:a','reader:b','reader:c'], ['reader:a','utility:search']]) {
  const style = layout('reader:a', ids);
  assert.equal(style.flex, '0 0 630px');
  assert.equal(style['--pane-default-min-width'], '630px', 'Research Readers stop shrinking at 630px');
}
assert.equal(layout('reader:a', ['reader:a','reader:b'], 900).flex, '0 0 900px', 'Small layouts retain the chosen Reader width');
assert.equal(layout('reader:a', ['reader:a','reader:b','utility:search','utility:saved'], 900).flex, '0 0 900px', 'Saved divider widths remain visible when the workspace overflows');
assert.equal(layout('utility:search', ['utility:search','reader:a']).flex, '0 0 600px', 'Search uses the same preferred basis as Reader before equal sharing');
assert.equal(layout('utility:search', ['utility:search','reader:a','utility:saved','utility:analysis']).flex, '0 0 600px', 'Search retains its selected width when the workspace overflows');
assert.equal(layout('reader:a', ['reader:a','reader:b'], 900, false, true).flex, '0 0 48px', 'Collapsed columns retain their compact width');
const mainPaneIDs = [
  'utility:saved', 'utility:saved:instance', 'reader:a', 'utility:search', 'utility:search:instance',
  'utility:analysis', 'utility:analysis:instance', 'research:conversation:conversation',
  'project:context:alpha', 'project:facts:alpha', 'project:notebook:alpha',
  'utility:archive', 'utility:settings', 'project:coordination:alpha', 'project:coordination-thread:alpha',
  'project:workboard:alpha', 'project:detail:alpha', 'section:detail:one'
];
for (const id of mainPaneIDs) {
  const reader = id.startsWith('reader:');
  const minimum = reader ? 630 : id.startsWith('project:notebook:') ? 800 : /^(?:utility:analysis(?:$|:)|research:conversation:)/.test(id) ? 920 : 600;
  const maximum = Infinity;
  for (const count of [1, 2, 3, 4, 8]) {
    const ids = [id, ...Array.from({ length: count - 1 }, (_, index) => `reader:other-${index}`)];
    for (const restoredWidth of [350, 400, 520, 550, 600, 850, 900, 1200]) {
      const expectedWidth = Math.min(maximum, Math.max(minimum, restoredWidth));
      context.paneIDs = ids;
      context.state.paneWeights = { [id]: restoredWidth };
      context.normalizePaneWeights(ids);
      assert.equal(context.state.paneWeights[id], expectedWidth, `${id} restores its minimum with ${count} columns`);
      const style = layout(id, ids, restoredWidth);
      assert.equal(style['--pane-default-min-width'], `${minimum}px`, `${id} enforces its rendered minimum`);
      assert.equal(context.state.paneWeights[id], expectedWidth, `${id} also clamps widths when mounted directly`);
      const basis = expectedWidth;
      assert.equal(style.flex, `0 0 ${basis}px`, `${id} keeps the intended sizing with ${count} columns`);
    }
  }
  assert.equal(layout(id, [id], 600, false, true).flex, '0 0 48px', `${id} keeps its collapsed width`);
}
const reportID='project:report-draft:alpha';
context.state.paneWeights={[reportID]:1790};
context.normalizePaneWeights(['reader:a']);
assert.equal(context.state.paneWeights[reportID],1790,'Normalizing ordinary columns preserves the independently mounted Report width.');
for (workflow of ['notebook', 'project-details']) {
  assert.equal(layout('reader:a', ['reader:a'], 400).flex, '0 0 630px', `${workflow} enforces the same Reader minimum`);
  assert.equal(layout('utility:search:instance', ['utility:search:instance'], 1200).flex, '0 0 1200px', 'Repeated Search columns retain manually expanded widths');
}
workflow = 'research';
context.paneIDs = ['utility:archive'];
context.state.paneWeights = { 'utility:archive': 350 };
context.normalizePaneWeights(context.paneIDs);
assert.equal(context.state.paneWeights['utility:archive'], 600, 'Other main columns also enforce the 600px minimum');
context.researchConversationPaneIsOpen = () => false;
context.state.utilityInstances = [{id:'instance',key:'analysis',conversationID:''}];
for (const id of ['utility:analysis', 'utility:analysis:instance']) {
  assert.equal(context.minimumPaneWidthForID(id),920);
  assert.equal(context.defaultPaneWidthForID(id),920);
  assert.equal(layout(id,[id,'reader:a'],1200).flex,'0 0 1200px','An empty Assistant retains its conversation composer.');
  context.researchDraftPaneIDs.add(id);
  assert.equal(context.minimumPaneWidthForID(id),920,'New chat reserves the message column.');
  context.researchDraftPaneIDs.delete(id);
}
context.state.utilityInstances[0].conversationID='selected';
assert.equal(context.minimumPaneWidthForID('utility:analysis:instance'),920,'Selected chat retains a 600px message column beside conversation history.');
console.log('Main column minimums passed: all main kinds, repeated utilities, saved narrow/wider widths, one through eight columns, and collapse.');
for (const invalidWidth of [NaN, 0, -1]) {
  assert.equal(layout('reader:a', ['reader:a'], invalidWidth).flex, '0 0 630px', 'A missing or invalid Reader width uses the 630px default');
}
assert.equal(context.defaultPaneWidthForID('reader:a'),630);
const css = await readFile(new URL('../public/styles.css', import.meta.url), 'utf8');
assert.match(css, /\.reader-panel\s*\{\s*--pane-min-width: 630px;\s*max-width: none;/, 'CSS preserves manually resized Readers above 900px before and after mounting');
assert.match(css, /--assistant-sidebar-width: 320px;[\s\S]*?grid-template-columns: var\(--assistant-sidebar-width\) minmax\(600px, 1fr\);/, 'The Assistant keeps its 320px conversation sidebar beside a flexible 600px-minimum conversation');
assert.match(css, /--workspace-content-max-width: 800px;/, 'Workspace reading content retains the 800px measure');
assert.match(css, /\.reader-content > \*[^{}]*\{[^}]*max-width: var\(--workspace-content-max-width\);[^}]*margin-right: auto;[^}]*margin-left: auto;/, 'Panel expansion must retain the shared centered text measure');
console.log('Reader width contract passed: sole/restored/linked Readers, sharing, minimums, manual resizing, and text measure.');

function scrollElement(width = 400, scrollWidth = 900) {
  return {
    dataset: {}, attributes: {}, listeners: [], clientWidth: width, scrollWidth, scrollLeft: 0,
    setAttribute(name, value) { this.attributes[name] = value; },
    addEventListener(type, callback, options) { this.listeners.push({ type, callback, options }); }
  };
}
const tableContext = vm.createContext({
  document: { createElement: () => scrollElement() },
  rewritePublishedLocalLawLinks, rewriteCodeHTML: value => value, decorateCodeHTML() {}
});
function actual(name) {
  const start = source.indexOf(`function ${name}(`);
  const end = source.indexOf('\n}', start);
  assert.ok(start >= 0 && end > start, name);
  return source.slice(start, end + 2);
}
vm.runInContext(['bindHorizontalWheelScroll', 'renderCodeBlock'].map(actual).join('\n'), tableContext);
const html = '<table><tr><td rowspan="2">Roof slope</td><td>Attachment</td></tr></table>';
const table = tableContext.renderCodeBlock({ kind: 'table', html });
assert.equal(table.innerHTML, html, 'Column resizing preserves authored table cells, spans and text.');
assert.equal(table.tabIndex, 0, 'Tables support native keyboard scrolling.');
assert.equal(table.attributes['aria-label'], 'Code table');
assert.equal(table.listeners.length, 1, 'Tables handle horizontal gestures before the workspace.');
for (const selector of [
  '.code-table', '.research-answer-table-scroll',
  '.report-full-preview .report-preview-table'
]) {
  const rule = [...css.matchAll(/([^{}]+)\{([^{}]+)\}/g)]
    .find(match => /overflow-x:/.test(match[2]) &&
      match[1].replace(/\/\*[\s\S]*?\*\//g, '').split(',').some(value => value.trim() === selector));
  assert.ok(rule, `Missing table overflow rule: ${selector}`);
  if (selector === '.code-table') {
    assert.match(rule[2], /overflow-x:\s*auto;/, 'Wide source tables scroll within their Reader');
    assert.match(rule[2], /overflow-y:\s*hidden;/, 'Source tables do not create a vertical scroll area');
    assert.match(rule[2], /overscroll-behavior-x:\s*contain;/, 'Native table scrolling stays within the table');
  } else {
    assert.match(rule[2], /overflow-x:\s*clip;/, `${selector} keeps its current overflow behavior`);
    assert.match(rule[2], /overflow-y:\s*visible;/, `${selector} keeps its current vertical behavior`);
  }
}
assert.match(css, /\.code-table table\s*\{[^}]*width: max-content;/, 'Wide source tables retain their authored measure while scrolling.');
const workspace = scrollElement(1000, 3000);
tableContext.bindHorizontalWheelScroll(workspace);
tableContext.bindHorizontalWheelScroll(workspace);
assert.equal(workspace.listeners.length, 1, 'Rebinding the workspace does not duplicate its wheel handler.');
function wheel(values = {}, overTable = true) {
  const event = { deltaX: 0, deltaY: 0, deltaMode: 0, defaultPrevented: false,
    preventDefault() { this.defaultPrevented = true; }, ...values };
  if (overTable) table.listeners.forEach(listener => listener.callback(event));
  workspace.listeners[0].callback(event);
  return event;
}
assert.equal(wheel({ shiftKey: true, deltaY: 80 }).defaultPrevented, true, 'Shift wheel scrolls the table horizontally.');
assert.equal(table.scrollLeft, 80);
wheel({ deltaX: 120, deltaY: 2 });
assert.equal(table.scrollLeft, 200, 'Horizontal trackpad gestures reveal the table columns.');
assert.equal(workspace.scrollLeft, 0, 'Table gestures leave the workspace in place.');
assert.equal(wheel({ deltaY: 120 }).defaultPrevented, false, 'Ordinary vertical scrolling stays available.');
assert.equal(table.scrollLeft, 200);
wheel({ deltaX: -200 });
assert.equal(table.scrollLeft, 0);
assert.equal(wheel({ deltaX: -80 }).defaultPrevented, true, 'A table edge does not shift neighboring columns.');
wheel({ deltaX: 2, deltaMode: 1 });
assert.equal(table.scrollLeft, 32, 'Line-based wheels retain table pixel conversion.');
wheel({ deltaX: 1, deltaMode: 2 });
assert.equal(table.scrollLeft, 432, 'Page-based wheels use the table viewport.');
wheel({ deltaX: 200 });
assert.equal(table.scrollLeft, 500, 'The final table column can be reached.');
wheel({ deltaX: 120 });
assert.equal(workspace.scrollLeft, 0, 'The table right edge also keeps the workspace in place.');
for (const modifier of ['ctrlKey', 'metaKey']) {
  assert.equal(wheel({ [modifier]: true, deltaX: 40 }).defaultPrevented, false, 'Zoom gestures remain native.');
}
wheel({ deltaX: 120 }, false);
assert.equal(workspace.scrollLeft, 120, 'Horizontal gestures outside tables still move the workspace.');
assert.equal(table.scrollLeft, 500);
console.log('Reader tables passed: intact content, keyboard access, trackpad and Shift wheel scrolling, both edges, workspace isolation, vertical scrolling and zoom.');
