// Starter headings are copied only into an empty draft. A saved template
// never contains project sources, notebook content, or report body text.
export const reportStarters = Object.freeze({
  'Company letterhead':[],
  'Building code analysis':['Project scope','Applicable codes','Occupancy classification','Construction type','Height and area','Means of egress','Fire protection','Accessibility','Items for coordination'],
  'Zoning analysis':['Site and zoning district','Use regulations','Floor area','Height and setback','Yards and open space','Parking and loading','Open questions'],
  'Code compliance report':['Scope of review','Applicable requirements','Compliance findings','Outstanding items','Recommendations'],
  'Client memorandum':['Purpose','Background','Findings','Next steps']
});
export function templateHeadings(sections=[]) {
  if(!Array.isArray(sections) || sections.length>40)throw Error('Use up to 40 headings per template.');
  return sections.map(text=>{
    if(typeof text!=='string' || text.length>250)throw Error('Limit each template heading to 250 characters.');
    return text.replace(/\s+/g,' ').trim();
  }).filter(Boolean);
}
export function applyReportTemplate(draft,template) {
  if(!template){draft.letterhead=null;return;}
  const {sections=[],paper,...letterhead}=structuredClone(template);
  const headings=templateHeadings(sections);
  draft.letterhead=letterhead;
  if(paper)draft.pageFormat=paper;
  if(draft.introduction?.trim() || draft.blocks.some(b=>!['heading','paragraph','list'].includes(b.kind) ||
    b.derivedFrom || b.notebookDocument || b.text?.trim() || b.items?.some(text=>text.trim())))return;
  if(headings.length)draft.blocks=headings.flatMap(text=>[
    {id:crypto.randomUUID(),kind:'heading',headingLevel:1,text,sourceClassification:'user-authored'},
    {id:crypto.randomUUID(),kind:'paragraph',text:'',blankLine:true,sourceClassification:'user-authored'}
  ]);
}
