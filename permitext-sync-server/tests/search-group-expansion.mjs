import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
import {searchCitationQuery} from '../public/search-citation-query.js';
import {documentFixture} from './helpers/workflow-dom.mjs';
const source=await readFile(new URL('../public/app.js',import.meta.url),'utf8');
const extract=name=>{const start=source.indexOf(`function ${name}(`);assert.ok(start>=0,name);return source.slice(start,source.indexOf('\n}',start)+2);};
const c=vm.createContext({defaultSyncCodeVersion:'2022',repeatableUtilityKeys:new Set(['search']),
  normalizeSearchCodeFilters:value=>Array.isArray(value)?value:[],normalizeSearchHistorySplitRatio:value=>value,searchCitationQuery,
  researchCodeEdition:result=>result.codeVersion});
vm.runInContext(['normalizeSearchResultSources','newUtilityInstance','normalizeUtilityInstances','normalizeSearchInstance',
  'searchPositionState','searchResultSourceKey','bestExactSearchResult','resetSearchGroupExpansionForQuery','searchResultChapter',
  'escapeRegExp','searchResultMatchesExactQuery'].map(extract).join('\n'),c);
const all={querySuffix:''};
const matches=[{codePrefix:'MC',codeVersion:'2022'},{codePrefix:'BC',codeVersion:'2014'},{codePrefix:'BC',codeVersion:'2022'}];
const make=()=>c.newUtilityInstance('search',{id:'test',query:'concrete'});
const instance=make(),before=JSON.stringify(matches);
assert.equal(c.resetSearchGroupExpansionForQuery(instance,all),true);
assert.deepEqual(Array.from(instance.expandedResultSources),[],'A new search starts with every source collapsed');
instance.expandedResultSources=['BC|2014'];
instance.searchPosition.chapterExpansion={'MC|2022|10':false};
assert.equal(c.resetSearchGroupExpansionForQuery(instance,all),false,'Re-rendering the query preserves manual expansion');
const restored=c.normalizeUtilityInstances(JSON.parse(JSON.stringify({utilityInstances:[instance]})))[0];
assert.equal(c.resetSearchGroupExpansionForQuery(restored,all),false);
assert.deepEqual(Array.from(restored.expandedResultSources),['BC|2014'],'Manual expansion survives reload');
assert.equal(restored.searchPosition.chapterExpansion['MC|2022|10'],false);
for(const change of [()=>restored.query='steel',()=>restored.matchMode='exact',()=>restored.searchEdition='2014']){
 restored.expandedResultSources=['BC|2014'];
 change();assert.equal(c.resetSearchGroupExpansionForQuery(restored,all),true);
 assert.deepEqual(Array.from(restored.expandedResultSources),[]);
 assert.deepEqual(Object.keys(restored.searchPosition.chapterExpansion),[]);
}
restored.searchPosition.chapterExpansion={old:false};
assert.equal(c.resetSearchGroupExpansionForQuery(restored,{querySuffix:'&sourceScope=other'}),true);
assert.deepEqual(Object.keys(restored.searchPosition.chapterExpansion),[],'Source-scope changes reset query-specific chapter choices');
assert.equal(JSON.stringify(matches),before,'Presentation never changes result ranking or source records');
instance.query='';
c.resetSearchGroupExpansionForQuery(instance);
instance.query='concrete';
assert.equal(c.resetSearchGroupExpansionForQuery(instance,all),true);
assert.deepEqual(Array.from(instance.expandedResultSources),[],'Clearing and repeating a query starts collapsed');
const exact = {codePrefix:'PC', codeVersion:'2022', sectionNumber:'403.1'};
const exactMatches = [
  {codePrefix:'BC', codeVersion:'2022', sectionNumber:'403.1.1', snippet:'See section 403.1.'},
  exact,
  {...exact, codeVersion:'2014'}
];
assert.equal(c.bestExactSearchResult(exactMatches,'403.1'),exact);
assert.equal(c.bestExactSearchResult(exactMatches,'PC § 403.1.'),exact);
assert.equal(c.bestExactSearchResult(exactMatches,'§ 403.1'),exact);
assert.equal(c.bestExactSearchResult(exactMatches,'BC 403.1'),null);
assert.equal(c.bestExactSearchResult(exactMatches,'see 403.1'),null);
assert.equal(c.bestExactSearchResult([...exactMatches].reverse(),'PC 403.1'),exact,'2022 wins even when the historical edition arrives first');
const fire = {codePrefix:'FC',codeVersion:'2022',sectionNumber:'FC 403',matchedSubsection:{number:'403.1',heading:'403.1 General.'}};
assert.equal(c.bestExactSearchResult([{codePrefix:'FC',sectionNumber:'FC 407',snippet:'See FC 403.1.'},fire],'FC 403.1'),fire);
assert.equal(c.searchResultMatchesExactQuery(exact,'PC 403.1'),true);
assert.equal(c.searchResultMatchesExactQuery(exact,'BC 403.1'),false);
const direct = c.newUtilityInstance('search',{id:'direct',query:'403.1'});
assert.equal(c.resetSearchGroupExpansionForQuery(direct,all),true);
assert.deepEqual(Array.from(direct.expandedResultSources),[],'Exact citations start collapsed');
const chapter=result=>JSON.parse(JSON.stringify(c.searchResultChapter(result)));
assert.deepEqual(chapter({chapterID:7,chapterNumber:'7',chapterTitle:'Fire and Smoke Protection Features'}),{key:'7',label:'Chapter 7: Fire and Smoke Protection Features'});
assert.equal(chapter({navigationChapterID:'k',chapterID:'k2',navigationChapterNumber:'K',chapterNumber:'K2',chapterTitle:'Appendix K: Modified Industry Standards'}).label,'Appendix K: Modified Industry Standards');
assert.equal(chapter({chapterID:'zoning-12',chapterNumber:'12',chapterTitle:'Chapter 2: Construction of Language and Definitions'}).label,'Chapter 2: Construction of Language and Definitions');
assert.equal(chapter({chapterID:'2014-7',chapterNumber:'7',chapterTitle:'BC CHAPTER 7 - FIRE AND SMOKE PROTECTION FEATURES'}).label,'Chapter 7: FIRE AND SMOKE PROTECTION FEATURES','Historical metadata never repeats the chapter number');
assert.equal(chapter({chapterID:'opaque',chapterNumber:'',chapterTitle:''}).label,'Other matching provisions','Missing metadata never invents a chapter');
assert.notEqual(chapter({chapterID:'a"b'}).key,chapter({chapterID:'a/b'}).key);
const presentation=vm.createContext({researchCodeEdition:()=> '2022'});
vm.runInContext(['escapeRegExp','stripLeadingSectionNumber','searchResultPresentation'].map(extract).join('\n'),presentation);
const paragraph={codePrefix:'BC',sectionNumber:'2.1.',headerLine:'SECTION BC 403',title:'Stairs shall comply. '.repeat(20),headingLine:'SHALL APPLY TO ALL WALLS. '.repeat(15),snippet:'Stairs shall comply. '.repeat(20)};
const compact=presentation.searchResultPresentation(paragraph,'stairs');
assert.equal(compact.heading,'Code passage','A full legal paragraph never becomes a giant result heading');
assert.equal(compact.number,'2.1.');assert.match(compact.excerpt,/Stairs/);
assert.equal(presentation.searchResultPresentation(fire,'FC 403.1').number,'403.1');
const grouped = (result, query = "") => presentation.searchResultPresentation(result, query, {workspaceSearch:true});
const loads = {sectionNumber:'1607.1',title:'1607.1 General.',headingLine:'LIVE LOADS',snippet:'Table 1607.1 Minimum Uniformly Distributed Live Loads'};
assert.equal(grouped(loads,'Table 1607.1').number,'Table 1607.1');
assert.equal(grouped(loads,'1607.1').number,'1607.1');
assert.equal(grouped(loads,'live load').context,'LIVE LOADS');
assert.equal(grouped({...loads,snippet:'See Table 1607.11'},'Table 1607.1').number,'1607.1');
const definitions = grouped({sectionNumber:'FC 201', title:'Section FC 201 : General', snippet:'FC 201: General 201.1 Scope. The following terms shall have the meanings shown.'}, 'Scope');
assert.equal(definitions.number,'FC 201');
assert.equal(definitions.heading,'General');
assert.match(definitions.excerpt,/^201\.1 Scope\./);
assert.match(grouped({sectionNumber:'201',title:'General',snippet:'201.1 Scope. Definitions apply.'}).excerpt,/^201\.1 Scope\./);
assert.match(grouped({sectionNumber:'201',title:'Scope',snippet:'Scopes vary.'}).excerpt,/^Scopes vary\./);
const subsection = grouped({...fire,title:'FC 403 : Emergency preparedness',snippet:'The plan shall be provided.'}, '403.1');
assert.equal(subsection.number,'FC 403');
assert.equal(subsection.heading,'Emergency preparedness');
assert.match(subsection.excerpt,/^403\.1 General\./);
assert.equal(grouped({...fire,title:'Emergency preparedness',snippet:'… 403.1 General. The plan shall be provided.'}, '403.1').excerpt,
  '… 403.1 General. The plan shall be provided.');
