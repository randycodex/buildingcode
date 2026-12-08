import { definitionAppliesToSection } from './definition-matcher.js?v=20260917-definitions-v87';
import { definitionBundleID, definitionsForReader } from './reader-definition-registry.js?v=20260917-definitions-v87';
import { installDefinitionLinks } from './reader-definition-popover.js?v=20260917-definitions-v87';

const contexts=new WeakMap();
let registryPromise;
function loadRegistry() {
  if(!registryPromise)registryPromise=fetch('/web/reader-definition-registry.json?v=20260917-definitions-v87')
    .then(response=>{if(!response.ok)throw Error('Definition registry unavailable');return response.json();})
    .then(registry=>{if(registry.schemaVersion!==1||!Array.isArray(registry.books))throw Error('Unsupported definition registry');return registry;})
    .catch(error=>{registryPromise=null;throw error;});
  return registryPromise;
}
export function setReaderDefinitionContext(reader, chapter, codeVersion) {
  contexts.set(reader,{bundle:definitionBundleID(codeVersion),codeSectionID:chapter.codeSectionID,chapterNumber:chapter.chapterNumber,chapterID:chapter.id});
}

// Most sections in a chapter share the same vocabulary. Reuse their exact
// ordered list so the popover can reuse its compiled matcher, even when a
// handful of definitions have a narrower scope elsewhere in the chapter.
export function createChapterDefinitionLookup(entries) {
  const restricted = entries.filter(entry => entry.applicableSections || entry.applicableExactSections ||
    entry.excludedSections || entry.excludedExactSections);
  const restrictedSet = new Set(restricted);
  const byMembership = new Map();
  const bySection = new Map();
  const hasOccurrenceRules = entries.some(entry => entry.excludedOccurrences?.length);
  return sectionNumber => {
    const key = String(sectionNumber || '').trim().toUpperCase();
    if (bySection.has(key)) return bySection.get(key);
    let applicable = entries;
    if (restricted.length) {
      const membership = restricted.map(entry => definitionAppliesToSection(entry, key) ? '1' : '0').join('');
      if (!byMembership.has(membership)) {
        const included = new Set(restricted.filter((_, index) => membership[index] === '1'));
        byMembership.set(membership, entries.filter(entry => !restrictedSet.has(entry) || included.has(entry)));
      }
      applicable = byMembership.get(membership);
    }
    const selection = {entries: applicable, sectionNumber: hasOccurrenceRules ? key : ''};
    bySection.set(key, selection);
    return selection;
  };
}

export function decorateReaderDefinitions(root,reader) {
  const context=contexts.get(reader);
  if(!context?.bundle||context.codeSectionID==null)return;
  // Do not delay chapter rendering. The captured context belongs to this DOM
  // instance, so a later code switch cannot change its definition edition.
  void loadRegistry().then(registry=>{
    const entries=context.entries || (context.entries=definitionsForReader(registry,{...context,includeSectionScoped:true}));
    if(!entries.length)return;
    const lookup = context.lookup ||= createChapterDefinitionLookup(entries);
    for(const block of root.querySelectorAll('.annotated-code-block > :first-child')) {
      if (/\bdefinitions[.:]?\s*$/i.test(block.parentElement.dataset.sectionTitle || '')) continue;
      const sectionNumber=block.closest('[data-section-number]')?.dataset.sectionNumber;
      const selection = lookup(sectionNumber);
      const prose=block.matches('p,li,td,th')?[block]:[...block.querySelectorAll('p,li,td,th')].filter(node=>!node.querySelector('p,li,td,th'));
      for(const paragraph of prose.length?prose:[block])installDefinitionLinks(paragraph,selection.entries,selection);
    }
  }).catch(()=>{ /* Reading remains available if definitions are unavailable. */ });
}
