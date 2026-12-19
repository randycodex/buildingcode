import {writingLayout} from './report-writing-layout.js';
import {reportElementLabels} from '../public/report-elements.js';
import {reportInlineCSS,reportTypeOptions,reportParagraphOptions} from '../public/report-typography.js';
import {captureSourcePosition,documentExtensions,reportEditorContent,storeReportDocument,focusReportNode} from './report-document.js';
import {Editor, Node, Mark, mergeAttributes} from '@tiptap/core';
import Bold from '@tiptap/extension-bold';
import Italic from '@tiptap/extension-italic';
import Strike from '@tiptap/extension-strike';
import Underline from '@tiptap/extension-underline';
import Text from '@tiptap/extension-text';
import {UndoRedo} from '@tiptap/extensions';
import {canonicalReportRuns, reportRunsText, reportBlockRuns, reportRunsDocument, reportDocumentRuns, reportLinkURL} from '../public/report-rich-text.js';
import {createReportSourceFormatting} from '../public/report-source-formatting.js';

const Document = Node.create({name:'doc', topNode:true, content:'paragraph+'});
const Paragraph = Node.create({name:'paragraph', group:'block', content:'inline*', parseHTML:() => [{tag:'p'}, {tag:'div'}, {tag:'h1'}, {tag:'h2'}, {tag:'h3'}, {tag:'li'}], renderHTML:() => ['p',0]});
const HardBreak = Node.create({name:'hardBreak', inline:true, group:'inline', selectable:false,
  parseHTML:() => [{tag:'br'}], renderHTML:() => ['br'],
  addKeyboardShortcuts() {return {'Shift-Enter':() => this.editor.commands.insertContent({type:'hardBreak'})};}});
const Footnote=Mark.create({name:'footnote',inclusive:false,
  addAttributes:()=>({note:{default:'',rendered:false}}),
  parseHTML:()=>[{tag:'span[data-footnote]',getAttrs:el=>el.title.trim() && el.title.length<=500?{note:el.title}:false}],
  renderHTML:({mark})=>['span',{'data-footnote':'',title:mark.attrs.note},0]
});
const ReportType=Mark.create({name:'reportType',
  addAttributes:()=>Object.fromEntries(Object.keys(reportTypeOptions).map(key=>[key,{default:null,rendered:false}])),
  parseHTML:()=>[{tag:'span[data-report-type]',getAttrs:el=>{
    const attrs={};
    for(const [key,choices] of Object.entries(reportTypeOptions)) {
      const value=el.dataset[key];
      if(value && Object.hasOwn(choices,value))attrs[key]=value;
    }
    return Object.keys(attrs).length?attrs:false;
  }}],
  renderHTML:({mark})=>['span',{'data-report-type':'',style:reportInlineCSS(mark.attrs),
    'data-font-family':mark.attrs.fontFamily,'data-font-size':mark.attrs.fontSize,
    'data-text-color':mark.attrs.textColor,'data-highlight-color':mark.attrs.highlightColor},0]
});
const Highlight = Mark.create({name:'highlight', parseHTML:() => [{tag:'mark'}], renderHTML:() => ['mark',0]});
const Link = Mark.create({name:'link', inclusive:false,
  addAttributes:() => ({href:{default:null, parseHTML:element => reportLinkURL(element.getAttribute('href')) || null}}),
  parseHTML:() => [{tag:'a[href]', getAttrs:element => reportLinkURL(element.getAttribute('href')) ? {} : false}],
  renderHTML:({HTMLAttributes}) => ['a',mergeAttributes(HTMLAttributes,{rel:'noopener noreferrer'}),0]});
const icon = paths => `<svg viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.4" aria-hidden="true">${paths.map(d=>`<path d="${d}"/>`).join('')}</svg>`;
export const reportHighlightIcon = icon(['M5 12l6-8 5 4-6 8-5-4Z','M5 12l-2 5h6','M2 19h15']);

