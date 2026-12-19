export {letterheadMargins} from './public/report-page-margins.js';

export function drawLetterhead(document,manifest,index,count,logo,bottomMargin) {
  const style = manifest.letterhead;
  const {width,height,margins} = document.page;
  const usable = width - margins.left - margins.right;
  const values = {page:index+1,pages:count,project:manifest.project.name,number:style.projectNumber,
    date:manifest.reportDate.slice(0,10),title:manifest.title};
  const expand = text => text.replace(/\{(page|pages|project|number|date|title)\}/g,(_,key)=>values[key]);
  const drawLine = (value,x,y,w,size,align,bold=false) => {
    if (!value) return;
    document.font(bold?'Report-Bold':'Report-Regular').fontSize(size).fillColor(bold?style.accent:'#414851');
    while (size>6 && document.widthOfString(value)>w) document.fontSize(--size);
    if (document.widthOfString(value)>w) {
      while (value && document.widthOfString(value+'…')>w) value=value.slice(0,-1);
      value+='…';
    }
    document.text(value,x,y,{width:w,align,lineBreak:false});
  };
  for (const footer of [false,true]) {
    const visible = logo && (footer ? style.placement==='footer' :
      style.placement==='header' || (!index && ['first','cover'].includes(style.placement)));
    const top = footer ? height - bottomMargin + style.gap : 12;
    const rule = footer ? top : margins.top - style.gap;
    const y = footer ? top+4 : top;
    const logoWidth = visible ? Math.min(usable*.4,style.size*logo.width/logo.height) : 0;
    const inset = visible && style.align!=='center' ? logoWidth+12 : 0;
    const x = margins.left + (style.align==='left' ? inset : 0);
    const w = usable-inset;
    if (visible) {
      const left = margins.left + (usable-logoWidth)*({left:0,center:.5,right:1}[style.align]);
      document.image(logo,left,y,{width:logoWidth});
    }
    const align = visible ? ({left:'right',right:'left',center:'center'}[style.align]) : (footer?'right':'left');
    let cursor = y+(visible && style.align==='center' ? style.size+4 : 0);
    if (footer) {
      const number = style.numbers && !/\{page\}/.test(style.footer) ? (index+1)+' of '+count : '';
      drawLine([expand(style.footer),number].filter(Boolean).join('   /   '),x,cursor,w,8,align);
      if (!visible && !style.footer && !number) continue;
    } else {
      const contact = [style.address,style.email,style.phone,style.website,style.license].filter(Boolean);
      if (!visible && !style.company && !contact.length && !style.header) continue;
      if (style.company) {drawLine(style.company,x,cursor,w,12,align,true); cursor+=16;}
      if (style.header) {drawLine(expand(style.header),x,cursor,w,9,align); cursor+=12;}
      for(let i=0;i<contact.length;i+=2) {
        drawLine(contact.slice(i,i+2).join('   ·   '),x,cursor,w,8,align);
        cursor+=11;
      }
    }
    document.strokeColor(style.accent).lineWidth(.7).moveTo(margins.left,rule).lineTo(width-margins.right,rule).stroke();
  }
}
