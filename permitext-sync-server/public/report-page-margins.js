export function letterheadMargins(style, margin) {
  if (!style) return {left:margin,right:margin,top:margin,bottom:margin};
  const {size,gap,placement,logo} = style;
  const headerLogo = logo && ['header','first','cover'].includes(placement);
  const footerLogo = logo && placement === 'footer';
  const contact = [style.address,style.email,style.phone,style.website,style.license].filter(Boolean);
  const lines = Number(Boolean(style.company))*16 + Number(Boolean(style.header))*12 + Math.ceil(contact.length/2)*11;
  const height = (visible, text) => Math.max(style.margin,
    (visible && style.align==='center' ? size+text+4 : Math.max(visible ? size : 0,text)) + 16 + gap);
  return {left:style.margin,right:style.margin,top:height(headerLogo,lines),
    bottom:height(footerLogo,style.footer || style.numbers ? 12 : 0)};
}
