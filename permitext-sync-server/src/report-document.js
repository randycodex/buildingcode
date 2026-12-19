import {renderReportElement} from '../public/report-elements.js';
import {validatedReportStyle,reportParagraphOptions} from '../public/report-typography.js';
import {Node, Extension} from '@tiptap/core';
import {Plugin, TextSelection} from '@tiptap/pm/state';
import {canonicalReportRuns,reportBlockRuns,reportRunsDocument,reportDocumentRuns,reportRunsText} from '../public/report-rich-text.js';

const editable = block=>!block.derivedFrom && !block.notebookDocument && ['paragraph','heading','list'].includes(block.kind);
const freshID=()=>crypto.randomUUID();
const attrsFor = block=>({...validatedReportStyle(block,reportParagraphOptions),id:block.id,kind:block.kind,paragraphStyle:block.paragraphStyle||null,headingLevel:block.headingLevel||1,listStyle:block.listStyle||'bullet'});
const textNode = block=>({
  type:'paragraph',attrs:attrsFor(block),
  content:reportRunsDocument(reportBlockRuns(block)).content.flatMap((p,i)=>[...(i?[{type:'hardBreak'}]:[]),...p.content])
});
const paragraph = ()=>({type:'paragraph',attrs:{id:freshID()}});
export function reportEditorContent(draft) {
  const content=draft.blocks.map(block=>editable(block)?textNode(block):{type:'reportSource',attrs:{id:block.id}});
  if(draft.introduction) content.unshift(textNode({id:'__introduction',kind:'paragraph',text:draft.introduction}));
  if(content.at(-1)?.type!=='paragraph') content.push(paragraph());
  return {type:'doc',content};
}

export function storeReportDocument(draft,json) {
  const previous=new Map(draft.blocks.map(b=>[b.id,b]));
  let introduction='';
  const blocks=[];
  for(const node of json.content) {
    const {id,kind,headingLevel,listStyle}=node.attrs;
    const old=previous.get(id);
    if(node.type==='reportSource') {
      if(!old || editable(old)) throw Error('The linked source is unavailable.');
      blocks.push(old);
      continue;
    }
    const runs=canonicalReportRuns(reportDocumentRuns({content:[node]}),{list:kind==='list',paragraph:kind==='paragraph'});
    const text=reportRunsText(runs);
    if(id==='__introduction' && !blocks.length && kind==='paragraph' && runs.every(r=>Object.keys(r).length===1)) {
      introduction=text;
      continue;
    }
    const block=old || {id,sourceClassification:'user-authored'};
    delete block.paragraphStyle;delete block.text; delete block.items; delete block.listStyle; delete block.headingLevel;
    block.kind=kind;
    for(const key of Object.keys(reportParagraphOptions)) delete block[key];
    Object.assign(block,validatedReportStyle(node.attrs,reportParagraphOptions));
    if(kind==='list') {
      block.items=text.split('\n');
      if(listStyle==='ordered') block.listStyle=listStyle;
    } else block.text=text;
    if(kind==='heading') {
      block.headingLevel=headingLevel;
      if(node.attrs.paragraphStyle)block.paragraphStyle=node.attrs.paragraphStyle;
    }
    if(kind==='paragraph' && !text && node!==json.content.at(-1)) block.blankLine=true;
    else delete block.blankLine;
    if(runs.some(run=>Object.keys(run).length>1)) block.richText=runs; else delete block.richText;
    blocks.push(block);
  }
  draft.introduction=introduction;
  draft.blocks.splice(0,draft.blocks.length,...blocks);
}

