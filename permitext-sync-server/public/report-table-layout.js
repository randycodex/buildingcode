// Shared by the live document and PDF export. Measurements are in points.
export function computeReportTableWidths(cells, columns, contentWidth, padding, measure) {
  const minimum = Array(columns).fill(padding * 2 + 8);
  const preferred = minimum.slice();
  const measurements = [];
  for (const cell of cells.flat().filter(Boolean)) {
    const plain = (cell.content || []).map(run => run.text).join('');
    const word = Math.max(0,...plain.split(/\s+/).map(value => measure(value,cell.row)));
    const width = measure(plain,cell.row);
    measurements.push({cell,minimum:word+padding*2,preferred:Math.max(word,Math.min(width,Math.sqrt(width*38)))+padding*2});
  }
  // Fit individual words before assigning extra room to long descriptions.
  for (const entry of measurements.sort((a,b) => a.cell.colSpan-b.cell.colSpan)) {
    const {column,colSpan} = entry.cell;
    const covered = minimum.slice(column,column+colSpan).reduce((sum,value)=>sum+value,0);
    const added = Math.max(0,entry.minimum-covered)/colSpan;
    for(let i=column;i<column+colSpan;i++) {
      minimum[i]+=added;
      preferred[i]=Math.max(preferred[i],minimum[i],entry.preferred/colSpan);
    }
  }
  const total = minimum.reduce((sum,value)=>sum+value,0);
  if (total >= contentWidth) return {fits:false, widths:minimum.map(value=>value/total*contentWidth)};
  const weights=preferred.map((value,i)=>value-minimum[i]);
  const weight=weights.reduce((sum,value)=>sum+value,0);
  return {fits:true, widths:minimum.map((value,i)=>value+(contentWidth-total)*(weight ? weights[i]/weight : 1/columns))};
}
