import {planWritingTable} from './report-writing-table.js';
import {Extension} from '@tiptap/core';
import {Plugin,PluginKey} from '@tiptap/pm/state';
import {Decoration,DecorationSet} from '@tiptap/pm/view';
import {letterheadMargins} from '../public/report-page-margins.js';
import {reportDocumentLayout} from '../public/document-layout.js';

const layoutKey=new PluginKey('reportWritingLayout');
const seam=24;
const px=pt=>pt*4/3;

function edge(paper,draft,projectName,page,total,footer,y,margin) {
  const brand=draft.letterhead;
  const logo=brand?.logo && (footer?brand.placement==='footer':brand.placement==='header' ||
    (page===1 && ['first','cover'].includes(brand.placement)));
  const vars={title:draft.title,project:projectName,number:brand?.projectNumber,page,pages:total,date:draft.reportDate?.slice(0,10)};
  const expand=text=>String(text||'').replace(/\{(project|number|page|pages|date|title)\}/g,(_,key)=>vars[key]??'');
  const row=document.createElement('div');
  row.className='report-writing-edge';row.setAttribute('aria-hidden','true');
  const gap=px(brand?.gap||8);
  row.style.top=(y+(footer?gap:12))+'px';
  row.style.height=(margin-gap-12)+'px';
  row.style.textAlign=footer?'right':'left';
  if(logo) {
    const img=document.createElement('img');img.alt='';img.src=brand.logo;
    img.style.height=brand.size+'pt';row.append(img);
    row.style.flexDirection=({center:'column',right:'row-reverse',left:'row'})[brand.align];
    row.style.textAlign=({center:'center',right:'left',left:'right'})[brand.align];
  }
  const lines=document.createElement('div');
  const add=(value,bold=false)=>{
    if(!value) return;
    const line=document.createElement(bold?'strong':'div');line.textContent=value;
    lines.append(line);
  };
  if(footer) {
    const number=brand?.numbers===false || brand?.footer.includes('{page}')?'':brand?page+' of '+total:page;
    add([expand(brand?.footer),number].filter(Boolean).join('   /   '));
  } else if(brand) {
    add(brand.company,true);add(expand(brand.header));
    const contact=[brand.address,brand.email,brand.phone,brand.website,brand.license].filter(Boolean);
    while(contact.length) add(contact.splice(0,2).join(' · '));
  }
  if(!logo && !lines.childElementCount)return;
  if(brand) row.style[footer?'borderTop':'borderBottom']='1px solid '+brand.accent;
  row.append(lines);paper.append(row);
}