export function documentExtensions({draft,describe,inspect,loadSource,openEvidence,onError}) {
  const source = Node.create({
    name:'reportSource',group:'block',atom:true,selectable:true,
    addAttributes:()=>({id:{default:null,rendered:false}}),
    renderHTML:({node})=>['div',{'data-report-source':node.attrs.id},describe(node.attrs.id)],
    addNodeView:()=>({node,editor})=>{
      const dom=document.createElement('div');
      dom.className='report-writing-source';
      dom.dataset.blockId=node.attrs.id;
      dom.contentEditable='false';
      const label=document.createElement('strong');label.textContent=describe(node.attrs.id);
      const show=document.createElement('button');show.type='button';show.textContent='View on page';
      show.onclick=()=>inspect(node.attrs.id);
      dom.append(label,show);
      const block=draft.blocks.find(b=>b.id===node.attrs.id);
      if(block?.kind==='documentElement') {
        dom.dataset.element=block.element;
        if(block.element==='table') show.textContent='Edit table';
        else show.remove();
        renderReportElement(dom,block,draft);
        if(block.element==='contents') {
          dom.onmousedown=event=>event.preventDefault();
          dom.onclick=event=>{
            const link=event.target.closest('[data-heading]');
            if(link)focusReportNode(editor,link.dataset.heading);
          };
        }
      }
      if(block?.text) dom.append(document.createTextNode(block.text));
      let live=true;
      if(block?.kind==='evidence') {
        const reader=document.createElement('button');reader.type='button';reader.textContent='Open in Reader';
        reader.onclick=()=>openEvidence(block);dom.append(reader);
      }
      if(block?.sourceID) {
        const preview=document.createElement('div');
        preview.className='report-writing-preview';preview.textContent='Loading source…';dom.append(preview);
        loadSource(block).then(parts=>{
          if(!live)return;
          preview.replaceChildren();
          for(const part of parts) {
            if(part.kind==='table') renderReportElement(preview,{element:'table',rows:part.rows},draft);
            else {
              const content=document.createElement('div');
              content.textContent=[part.label,part.text||part.caption].filter(Boolean).join('\n');
              preview.append(content);
            }
          }
        }).catch(()=>{if(live)preview.textContent='Source preview unavailable. Open Pages to review.';});
      }
      return {dom,destroy:()=>{live=false;},ignoreMutation:()=>true};
    }
  });
  const body = Node.create({
    name:'paragraph',group:'block',content:'inline*',
    addAttributes:()=>({
      ...Object.fromEntries(Object.keys(reportParagraphOptions).map(key=>[key,{default:null,rendered:false}])),
      id:{default:null,rendered:false,keepOnSplit:false},
      paragraphStyle:{default:null,rendered:false,keepOnSplit:false},
      kind:{default:'paragraph',rendered:false},headingLevel:{default:1,rendered:false},listStyle:{default:'bullet',rendered:false}
    }),
    parseHTML:()=>[...['p','h1','h2','h3'].map((tag,level)=>({tag,getAttrs:el=>{
      const attrs=level?{kind:'heading',headingLevel:level}:{};
      if(level && ['title','subtitle'].includes(el.dataset.paragraphStyle))attrs.paragraphStyle=el.dataset.paragraphStyle;
      if(!level && el.dataset.kind==='list')Object.assign(attrs,{kind:'list',listStyle:el.dataset.list==='ordered'?'ordered':'bullet'});
      for(const [key,choices] of Object.entries(reportParagraphOptions)) {
        const value=el.dataset[key];
        if(value && Object.hasOwn(choices,value))attrs[key]=value;
      }
      return attrs;
    }})),{tag:'div'},
      {tag:'li',getAttrs:el=>({kind:'list',listStyle:el.parentElement?.tagName==='OL'?'ordered':'bullet'})}],
    renderHTML:({node})=>{
      const {kind,headingLevel,id,listStyle}=node.attrs;
      const {alignment,lineSpacing,indent,spaceAfter}=validatedReportStyle(node.attrs,reportParagraphOptions);
      const style=[alignment && 'text-align:'+alignment,lineSpacing && 'line-height:'+lineSpacing,
        indent && 'padding-left:'+Number(indent)*18+'pt',spaceAfter && 'margin-bottom:'+spaceAfter+'pt'].filter(Boolean).join(';');
      return [kind==='heading'?'h'+headingLevel:'p',{style,'data-alignment':alignment,'data-line-spacing':lineSpacing,'data-indent':indent,'data-space-after':spaceAfter,'data-paragraph-style':node.attrs.paragraphStyle,'data-block-id':id,'data-kind':kind,'data-list':listStyle},0];
    },
    addKeyboardShortcuts(){return {
      Tab:()=>this.editor.state.selection.$from.parent.attrs.kind==='list' &&
        this.editor.commands.updateAttributes('paragraph',{indent:String(Math.min(4,Number(this.editor.state.selection.$from.parent.attrs.indent)+1))}),
      'Shift-Tab':()=>this.editor.state.selection.$from.parent.attrs.kind==='list' &&
        this.editor.commands.updateAttributes('paragraph',{indent:String(Math.max(0,Number(this.editor.state.selection.$from.parent.attrs.indent)-1))}),
      Enter:()=>{
        const {selection}=this.editor.state;
        if(selection.$from.parent.attrs.kind==='list') {
          if(!selection.$from.parent.content.size) return this.editor.commands.updateAttributes('paragraph',{kind:'paragraph'});
          return this.editor.commands.splitBlock();
        }
        if(selection.$from.parent.attrs.kind==='heading' && selection.$from.parentOffset===selection.$from.parent.content.size)
          return this.editor.chain().splitBlock().updateAttributes('paragraph',{kind:'paragraph'}).run();
        return false;
      }
    };}
  });
  // Splits and pasted paragraphs get distinct identities. Sources can only
  // originate from a project selection and cannot be forged through HTML.
  const identities=Extension.create({name:'reportIDs',addProseMirrorPlugins(){return [new Plugin({
    filterTransaction(tr){
      if(!tr.docChanged) return true;
      let message='';
      if(tr.doc.childCount>200+Number(tr.doc.firstChild?.attrs.id==='__introduction')+Number(tr.doc.lastChild?.isTextblock && !tr.doc.lastChild.content.size)) message='This report has reached the paragraph limit.';
      tr.doc.forEach(node=>{
        if(node.isTextblock && node.content.size>20000) message='Paragraphs can contain up to 20,000 characters.';
        if(node.attrs.kind==='list' && node.textBetween(0,node.content.size,'','\n').split('\n').some(item=>item.length>2000)) message='List items can contain up to 2,000 characters.';
        if(node.attrs.kind==='heading' && node.textContent.length>500) message='Headings can contain up to 500 characters.';
      });
      if(message) onError(message);
      return !message;
    },
    appendTransaction(transactions,_,state) {
      if(!transactions.some(tr=>tr.docChanged)) return null;
      const seen=new Set(),tr=state.tr;
      state.doc.forEach((node,pos,index)=>{
        let {id}=node.attrs;
        if(!id || seen.has(id) || (id==='__introduction' && (index || node.attrs.kind!=='paragraph' || node.content.content.some(n=>n.marks.length) || Object.keys(reportParagraphOptions).some(key=>node.attrs[key])))) {
          id=freshID();tr.setNodeMarkup(pos,undefined,{...node.attrs,id});
        }
        seen.add(id);
      });
      return tr.docChanged?tr:null;
    }
  })];}});
  return [Node.create({name:'doc',topNode:true,content:'block+'}),body,source,identities];
}

