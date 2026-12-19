import {templateHeadings} from './public/report-templates.js';
import {normalizeReportPageFormat} from './public/document-layout.js';
// Only bounded PNG data crosses the storage boundary. Never fetch logo URLs.
export function normalizeLetterhead(input) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) throw Error('Invalid letterhead.');
  const result = {};
  for (const [key,limit] of Object.entries({name:100,company:160,address:300,email:150,phone:60,website:160,license:120,
    header:180,footer:180,projectNumber:60,coverLabel:120})) {
    const value = input[key] ?? '';
    if (typeof value !== 'string' || value.length > limit) throw Error('Check the letterhead '+key+'.');
    result[key] = value.replace(/\s+/g,' ').trim();
  }
  for (const [key,choices] of Object.entries({
    placement:['header','first','footer','cover','none'], align:['left','center','right'],
    orientation:['portrait','landscape'],margin:[54,36,72,90],size:[28,40,56,80],gap:[8,16,24],
    cover:[false,true],numbers:[true,false],
    bodyFont:['sans','serif','mono'],headingFont:['sans','serif','mono'],bodySize:[10,11,12,14],
    headingScale:[1,.9,1.15,1.3],coloredHeadings:[false,true]
  })) {
    result[key] = input[key] ?? choices[0];
    if (!choices.includes(result[key])) throw Error('Invalid letterhead '+key+'.');
  }
  result.accent = input.accent ?? '#244661';
  if (typeof result.accent !== 'string' || !/^#[0-9a-f]{6}$/i.test(result.accent)) throw Error('Invalid brand color.');
  result.logo = input.logo ?? '';
  if (result.logo && (typeof result.logo !== 'string' || result.logo.length > 300000 ||
    !/^data:image\/png;base64,iVBORw0KGgo[A-Za-z0-9+/]+=*$/.test(result.logo))) throw Error('Choose a smaller PNG logo.');
  if (typeof result.logo !== 'string') throw Error('Invalid logo.');
  if (result.placement === 'cover' && result.logo) result.cover = true;
  return result;
}

export async function prepareLetterhead(input, previous) {
  const value = normalizeLetterhead(input);
  if (value.logo && value.logo !== previous?.logo) {
    const {default:sharp} = await import('sharp');
    try {
      const image = sharp(Buffer.from(value.logo.split(',')[1],'base64'),{limitInputPixels:1200000,failOn:'warning'});
      const meta = await image.metadata();
      if (meta.format !== 'png' || meta.pages > 1) throw Error();
      const png = await image.resize(1200,600,{fit:'inside',withoutEnlargement:true}).toColourspace('srgb').png().toBuffer();
      value.logo = 'data:image/png;base64,' + png.toString('base64');
    } catch { throw Error('Unable to read this logo. Choose a smaller image.'); }
  }
  return normalizeLetterhead(value);
}

export async function prepareTemplateLibrary(input, previous) {
  if (!Array.isArray(input.templates) || input.templates.length > 12) throw Error('Save up to 12 branding templates.');
  const templates = [];
  for (const item of input.templates) {
    const template = await prepareLetterhead(item, previous?.templates.find(t=>t.name === item?.name));
    if(item.sections!==undefined)template.sections=templateHeadings(item.sections);
    if(item.paper!==undefined)template.paper=normalizeReportPageFormat(item.paper);
    if (!template.name || templates.some(t=>t.name === template.name)) throw Error('Use a unique template name.');
    templates.push(template);
  }
  const defaultName = input.defaultName || '';
  if (defaultName && !templates.some(t=>t.name === defaultName)) throw Error('Choose an existing default template.');
  return {templates,defaultName};
}