// Breaks are view decorations. They have no text positions and never enter
// clipboard content, undo history or the persisted report.
export function writingLayout({draft,element,projectName}) {
  let view, frame=0, signature='', observer, scroller;
  const fit=()=>{
    const width=element.offsetWidth;
    if(!width || !scroller || element.dataset.zoom!=='fit')return;
    const css=getComputedStyle(scroller);
    const available=scroller.clientWidth-parseFloat(css.paddingLeft)-parseFloat(css.paddingRight);
    if(available>0)element.style.zoom=String(Math.min(1,available/width));
  };
  const schedule=()=>{
    if(!frame)frame=requestAnimationFrame(measure);
  };
  const measure=()=>{
    frame=0;
    if(!view || !element.isConnected || !element.clientWidth || view.composing) return;
    if(scroller!==element.parentElement) {
      if(scroller)observer.unobserve(scroller);
      scroller=element.parentElement;
      observer.observe(scroller);
    }
    fit();
    const scale=element.getBoundingClientRect().width/element.offsetWidth;
    const layout=reportDocumentLayout(draft.pageFormat||'letter');
    const margins=letterheadMargins(draft.letterhead,layout.margin);
    const top=px(margins.top),bottom=px(margins.bottom);
    const height=px(draft.letterhead?.orientation==='landscape'?layout.width:layout.height);
    const capacity=height-top-bottom;
    element.style.setProperty('--writing-top',top+'px');
    element.style.setProperty('--writing-bottom',bottom+'px');
    const nodes=new Map(draft.blocks.map(b=>[b.id,b]));
    const contents=element.querySelectorAll('.report-contents');
    const headingPages=new Map();
    if(contents.length) {
      const headings=[];
      view.state.doc.forEach(node=>{
        if(node.attrs.kind==='heading')headings.push([node.attrs.id,node.textContent,node.attrs.headingLevel]);
      });
      const signature=JSON.stringify(headings);
      for(const list of contents) {
        if(list.reportSignature===signature)continue;
        list.reportSignature=signature;
        list.replaceChildren(...headings.map(([id,text,level])=>{
          const row=document.createElement('li'),link=document.createElement('button');
          link.type='button';link.dataset.heading=id;
          link.textContent=text||'Untitled heading';
          link.append(document.createElement('span'));
          row.style.marginLeft=((level||1)-1)*14+'pt';
          row.append(link);
          return row;
        }));
      }
    }
    const decorations=[],positions=[];
    const cover=draft.letterhead?.cover;
    let pages=cover?2:1,used=0;
    let front=element.querySelector('.report-writing-cover');
    if(cover) {
      if(!front) {
        front=document.createElement('div');front.className='report-writing-cover';
        front.innerHTML='<small></small><strong></strong><p></p><time></time>';element.prepend(front);
      }
      front.style.height=(height+seam)+'px';front.style.paddingTop=(top+68)+'px';
      front.querySelector('small').textContent=draft.letterhead.coverLabel||'Project report';
      front.querySelector('strong').textContent=draft.title;
      front.querySelector('p').textContent=projectName||'Project';
      front.querySelector('time').textContent=draft.reportDate?.slice(0,10)||'';
    } else front?.remove();
    const gap=(pos,amount)=>{
      const size=Math.max(0,Math.round(amount*100)/100);
      positions.push([pos,size]);
      decorations.push(Decoration.widget(pos,()=>{
        const spacer=document.createElement('span');spacer.className='report-writing-break';
        spacer.style.height=size+'px';spacer.setAttribute('aria-hidden','true');return spacer;
      },{side:-1,key:pos+'-'+size,ignoreSelection:true}));
    };
    const nextPage=pos=>{gap(pos,height+seam-used);pages++;used=0;};
    // One hidden measuring surface per pass. Only copy paragraphs that
    // cross a page or already contain a break from an earlier measurement.
    let holder;
    const measureCopy=dom=>{
      if(!holder) {
        holder=document.createElement('div');holder.className='ProseMirror report-writing-measure';
        holder.style.cssText='position:absolute;inset:0;visibility:hidden;pointer-events:none;overflow:hidden';
        holder.setAttribute('aria-hidden','true');element.append(holder);
      }
      const clone=dom.cloneNode(true);
      clone.querySelectorAll('.report-writing-break').forEach(el=>el.remove());
      holder.replaceChildren(clone);
      return clone;
    };
    view.state.doc.forEach((node,pos,index)=>{
      const dom=view.nodeDOM(pos);
      if(!dom)return;
      const style=getComputedStyle(dom),block=nodes.get(node.attrs.id);
      if(block?.element==='pageBreak') {
        nextPage(pos+node.nodeSize);
        return;
      }
      const before=px(block?.spaceBeforePoints||0);
      const after=parseFloat(style.marginBottom)||0;
      if(block?.element==='table' && dom.querySelector('table')) {
        const contentWidth=(draft.letterhead?.orientation==='landscape'?layout.height:layout.width)-margins.left-margins.right;
        const spacing=used?before:0;
        const plan=planWritingTable(dom,block,contentWidth,capacity,used+spacing,height+seam);
        if(plan.startFresh)nextPage(pos);
        else if(spacing)gap(pos,spacing);
        pages+=plan.overflow;
        used=plan.used+after;
        return;
      }
      let clone=dom.querySelector('.report-writing-break')?measureCopy(dom):null;
      let h=(clone||dom).getBoundingClientRect().height/scale+(parseFloat(style.marginTop)||0);
      const heading=node.attrs.kind==='heading';
      const next=view.state.doc.maybeChild(index+1);
      const reserve=heading?h+after+px(55+(nodes.get(next?.attrs.id)?.spaceBeforePoints||0)):
        node.isTextblock && !block?.blankLine?Math.max(px(55),parseFloat(style.lineHeight)||0):h;
      if(used && used+before+reserve>capacity)nextPage(pos);
      else if(before && used){gap(pos,before);used+=before;}
      if(heading)headingPages.set(node.attrs.id,pages);
      if(used+h+px(2)>capacity && node.isTextblock) {
        clone ||= measureCopy(dom);
        const start=clone.getBoundingClientRect().top;
        const leading=parseFloat(style.lineHeight)||px(15);
        const walker=document.createTreeWalker(clone,NodeFilter.SHOW_TEXT|NodeFilter.SHOW_ELEMENT);
        const range=document.createRange();
        let offset=0,previous=0,lastLine=-Infinity;
        while(walker.nextNode()) {
          const n=walker.currentNode;
          if(n.nodeName==='BR' && n.classList.contains('ProseMirror-trailingBreak'))continue;
          if(n.nodeType!==Node.TEXT_NODE && n.nodeName!=='BR')continue;
          if(n.nodeName==='BR')range.selectNode(n);
          else range.selectNodeContents(n);
          for(const rect of range.getClientRects()) {
            const line=Math.max(0,(rect.top-start)/scale-(leading-rect.height/scale)/2);
            if(line-lastLine<leading/2)continue;
            lastLine=line;
            if(used+line+leading-previous+px(2)<=capacity)continue;
            let lo=0,hi=n.length||0;
            while(lo<hi) {
              const mid=(lo+hi)>>1;
              range.setStart(n,mid);range.setEnd(n,mid+1);
              if(range.getBoundingClientRect().top<rect.top-1)lo=mid+1;else hi=mid;
            }
            used+=line-previous;
            nextPage(pos+1+offset+lo);
            previous=line;
          }
          offset+=n.nodeName==='BR'?1:n.length;
        }
        h-=previous;
      }
      used+=h+after;
    });
    holder?.remove();
    for(const list of contents)for(const link of list.querySelectorAll('[data-heading]')) {
      const value=String(headingPages.get(link.dataset.heading)??'');
      if(link.lastChild.textContent!==value)link.lastChild.textContent=value;
    }
    const key=JSON.stringify(positions);
    if(signature!==key || layoutKey.getState(view.state)===null) {
      signature=key;
      view.dispatch(view.state.tr.setMeta(layoutKey,DecorationSet.create(view.state.doc,decorations)).setMeta('addToHistory',false));
    }
    element.querySelectorAll(':scope > .report-writing-edge,:scope > .report-writing-seam').forEach(el=>el.remove());
    element.style.minHeight=(height*pages+seam*(pages-1))+'px';
    for(let i=0;i<pages;i++) {
      const y=i*(height+seam);
      edge(element,draft,projectName,i+1,pages,false,y,top);
      edge(element,draft,projectName,i+1,pages,true,y+height-bottom,bottom);
      if(i) {
        const strip=document.createElement('div');strip.className='report-writing-seam';
        strip.style.top=(y-seam)+'px';strip.style.height=seam+'px';element.append(strip);
      }
    }
  };
  const extension=Extension.create({name:'writingLayout',addProseMirrorPlugins(){return [new Plugin({
    key:layoutKey,
    state:{init:()=>null,apply:(tr,old)=>tr.getMeta(layoutKey)??(tr.docChanged?null:old)},
    props:{decorations:state=>layoutKey.getState(state)},
    view(editorView) {
      view=editorView;
      observer=new ResizeObserver(schedule);observer.observe(view.dom);
      schedule();
      element.addEventListener('compositionend',schedule);document.fonts.ready.then(schedule);
      return {update:(next,prev)=>{if(next.state.doc!==prev.doc)schedule();},destroy(){
        observer.disconnect();cancelAnimationFrame(frame);element.removeEventListener('compositionend',schedule);view=null;
      }};
    }
  })];}});
  return {extension,schedule};
}
