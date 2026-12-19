import {notebookFontSizes,notebookTextColors,notebookHighlightColors} from './notebook-styles.js';
export const reportFaces = {sans:'Sans serif',serif:'Serif',mono:'Monospace'};
export const reportTypeOptions = {
  fontFamily:reportFaces,
  fontSize:Object.fromEntries(notebookFontSizes.map(size=>[size,size+' pt'])),
  textColor:Object.fromEntries(Object.entries(notebookTextColors).map(([key,color])=>[key,color.label])),
  highlightColor:Object.fromEntries(Object.entries(notebookHighlightColors).map(([key,color])=>[key,color.label]))
};
export const reportParagraphOptions={
  alignment:{left:'Left',center:'Center',right:'Right',justify:'Justify'},
  lineSpacing:{'1':'Single','1.15':'1.15','1.5':'1.5','2':'Double'},
  indent:{'0':'None','1':'0.25 in','2':'0.5 in','3':'0.75 in','4':'1 in'},
  spaceAfter:{'0':'None','4':'4 pt','8':'8 pt','10':'10 pt','16':'16 pt','24':'24 pt'}
};
export function validatedReportStyle(input,options) {
  const result={};
  for(const [key,choices] of Object.entries(options)) {
    const value=input[key];
    if(value===undefined || value===null || value==='') continue;
    if(typeof value!=='string' || !Object.hasOwn(choices,value)) throw Error('Invalid report formatting option.');
    result[key]=value;
  }
  return result;
}
export function reportInlineCSS(attrs) {
  const {fontFamily,fontSize,textColor,highlightColor}=validatedReportStyle(attrs,reportTypeOptions);
  const colors=notebookTextColors[textColor],background=notebookHighlightColors[highlightColor];
  return [
    fontFamily && 'font-family:'+({sans:'Arial,sans-serif',serif:'Georgia,serif',mono:'monospace'})[fontFamily],
    fontSize && 'font-size:'+fontSize+'pt',
    colors && 'color:light-dark('+colors.light+','+colors.dark+')',
    background && 'background-color:light-dark('+background.light+','+background.dark+')'
  ].filter(Boolean).join(';');
}