export function focusReportNode(editor,id) {
  let at;
  editor.state.doc.forEach((node,pos)=>{if(node.attrs.id===id) at=pos;});
  if(at===undefined) {editor.commands.focus('start');return;}
  const {tr,doc}=editor.state;
  const node=doc.nodeAt(at);
  if(node.isTextblock) editor.view.dispatch(tr.setSelection(TextSelection.create(doc,at+1)).scrollIntoView());
  else editor.commands.setNodeSelection(at);
  editor.commands.focus();
  editor.view.nodeDOM(at)?.scrollIntoView({block:'nearest'});
}

// Remember the position while the source picker loads. Never split newer text
// using a stale offset if the author kept typing during the request.
export function captureSourcePosition(editor,draft,afterID) {
  const {$from}=editor.state.selection;
  const node=$from.parent, offset=$from.parentOffset;
  if(!node.isTextblock || node.attrs.id!==afterID || offset===node.content.size) return null;
  const block=draft.blocks.find(item=>item.id===afterID);
  if(!block) return null;
  const original=JSON.stringify(block);
  return inserted=>{
    if(!inserted.length || JSON.stringify(block)!==original) return;
    const index=draft.blocks.indexOf(block);
    if(index<0 || draft.blocks[index+1]!==inserted[0]) return;
    if(offset===0) {
      draft.blocks.splice(index+1,inserted.length);
      draft.blocks.splice(index,0,...inserted);
      return block.id;
    }
    const tail=node.cut(offset).toJSON();
    tail.attrs={...tail.attrs,id:freshID()};
    const split={blocks:[structuredClone(block)]};
    storeReportDocument(split,{content:[node.cut(0,offset).toJSON(),tail]});
    draft.blocks.splice(index,1,split.blocks[0]);
    draft.blocks.splice(index+inserted.length+1,0,split.blocks[1]);
    return tail.attrs.id;
  };
}
