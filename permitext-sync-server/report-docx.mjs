// Build a private, editable Word document from the same snapshot as PDF.
import {zipSync,strToU8} from 'fflate';
import sharp from 'sharp';
import {reportItemPreview,reportEvidenceEdition,reportSectionURL} from './report-presentation.mjs';
import {reportDocumentLayout} from './public/document-layout.js';
import {reportLinkURL, reportRunsLines} from './public/report-rich-text.js';
import {notebookTextColors,notebookHighlightColors} from './public/notebook-styles.js';
import {letterheadMargins} from './report-letterhead-pdf.mjs';

const xml=value=>String(value??'').replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/g,'')
  .replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
const rel='http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const ns='xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="'+rel+'" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"';
const relationships=rows=>'<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'+rows.join('')+'</Relationships>';
const breakPage='<w:p><w:r><w:br w:type="page"/></w:r></w:p>';
const units=points=>Math.round(points*20);

export async function renderReportDOCX(manifest,material,{cover=false}={}) {
  const files={},parts=[],refs=[],body=[],notes=[];
  const brand=manifest.letterhead,firm=manifest.presentation?.branding;
  const layout=reportDocumentLayout(manifest.pageFormat);
  const landscape=brand?.orientation==='landscape';
  const width=landscape?layout.height:layout.width,height=landscape?layout.width:layout.height;
  const margins=letterheadMargins(brand,layout.margin);
  const available=width-margins.left-margins.right;
  let serial=0;
  const link=(type,target,external=false,rows=refs)=>{
    const id='rId'+(++serial);
    rows.push(`<Relationship Id="${id}" Type="${rel}/${type}" Target="${xml(target)}"${external?' TargetMode="External"':''}/>`);
    return id;
  };
  const addPart=(name,type,content)=>{
    files['word/'+name+'.xml']=strToU8(content);
    parts.push(`<Override PartName="/word/${name}.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.${type}+xml"/>`);
  };
  function run(value,style={}) {
    const source=typeof value==='string'?{text:value}:value;
    const heading=style.kind==='heading';
    const defaults=brand && ['paragraph','heading','list'].includes(style.kind) ? {
      fontFamily:heading?brand.headingFont:brand.bodyFont,
      fontSize:heading?(style.fontSize||17)*(brand.headingScale||1):brand.bodySize||10,
      color:heading && brand.coloredHeadings?brand.accent:undefined
    } : {};
    if(style.paragraphStyle) {
      defaults.fontSize=style.paragraphStyle==='title'?28:16;
      defaults.bold=style.paragraphStyle==='title';
    }
    const r={...style,...defaults,...source};
    const face=({serif:'Times New Roman',mono:'Courier New'})[r.fontFamily]||'Arial';
    const color=notebookTextColors[r.textColor]?.light || r.color;
    const highlight=notebookHighlightColors[r.highlightColor]?.light || (r.highlight?'#ffe45c':'');
    const href=reportLinkURL(r.href);
    const properties=[`<w:rFonts w:ascii="${face}" w:hAnsi="${face}"/>`,r.bold&&'<w:b/>',r.italic&&'<w:i/>',
      r.strike&&'<w:strike/>',color&&`<w:color w:val="${xml(color.slice(1))}"/>`,`<w:sz w:val="${Math.round(2*(Number(r.fontSize)||10))}"/>`,
      (r.underline||href)&&'<w:u w:val="single"/>',highlight&&`<w:shd w:fill="${highlight.slice(1)}"/>`].filter(Boolean).join('');
    const content='<w:r><w:rPr>'+properties+'</w:rPr><w:t xml:space="preserve">'+xml(r.text).replaceAll('\n','</w:t><w:br/><w:t xml:space="preserve">')+'</w:t></w:r>';
    let reference='';
    if(r.footnote) {
      const id=notes.push(r.footnote);
      reference='<w:r><w:rPr><w:vertAlign w:val="superscript"/></w:rPr><w:footnoteReference w:id="'+id+'"/></w:r>';
    }
    return (href?`<w:hyperlink r:id="${link('hyperlink',href,true)}">${content}</w:hyperlink>`:content)+reference;
  }
  function para(value,style={}) {
    const align=style.alignment==='justify'?'both':style.alignment||'left';
    const props=[style.headingLevel&&'<w:keepNext/>',
      `<w:spacing w:before="${units(style.spaceBeforePoints||0)}" w:after="${units(style.spaceAfter??8)}" w:line="${Math.round(240*(style.lineSpacing||1.15))}" w:lineRule="auto"/>`,
      `<w:ind w:left="${360*(style.indent||0)}"/><w:jc w:val="${xml(align)}"/>`,
      style.headingLevel&&`<w:outlineLvl w:val="${style.headingLevel-1}"/>`].filter(Boolean).join('');
    return '<w:p><w:pPr>'+props+'</w:pPr>'+(Array.isArray(value)?value:[value||'']).map(v=>run(v,style)).join('')+'</w:p>';
  }
  const table=rows=>{
    const borders=['top','bottom','left','right','insideH','insideV'].map(k=>`<w:${k} w:val="single" w:sz="5" w:color="BBBBBB"/>`).join('');
    return '<w:tbl><w:tblPr><w:tblW w:w="5000" w:type="pct"/><w:tblBorders>'+borders+'</w:tblBorders></w:tblPr><w:tblGrid>'+
      (rows[0]||[]).map(()=>`<w:gridCol w:w="${units(available/rows[0].length)}"/>`).join('')+'</w:tblGrid>'+
      rows.map((row,i)=>'<w:tr>'+row.map(cell=>'<w:tc>'+para(cell,{bold:!i,fontSize:9})+'</w:tc>').join('')+'</w:tr>').join('')+'</w:tbl><w:p/>';
  };
  async function picture(bytes,maxHeight=310,align='center',rels=refs) {
    if(!bytes) throw Error('An image is unavailable for Word export.');
    const input=typeof bytes==='string'?Buffer.from(bytes.split(',')[1],'base64'):bytes;
    const {data,info}=await sharp(input,{limitInputPixels:40000000}).rotate().png().toBuffer({resolveWithObject:true});
    const target='media/image'+(++serial)+'.png';
    files['word/'+target]=data;
    const id=link('image',target,false,rels);
    const scale=12700*Math.min(maxHeight/info.height,available/info.width);
    const dims=`cx="${Math.round(info.width*scale)}" cy="${Math.round(info.height*scale)}"`;
    return `<w:p><w:pPr><w:jc w:val="${align}"/></w:pPr><w:r><w:drawing><wp:inline><wp:extent ${dims}/><wp:docPr id="${serial}" name="Image ${serial}"/><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="0" name="Image"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="${id}"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext ${dims}/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>`;
  }
  const section=[];
  for(const type of ['header','footer']) {
    const header=type==='header',tag=header?'hdr':'ftr',local=[];
    const content=[];
    if(brand?.logo && brand.placement===type) content.push(await picture(brand.logo,brand.size,brand.align,local));
    if(header && brand) {
      content.push(para(brand.company,{bold:true,color:brand.accent,spaceAfter:0}));
      content.push(para([brand.address,brand.phone,brand.email,brand.website,brand.license].filter(Boolean).join(' · '),{fontSize:8,spaceAfter:0}));
    }
    let label=header?brand?.header:(brand?brand.footer:firm?.footerText);
    if(!header && brand?.numbers!==false && !label?.includes('{page}')) label=[label,'{page} of {pages}'].filter(Boolean).join('  /  ');
    const values={title:manifest.title,number:brand?.projectNumber,project:manifest.project.name,date:manifest.reportDate.slice(0,10)};
    const fields=String(label||'').split(/(\{(?:title|number|project|date|page|pages)\})/g).map(token=>{
      if(token==='{page}'||token==='{pages}') return `<w:fldSimple w:instr="${token==='{page}'?'PAGE':'NUMPAGES'}"/>`;
      return run(Object.hasOwn(values,token.slice(1,-1))?values[token.slice(1,-1)]||'':token,{fontSize:8});
    }).join('');
    content.push('<w:p><w:pPr><w:jc w:val="'+(header?'left':'right')+'"/></w:pPr>'+fields+'</w:p>');
    addPart(type+'1',type,`<w:${tag} ${ns}>${content.join('')}</w:${tag}>`);
    if(local.length) files['word/_rels/'+type+'1.xml.rels']=strToU8(relationships(local));
    section.push(`<w:${type}Reference w:type="default" r:id="${link(type,type+'1.xml')}"/>`);
  }
  if(brand?.logo && ['first','cover'].includes(brand.placement)) body.push(await picture(brand.logo,brand.size,brand.align));
  if(cover || brand?.cover) {
    body.push(para(brand?.coverLabel||manifest.presentation?.template?.coverLabel||'Project report',{bold:true}),
      para(manifest.title,{bold:true,fontSize:28}),para(manifest.project.name,{fontSize:16}),para(manifest.project.address),breakPage);
  }
  const counts=[];
  for(const [index,item] of manifest.items.entries()) {
    if(item.kind!=='list' || item.listStyle!=='ordered')counts.length=0;
    const title=item.reportTitle || item.derivedFrom?.title || item.title;
    if(item.kind==='heading') {
      const heading=para(item.richText||item.text,{...item,headingLevel:item.headingLevel||1,bold:true,fontSize:[0,17,14,12][item.headingLevel||1]});
      body.push(heading.replace('</w:pPr>',`</w:pPr><w:bookmarkStart w:id="${index}" w:name="Heading_${index}"/>`)
        .replace('</w:p>',`<w:bookmarkEnd w:id="${index}"/></w:p>`));
    }
    else if(item.kind==='list') {
      const lines=reportRunsLines(item.richText||[{text:item.items.join('\n')}]);
      const depth=item.indent||0;
      counts.length=depth+1;
      counts[depth] ||= 0;
      lines.forEach(line=>body.push(para([{text:item.listStyle==='ordered'?++counts[depth]+'. ':'• '},...line],item)));
    } else if(item.kind==='documentElement') {
      if(item.element==='table') body.push(table(item.rows));
      if(item.element==='pageBreak') body.push(breakPage);
      if(item.element==='rule') body.push('<w:p><w:pPr><w:pBdr><w:bottom w:val="single" w:sz="8"/></w:pBdr></w:pPr></w:p>');
      if(item.element==='logo') body.push(await picture(brand?.logo,brand?.size,brand?.align));
      if(item.element==='image') body.push(await picture(item.image),para(item.caption));
      if(item.element==='contents') {
        body.push(para('Table of contents',{bold:true,fontSize:14}));
        body.push('<w:p><w:r><w:fldChar w:fldCharType="begin" w:dirty="true"/></w:r><w:r><w:instrText xml:space="preserve"> TOC \\o "1-3" \\h \\z \\u </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>');
        const entries=[];
        for(const [target,h] of manifest.items.entries())if(h.kind==='heading') {
          entries.push(`<w:hyperlink w:anchor="Heading_${target}">${run(h.text,{})}</w:hyperlink>`);
        }
        body.push(entries.join('</w:p><w:p>'),'<w:r><w:fldChar w:fldCharType="end"/></w:r></w:p>');
      }
    } else {
      if(title) body.push(para(title,{bold:true,fontSize:12}));
      if(item.kind==='evidence') body.push(para([{text:[item.codePrefix,item.sectionNumber,reportEvidenceEdition(item)].filter(Boolean).join(' · '),href:reportSectionURL(item.sectionID)}]));
      if(item.kind==='paragraph') body.push(para(item.richText||item.text,item));
      else for(const part of reportItemPreview(item)) {
        if(part.label) body.push(para(part.label,{bold:true}));
        if(part.kind==='table') body.push(table(part.rows));
        if(part.kind==='image') body.push(await picture(material.get(part.url)?.body),para(part.caption));
        if(part.kind==='text') body.push(para(part.citationRuns||part.text));
      }
      if(item.kind==='workboardPreview') body.push(await picture(material.get(item.sourceID)?.body));
      for(const evidence of item.evidenceLinks||[]) body.push(para([{text:evidence.label||evidence.source?.sectionNumber,href:reportSectionURL(evidence.source?.sectionID)}]));
      const noteImages=async blocks=>{
        for(const b of blocks||[]) {
          if(b.type==='image') body.push(await picture(material.get(b.props.url)?.body),para(b.props.caption));
          await noteImages(b.children);
        }
      };
      await noteImages((item.document||item.notebookDocument)?.document);
    }
  }
  for(const notice of manifest.disclaimers||[]) body.push(para(notice,{fontSize:8}));
  section.push(`<w:pgSz w:w="${units(width)}" w:h="${units(height)}" w:orient="${landscape?'landscape':'portrait'}"/>`,
    '<w:pgMar '+Object.entries(margins).map(([key,v])=>`w:${key}="${units(v)}"`).join(' ')+' w:header="240" w:footer="240" w:gutter="0"/>');
  if(notes.length) {
    link('footnotes','footnotes.xml');
    addPart('footnotes','footnotes','<w:footnotes '+ns+'>'+
      notes.map((note,i)=>'<w:footnote w:id="'+(i+1)+'"><w:p><w:r><w:footnoteRef/><w:t xml:space="preserve"> '+xml(note)+'</w:t></w:r></w:p></w:footnote>').join('')+'</w:footnotes>');
  }
  addPart('document','document.main',`<w:document ${ns}><w:body>${body.join('')}<w:sectPr>${section.join('')}</w:sectPr></w:body></w:document>`);
  files['word/_rels/document.xml.rels']=strToU8(relationships(refs));
  files['_rels/.rels']=strToU8(relationships([`<Relationship Id="rId1" Type="${rel}/officeDocument" Target="word/document.xml"/>`]));
  files['[Content_Types].xml']=strToU8('<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/>'+parts.join('')+'</Types>');
  return Buffer.from(zipSync(files,{level:4}));
}