console.log('Search expansion passed: collapsed defaults, manual expansion across reload, query and scope resets, exact-result ranking, and canonical chapter labels.');

{
  const document = documentFixture();
  const createElement = document.createElement;
  document.createElement = tag => {
    const node = createElement(tag);
    const classList = () => new Set(node.className.split(/\s+/).filter(Boolean));
    node.classList = {
      add(...names) { node.className = [...new Set([...classList(),...names])].join(' '); },
      toggle(name, enabled) {
        const names = classList();
        if (enabled) names.add(name);
        else names.delete(name);
        node.className = [...names].join(' ');
      }
    };
    node.removeAttribute = key => delete node.attributes[key];
    return node;
  };
  const nodes = Object.fromEntries(['domain','projectPane','field','input','label','status','results','codes','project','codesResults']
    .map(key => [key, document.createElement('div')]));
  nodes.projectPane.hidden = true;
  nodes.input.value = '';
  nodes.field.querySelector = selector => selector === 'span' ? nodes.label : nodes.input;
  nodes.projectPane.querySelector = selector => selector === '[role=status]' ? nodes.status : nodes.results;
  nodes.domain.querySelector = selector => selector.includes('"codes"') ? nodes.codes : nodes.project;
  const panel = {isConnected:true,classList:{toggle(){}},
    querySelector:selector=>({'.search-domain':nodes.domain,'.project-search':nodes.projectPane,
      '.search-dock > .search-box':nodes.field,'.search-results':nodes.codesResults})[selector]};
  const opened=[];
  let codesSearches=0, projectSearches=0, assistantUnavailable=false;
  let pendingAssistant;
  const project={id:'qa',name:'Egress project'};
  const calcContext=JSON.stringify(["qa","2152","2022","manual"]);
  let historyReads=0;
  const instance={query:''};
  const open=(choice,id)=>{opened.push([choice,id]);return true;};
  const context=vm.createContext({document, textNode:text=>Object.assign(document.createElement('text'),{textContent:text}), setTimeout,clearTimeout,notebookCatalogs:new Map(),syncNotebookNoteTabs(){},
    captureAccountRequest:()=>1,activeWorkspaceID:'qa',isCurrentAccountRequest:()=>true,activeAccount:()=>({}),
    workspaceProject:()=>project,workspacePrivatePresentationAllowed:()=>true,hasCapability:()=>true,
    setSearchRecentPopoverOpen(){},projectDetailKey:item=>item.id,releaseSurfaceVisibility:{coordination:false},
    initialProjectFoundationRevisions:new Map(),searchTimers:new Map(),renderSearchRecentPopover(){},
    renderSearchResults(_panel, search){
      nodes.codesResults.dataset.searchRenderToken=String(++codesSearches);
      nodes.codesResults.dataset.searchQuery=search.query.trim();
    },
    loadInitialNotebookCardList:async()=>({projectID:'qa',cards:[{id:'note',title:'Egress note',plainText:'Check egress width.'},
      {id:'archived',title:'Egress archive',archivedAt:'2026-01-01'}]}),
    requireCurrentAccountRequest(){},
    projectStructuredFacts:()=>[{label:"Egress zone",value:"A"}],
    openProjectDetailsScreen:kind=>open("Project",kind),
    calculationHasInput:()=>true,projectCalculationStore:()=>({projectRecords:()=>[{id:"calc",context:calcContext,input:{spaceName:"Egress area"}}],get:()=>({context:calcContext})}),
    openCalculatorColumn:async()=>{},calculationDraftViews:new Set([{card:{isConnected:true},projectID:"qa",context:calcContext,choose:id=>open("Calculator",id)}]),
    readSavedProjectPDF:async()=>({}),showSavedProjectPDF:report=>open("Report",report.id),
    postResearch:async path=>{
      if(path === "/reports/history/list"){historyReads++;return {reports:[{id:"v1",title:"Egress report",projectID:"qa",reportVersion:1,files:[{}]},
        {id:"other",title:"Egress",projectID:"foreign"}]};}
      projectSearches++;
      if(assistantUnavailable) throw new Error('Assistant unavailable');
      if(pendingAssistant) await pendingAssistant;
      return {conversations:[{id:'chat',title:'Egress review',searchSnippet:'Discuss egress.'}]};
    },
    researchConversationInWorkspace:()=>true,researchConversationTitle:item=>item.title,sectionTitleWithoutNumber:item=>item.title,
    findProjectEvidence:()=>[{id:'passage',sectionNumber:'1006.2.1',title:'Exit access',previewText:'Egress requirements.',codePrefix:'BC'}],
    codeTheme:()=>'building',openNotebookNoteColumn:(_project,item)=>open('Notes',item.id),
    openResearchConversation:id=>open('Assistant',id),openSavedItemInReader:item=>open('Saved passages',item.id)});
  vm.runInContext(['installProjectSearch','createSearchResultDisclosure','createSearchResultRow','resultOrdinal',
    'projectSearchPreview','projectSearchEvidenceText','searchGroupCountText','appendHighlighted'].map(extract).join('\n'),context);
  const projectSearch=context.installProjectSearch(panel,'search',instance);
  nodes.project.dispatch('click');
  nodes.input.value=instance.query='egress';
  let releaseAssistant;
  pendingAssistant=new Promise(resolve=>{releaseAssistant=resolve;});
  const pending=projectSearch.search();
  nodes.codes.dispatch('click');
  nodes.project.dispatch('click');
  assert.equal(projectSearches,1,'Returning to Project does not start a second in-flight request.');
  releaseAssistant();
  pendingAssistant=undefined;
  await pending;
  assert.equal(context.notebookCatalogs.get("qa")[0].id,"note","Search refreshes the Notes list");
  const cards=nodes.results.querySelectorAll('.project-search-result-card');
  assert.deepEqual(cards.map(card=>card.querySelector('.search-chapter-title').textContent),['Notes','Assistant','Saved passages','Context','Zoning','Calculations','Report versions']);
  cards.forEach((card,index)=>{
    assert.equal(card.querySelector('.search-chapter-count').textContent,'1');
    assert.equal(card.querySelector('.result-ordinal').textContent,`${index+1}.`);
    assert.ok(card.querySelector('mark'), 'Each source highlights the matching text.');
  });
  for(const card of cards) await card.querySelector('.result-row-main').handlers.click[0]();
  assert.deepEqual(opened,[['Notes','note'],['Assistant','chat'],['Saved passages','passage'],['Project','context'],['Project','facts'],['Calculator','calc'],['Report','v1']]);
  const notes=cards[0].querySelector('details');
  notes.open=false;
  notes.dispatch('toggle');
  for(let index=0;index<3;index++){
    nodes.codes.dispatch('click');
    nodes.project.dispatch('click');
  }
  assert.equal(codesSearches,1,'Codes submits a query that was edited in Project only once.');
  assert.equal(projectSearches,1,'Project reuses completed results across scope switches.');
  assert.equal(nodes.results.querySelector('details'),notes,'Project retains the rendered disclosure and its state.');

  assistantUnavailable=true;
  await projectSearch.search({refresh:true});
  assert.match(nodes.status.textContent,/Assistant could not be searched/);
  assert.equal(nodes.results.querySelector('details').open,false,'Refreshing preserves a manually collapsed group.');
  nodes.codes.dispatch('click');
  nodes.project.dispatch('click');
  assert.equal(historyReads,1,'Changing scopes and retrying Assistant reuse the project report catalog.');
  assert.equal(projectSearches,2,'A partial failure retains usable results until an explicit refresh or query change.');

  assistantUnavailable=false;
  pendingAssistant=new Promise(()=>{});
  context.setTimeout=fn=>setTimeout(fn,5);
  nodes.input.value=instance.query='slow';
  await projectSearch.search();
  assert.match(nodes.status.textContent,/Assistant could not be searched/);
  pendingAssistant=undefined;
  context.setTimeout=setTimeout;
  nodes.input.value=instance.query='exit';
  const changing=projectSearch.search();
  context.initialProjectFoundationRevisions.set('qa',1);
  await changing;
  assert.doesNotMatch(nodes.status.textContent,/Searching project/);
  nodes.codes.dispatch('click');
  assert.equal(projectSearches,5,'Editing the query submits a fresh Project search.');
  assert.equal(codesSearches,2,'Codes loads the updated query once on return.');
}
console.log('Project Search cards passed: grouped rows, result destinations, and in-flight and completed result reuse across scopes.');