export function createReportFormatting({onChange, onInsert, onUndo, onRedo, canUndo = () => false, canRedo = () => false, onError = () => {}, isCurrent = () => true}) {
  const toolbar = document.createElement('div');
  toolbar.className = 'report-format-toolbar';
  toolbar.setAttribute('role','toolbar'); toolbar.setAttribute('aria-label','Report formatting');
  let current = null, stopped = false, linkSession = null;
  const editors = new Set(), controls = [];
  const sourceFormatting = createReportSourceFormatting({onChange,isCurrent});
  const valid = () => !stopped && isCurrent() && current && !current.editor.isDestroyed && current.element.isConnected;
  const refresh = () => {
    undo.disabled = stopped || !isCurrent() || !canUndo();
    redo.disabled = stopped || !isCurrent() || !canRedo();
    const enabled = Boolean(valid());
    controls.forEach(control => {control.disabled = !enabled;});
    for (const [name, button] of marks) button.setAttribute('aria-pressed', String(enabled && current.editor.isActive(name)));
    if (sourceFormatting.hasSelection()) {
      for (const [name,button] of marks) {
        button.disabled = false;
        button.setAttribute('aria-pressed',String(sourceFormatting.isActive(name)));
      }
    }
    if (enabled) {
      style.value = current.block.paragraphStyle || (current.block.kind === 'heading' ? `heading-${current.block.headingLevel || 1}` : 'paragraph');
      bullets.setAttribute('aria-pressed',String(current.block.kind === 'list' && current.block.listStyle !== 'ordered'));
      numbers.setAttribute('aria-pressed',String(current.block.kind === 'list' && current.block.listStyle === 'ordered'));
    }
  };
  const button = (label, html, handler, needsEditor = true) => {
    const element = document.createElement('button'); element.type = 'button';
    element.title = label; element.setAttribute('aria-label',label); element.innerHTML = html;
    element.addEventListener('mousedown',event => event.preventDefault());
    element.addEventListener('click',() => {if (!stopped && isCurrent() && (!needsEditor || valid())) handler();});
    if (needsEditor) controls.push(element);
    return element;
  };
  const marks = new Map();
  const undo = button('Undo',icon(['M7 4 3 8l4 4','M3 8h8a5 5 0 0 1 0 10H8']),() => onUndo?.(),false);
  undo.className = 'report-format-undo'; undo.title = 'Undo (⌘Z / Ctrl+Z)'; toolbar.append(undo);
  const redo = button('Redo',icon(['M13 4l4 4-4 4','M17 8H9a5 5 0 0 0 0 10h3']),() => onRedo?.(),false);
  redo.className = 'report-format-redo'; redo.title = 'Redo (⌘⇧Z / Ctrl+Shift+Z)'; toolbar.append(redo);
  for (const [mark,label,html] of [['bold','Bold','<strong>B</strong>'],['italic','Italic','<em>I</em>'],['underline','Underline','<u>U</u>'],['strike','Strikethrough','<s>S</s>'],['highlight','Highlight',reportHighlightIcon]]) {
    const control = button(label,html,() => {
      try {
        if (sourceFormatting.hasSelection()) sourceFormatting.toggle(mark);
        else if (valid()) current.editor.chain().focus().toggleMark(mark).run();
        refresh();
      } catch (error) {onError(error.message);}
    },false);
    controls.push(control);
    control.className = `report-format-${mark}`; marks.set(mark,control); toolbar.append(control);
  }
  const style = document.createElement('select'); style.setAttribute('aria-label','Text style'); style.title = 'Text style';
  for (const [value,label] of [['paragraph','Body'],['title','Title'],['subtitle','Subtitle'],['heading-1','Heading 1'],['heading-2','Heading 2'],['heading-3','Heading 3']]) {
    const option = document.createElement('option'); option.value = value; option.textContent = label; style.append(option);
  }
  const paintBlock = entry => {
    entry.element.dataset.kind = entry.block.kind;
    entry.element.dataset.headingLevel = String(entry.block.headingLevel || 1);
    entry.element.dataset.listStyle = entry.block.listStyle || 'bullet';
    entry.element.querySelector('[contenteditable]')?.setAttribute('aria-label',`Report ${entry.block.kind === 'list' ? 'list items' : entry.block.kind}`);
  };
  const store = (entry, typing = false) => {
    const runs = canonicalReportRuns(reportDocumentRuns(entry.editor.getJSON()), {
      list: entry.block.kind === 'list',
      paragraph: entry.block.kind === 'paragraph'
    });
    if (entry.block.kind === 'list') {entry.block.items = reportRunsText(runs).split('\n'); delete entry.block.text;}
    else {entry.block.text = reportRunsText(runs); delete entry.block.items;}
    entry.block.richText = runs;
    onChange(entry.block,{group:typing ? `text:${entry.block.id}` : null}); refresh();
  };
  const changeKind = (kind, props = {}) => {
    if (!valid()) return;
    if(current.continuous) {
      current.editor.chain().focus().updateAttributes('paragraph',{kind,paragraphStyle:null,headingLevel:1,listStyle:'bullet',...props}).run();
      return;
    }
    current.block.kind = kind; delete current.block.headingLevel; delete current.block.listStyle;delete current.block.paragraphStyle;
    Object.assign(current.block,props); paintBlock(current); store(current); current.editor.commands.focus();
  };
  style.addEventListener('change',()=>{
    if(style.value==='paragraph')changeKind('paragraph');
    else if(style.value.startsWith('heading'))changeKind('heading',{headingLevel:Number(style.value.slice(-1))});
    else changeKind('heading',{headingLevel:style.value==='title'?1:2,paragraphStyle:style.value});
  });
  controls.push(style); toolbar.append(style);
  const bullets = button('Bulleted list',icon(['M7 5h10M7 10h10M7 15h10','M3 4.5h.5v.5H3zM3 9.5h.5v.5H3zM3 14.5h.5v.5H3z']),
    () => changeKind(current.block.kind === 'list' && current.block.listStyle !== 'ordered' ? 'paragraph' : 'list',{listStyle:'bullet'}));
  const numbers = button('Numbered list',icon(['M8 5h9M8 10h9M8 15h9','M2 3h1v4M2 9c3-2 3 1 0 3h3M2 15h2l-1 1c3 0 2 3-1 2']),
    () => changeKind(current.block.kind === 'list' && current.block.listStyle === 'ordered' ? 'paragraph' : 'list',{listStyle:'ordered'}));
  toolbar.append(bullets,numbers);
  const link = document.createElement('span'); link.className = 'report-format-link';
  const linkButton = button('Link',icon(['M8 6l2-2a4 4 0 0 1 6 6l-2 2M12 14l-2 2a4 4 0 0 1-6-6l2-2M7 13l6-6']),() => {
    if (linkSession) {closeLink(); return;}
    const {from,to} = current.editor.state.selection;
    const selectedText = current.editor.state.doc.textBetween(from,to,'\n');
    linkSession = {entry:current,doc:current.editor.state.doc,from,to,label:selectedText.replace(/\n/g,' ')};
    url.value = current.editor.getAttributes('link').href || '';
    linkText.value = linkSession.label;
    error.textContent = ''; form.hidden = false; linkButton.setAttribute('aria-expanded','true'); url.focus();
  });
  linkButton.setAttribute('aria-expanded','false');
  const form = document.createElement('form'); form.className = 'report-format-link-form'; form.hidden = true;
  const url = document.createElement('input'); url.type = 'text'; url.placeholder = 'https://'; url.setAttribute('aria-label','Link URL');
  const linkText = document.createElement('input'); linkText.type = 'text'; linkText.setAttribute('aria-label','Link text');
  const error = document.createElement('p'); error.setAttribute('role','alert');
  for (const [label,input] of [['URL',url],['Text',linkText]]) {const row = document.createElement('label'); row.textContent = label; row.append(input); form.append(row);}
  const closeLink = () => {form.hidden = true; linkSession = null; linkButton.setAttribute('aria-expanded','false');};
  const restoreLink = () => {
    if (!valid() || !linkSession || linkSession.entry !== current || current.editor.state.doc !== linkSession.doc) {
      error.textContent = 'The Report changed. Select the link location again.'; return false;
    }
    current.editor.commands.setTextSelection({from:linkSession.from,to:linkSession.to}); return true;
  };
  form.addEventListener('submit',event => {
    event.preventDefault(); const href = reportLinkURL(url.value);
    if (!href) {error.textContent = 'Use an HTTP, HTTPS, or mailto URL.'; return;}
    if (!restoreLink()) return;
    const {from,to} = linkSession;
    const chain = current.editor.chain().focus();
    if (from === to || linkText.value !== linkSession.label) chain.insertContent({type:'text',text:linkText.value || href,marks:[{type:'link',attrs:{href}}]});
    else chain.setMark('link',{href});
    chain.run(); closeLink();
  });
  form.addEventListener('keydown',event => {if (event.key === 'Escape') {event.preventDefault(); closeLink(); if (valid()) current.editor.commands.focus();}});
  const apply = document.createElement('button'); apply.type = 'submit'; apply.textContent = 'Apply link';
  const unlink = button('Remove link','Remove link',() => {if (restoreLink()) {current.editor.chain().focus().extendMarkRange('link').unsetMark('link').run(); closeLink();}});
  const cancel = button('Cancel','Cancel',() => {closeLink(); if (valid()) current.editor.commands.focus();},false);
  form.append(error,apply,unlink,cancel); link.append(linkButton,form); toolbar.append(link);
  const insert = document.createElement('details'); insert.className = 'report-format-insert';
  const summary = document.createElement('summary'); summary.textContent = 'Insert'; summary.setAttribute('aria-label','Insert report content');
  const menu = document.createElement('div'); menu.className = 'report-format-insert-menu';
  for (const [kind,label] of [['heading','Heading'],['paragraph','Paragraph'],['list','Bulleted list'],['ordered','Numbered list'],['source','Source']]) {
    menu.append(button(label,label,() => {insert.open = false; onInsert(kind);},false));
  }
  insert.append(summary,menu); toolbar.append(insert);
  const group = (label, ...items) => {
    const element = document.createElement('div'); element.className = 'format-toolbar-group';
    element.setAttribute('role','group'); element.setAttribute('aria-label',label);
    element.append(...items); return element;
  };
  toolbar.replaceChildren(group('History',undo,redo), group('Text style',style),
    group('Emphasis',...marks.values()), group('Paragraph',bullets,numbers), group('Insert',link,insert));
  const focusOut = event => {if (!toolbar.contains(event.relatedTarget)) {insert.open = false; if (linkSession) closeLink();}};
  toolbar.addEventListener('focusout',focusOut);
  const selectionChanged = () => {
    sourceFormatting.capture();
    if (valid()) {
      const selection = window.getSelection();
      if (selection?.anchorNode && !current.element.contains(selection.anchorNode) && !toolbar.contains(document.activeElement)) {
        current = null;
      }
    }
    refresh();
  };
  document.addEventListener('selectionchange',selectionChanged);
  const api = {
    element:toolbar,
    refreshHistory:() => {
      undo.disabled = stopped || !isCurrent() || !canUndo();
      redo.disabled = stopped || !isCurrent() || !canRedo();
    },
    registerSource:(block,element,part) => sourceFormatting.register(block,element,part),
    unregisterSource:container => sourceFormatting.unregister(container),
    sourceSnapshotRuns:(block,text) => sourceFormatting.snapshotRuns(block,text),
    mountDocument({draft,projectName,describe,inspect,loadSource,openEvidence,onSelect,onEdit}) {
      for(const [kind,label] of Object.entries({...reportElementLabels,citation:'Code citation',comparison:'Code comparison'}))
        menu.append(button(label,label,()=>{insert.open=false;onInsert(kind);},false));
      const element=document.createElement('div');
      element.className='report-writing-paper';
      menu.append(button('Footnote','Footnote',()=>{
        insert.open=false;
        const {selection}=editor.state;
        const note=editor.getAttributes('footnote').note;
        if(!note && (selection.empty || selection.$from.parent!==selection.$to.parent || !selection.$from.parent.isTextblock)) {
          onError('Select text within one paragraph to add a footnote.');return;
        }
        const value=window.prompt('Footnote (up to 500 characters). Clear the text to remove it.',note||'');
        if(value===null)return;
        if(value.length>500){onError('Footnotes are limited to 500 characters.');return;}
        const chain=editor.chain().focus().extendMarkRange('footnote');
        if(value.trim())chain.setMark('footnote',{note:value.trim()}).run();
        else chain.unsetMark('footnote').run();
      },false));
      const more=document.createElement('details');more.className='report-format-insert report-more-tools';
      const tools=document.createElement('div');tools.className='report-format-insert-menu';
      const summary=document.createElement('summary');summary.textContent='Format';
      const labels={fontFamily:'Font',fontSize:'Size',textColor:'Text color',highlightColor:'Highlight',alignment:'Align',lineSpacing:'Line spacing',indent:'Indent',spaceAfter:'Space after'};
      const selectors=[];
      for(const [key,choices] of Object.entries({...reportTypeOptions,...reportParagraphOptions})) {
        const label=document.createElement('label');label.textContent=labels[key];
        const select=document.createElement('select');select.setAttribute('aria-label',labels[key]);
        select.append(new Option('Default',''));
        for(const [value,title] of Object.entries(choices)) select.append(new Option(title,value));
        select.onchange=()=>{
          const chain=editor.chain().focus(),attrs={[key]:select.value||null};
          if(Object.hasOwn(reportTypeOptions,key)) chain.setMark('reportType',attrs).run();
          else chain.updateAttributes('paragraph',attrs).run();
        };
        label.append(select);tools.append(label);selectors.push([key,select]);
      }
      const clear=button('Clear formatting','Clear formatting',()=>editor.chain().focus().unsetAllMarks()
        .updateAttributes('paragraph',{kind:'paragraph',paragraphStyle:null,...Object.fromEntries(Object.keys(reportParagraphOptions).map(key=>[key,null]))}).run(),false);
      let copiedMarks=null;
      const painter=button('Format painter','Format painter',()=>{
        const {selection}=editor.state;
        copiedMarks=selection.$from.marks().filter(mark=>mark.type.name!=='link');
        if(!copiedMarks.length && selection.$from.nodeAfter) copiedMarks=selection.$from.nodeAfter.marks.filter(mark=>mark.type.name!=='link');
        painter.textContent='Select text to apply';
        more.open=false;
        element.classList.add('is-painting');
      },false);
      const resetPainter=()=>{copiedMarks=null;painter.textContent='Format painter';element.classList.remove('is-painting');};
      element.addEventListener('mouseup',()=>{
        if(!copiedMarks || editor.state.selection.empty) return;
        const {tr,selection}=editor.state;
        for(const type of ['bold','italic','underline','strike','highlight','reportType']) tr.removeMark(selection.from,selection.to,editor.schema.marks[type]);
        for(const mark of copiedMarks) tr.addMark(selection.from,selection.to,mark);
        resetPainter();editor.view.dispatch(tr);
      });
      element.addEventListener('keydown',e=>{if(e.key==='Escape') resetPainter();});
      tools.append(clear,painter);more.append(summary,tools);toolbar.append(more);
      more.name=insert.name='report-tools-'+crypto.randomUUID();
      more.ontoggle=()=>{
        if(!more.open)return;
        const attrs={...editor.getAttributes('reportType'),...editor.getAttributes('paragraph')};
        for(const [key,select] of selectors) select.value=attrs[key]||'';
      };
      element.onpointerdown=()=>{more.open=false;};

      const entry={element,continuous:true,block:{kind:'paragraph'}};
      const update=({editor})=>{
        if(stopped || !isCurrent()) return;
        const {selection}=editor.state;
        entry.block=selection.node?.attrs || selection.$from.parent.attrs;
        current=entry;
        onSelect(entry.block.id);
        refresh();
      };
      const layout=writingLayout({draft,element,projectName});
      let inserting=false;
      const editor=new Editor({element,
        extensions:[layout.extension,...documentExtensions({draft,describe,inspect,loadSource,openEvidence,onError}),Text,HardBreak,Footnote,ReportType,Bold,Italic,Underline,Strike,Highlight,Link],
        content:reportEditorContent(draft),
        editorProps:{attributes:{role:'textbox','aria-multiline':'true','aria-label':'Report document',spellcheck:'true'}},
        onFocus:update,onSelectionUpdate:update,
        onUpdate:({editor,transaction})=>{
          if(stopped || !isCurrent()) return;
          try {
            const structure=()=>draft.blocks.map(block=>block.id+':'+block.kind).join('|');
            const before=structure();
            storeReportDocument(draft,editor.getJSON());
            const changed=inserting || before!==structure();
            update({editor});
            onEdit(changed,changed || transaction.getMeta('paste') || transaction.steps.some(step=>step.toJSON().stepType!=='replace')
              ? null : 'writing:'+entry.block.id);
          } catch(error) {onError(error.message);}
        }
      });
      entry.editor=editor;editors.add(entry);
      return {element,editor,paginate:layout.schedule,focus:id=>focusReportNode(editor,id),captureSource:id=>captureSourcePosition(editor,draft,id),
        insertElement:block=>{
          draft.blocks.push(block);
          const node={type:'reportSource',attrs:{id:block.id}};
          const atEnd=editor.state.selection.to>=editor.state.doc.content.size-1;
          inserting=true;
          const applied=editor.chain().focus().insertContent(atEnd?[node,{type:'paragraph',attrs:{id:crypto.randomUUID()}}]:node).run();
          inserting=false;
          if(!applied || !editor.getJSON().content.some(item=>item.attrs?.id===block.id)) {
            const index=draft.blocks.indexOf(block);
            if(index>=0) draft.blocks.splice(index,1);
            onError('Cannot insert at this position. Choose a paragraph.');
          }
        },
        insert:kind=>editor.chain().focus().insertContent({type:'paragraph',attrs:{id:crypto.randomUUID(),
          kind:kind==='ordered'?'list':kind,listStyle:kind==='ordered'?'ordered':'bullet'}}).run()};
    },
    mount(block) {
      const element = document.createElement('div'); element.className = 'report-rich-editor';
      const entry = {block,element,editor:null};
      entry.editor = new Editor({element, extensions:[Document,Paragraph,Text,HardBreak,Footnote,ReportType,Bold,Italic,Underline,Strike,Highlight,Link,UndoRedo],
        content:reportRunsDocument(reportBlockRuns(block)),
        editorProps:{attributes:{role:'textbox','aria-multiline':'true','aria-label':`Report ${block.kind === 'list' ? 'list items' : block.kind}`},
          handleClick:(_view,_pos,event) => {if (event.target.closest('a')) {event.preventDefault(); return true;} return false;}},
        onFocus:() => {if (!stopped && isCurrent()) {current = entry; refresh();}},
        onSelectionUpdate:() => {if (!stopped && isCurrent()) {current = entry; refresh();}},
        onUpdate:({transaction}) => {if (!stopped && isCurrent()) {try {
          const typing = !transaction.getMeta('paste') && transaction.steps.length > 0 &&
            transaction.steps.every(step=>['replace','replaceAround'].includes(step.toJSON().stepType));
          store(entry,typing);
        } catch (error) {onError(error.message);}}}
      });
      paintBlock(entry); editors.add(entry);
      return element;
    },
    focus(block) {const entry = [...editors].find(entry => entry.block === block); if (entry) {current = entry; entry.editor.commands.focus('end'); refresh();}},
    dispose() {stopped = true; sourceFormatting.dispose(); document.removeEventListener('selectionchange',selectionChanged); editors.forEach(entry=>entry.editor.destroy()); editors.clear(); current = null;}
  };
  refresh(); return api;
}
