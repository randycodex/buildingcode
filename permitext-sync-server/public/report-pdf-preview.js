// Render the exported bytes, not a second HTML interpretation of the report.
export async function renderReportPDF(container, blob, current, {eagerFirstPage = false} = {}) {
  const pdfjs = await import('/web/pdf-preview-assets/pdf.min.js');
  if (!current()) return () => {};
  pdfjs.GlobalWorkerOptions.workerSrc = '/web/pdf-preview-assets/pdf.worker.min.js';
  const task = pdfjs.getDocument({ data: new Uint8Array(await blob.arrayBuffer()), isEvalSupported: false });
  let pdf;
  try { pdf = await task.promise; }
  catch (error) {
    // A rejected loading task has no PDF proxy to hand back for disposal.
    await task.destroy().catch(() => {});
    throw error;
  }
  if (!current()) { await pdf.destroy(); return () => {}; }
  let disposed = false;
  const visible = new Set(), pages = new Map();
  let resizeTimer;
  let observer, resizeObserver;
  const releaseCanvas = canvas => {
    if (!canvas) return;
    canvas.remove();
    canvas.width = canvas.height = 0;
  };
  const releasePage = record => {
    record.revision += 1;
    record.pending = false;
    record.render?.cancel();
    releaseCanvas(record.canvas);
    record.canvas = null;
    record.scale = 0;
    if (!record.painting) record.page.cleanup?.();
  };
  const dispose = () => {
    if (disposed) return;
    disposed = true;
    observer?.disconnect();
    resizeObserver?.disconnect();
    clearTimeout(resizeTimer);
    pages.forEach(releasePage);
    pages.clear();
    visible.clear();
    void pdf.destroy().catch(() => {});
  };
  const paint = async item => {
    if (disposed || !current()) return;
    const record = pages.get(item);
    if (record.painting) { record.pending = true; return; }
    record.painting = true;
    const revision = record.revision;
    let canvas;
    try {
      // Scale to the column's actual width. Bound raster memory, not column size.
      const scale = Math.max(1.5, Math.min(item.clientWidth * (window.devicePixelRatio || 1) / record.base.width,
        Math.sqrt(16000000 / (record.base.width * record.base.height))));
      if (scale <= record.scale) return;
      const viewport = record.page.getViewport({ scale });
      canvas = document.createElement('canvas');
      canvas.width = viewport.width; canvas.height = viewport.height;
      canvas.setAttribute('aria-label', `Report page ${item.dataset.page} of ${pdf.numPages}`);
      canvas.setAttribute('role', 'img');
      record.render = record.page.render({ canvasContext: canvas.getContext('2d'), viewport });
      try { await record.render.promise; } finally { record.render = null; }
      if (disposed || !current() || revision !== record.revision) return;
      // Keep the existing image visible until its sharper replacement is ready.
      if (record.canvas) {
        record.canvas.replaceWith(canvas);
        record.canvas.width = record.canvas.height = 0;
      } else item.append(canvas);
      record.canvas = canvas; record.scale = scale;
      record.error?.remove();
      record.error = null;
      if (!record.text) {
        const text = await record.page.getTextContent();
        if (disposed || !current()) return;
        const accessible = document.createElement('p');
        accessible.className = 'report-pdf-accessible-text';
        accessible.textContent = text.items.map(part => part.str || '').join(' ');
        item.append(accessible);
        record.text = accessible;
      }
    } catch (error) {
      if (!disposed && current() && revision === record.revision && !record.canvas && !record.error) {
        const message = document.createElement('p');
        message.textContent = 'This page could not be displayed. Download PDF to view the complete report.';
        item.append(message); record.error = message;
      }
    } finally {
      if (canvas && canvas !== record.canvas) releaseCanvas(canvas);
      record.painting = false;
      if (revision !== record.revision && !visible.has(item) && !disposed) record.page.cleanup?.();
      if (record.pending && visible.has(item)) { record.pending = false; void paint(item); }
    }
  };
  try {
    observer = new IntersectionObserver(entries => {
      for (const entry of entries) {
        const item = entry.target;
        if (!entry.isIntersecting) {
          visible.delete(item);
          const record = pages.get(item);
          if (record) releasePage(record);
          continue;
        }
        visible.add(item);
        void paint(item);
      }
    }, { root: container, rootMargin: '600px' });
    resizeObserver = new ResizeObserver(() => {
      clearTimeout(resizeTimer);
      resizeTimer = setTimeout(() => visible.forEach(item => { void paint(item); }), 120);
    });
    resizeObserver.observe(container);
    container.replaceChildren();
    for (let number = 1; number <= pdf.numPages; number++) {
      const page = await pdf.getPage(number);
      if (disposed || !current()) break;
      const viewport = page.getViewport({ scale: 1 });
      const item = document.createElement('section');
      item.className = 'report-pdf-page';
      item.dataset.page = String(number);
      item.style.aspectRatio = `${viewport.width} / ${viewport.height}`;
      item.setAttribute('aria-label', `Page ${number}`);
      pages.set(item, {page, base: viewport, scale: 0, revision: 0});
      container.append(item);
      if (number === 1 && eagerFirstPage) {
        await paint(item);
        if (current() && !pages.get(item).canvas) throw new Error('The first PDF page could not be displayed. Retry the preview.');
      }
      observer.observe(item);
    }
  } catch (error) {
    // Page metadata can fail after observers and earlier page renders exist.
    // Release those resources before the caller offers a fresh preview retry.
    dispose();
    throw error;
  }
  if (!current()) dispose();
  return dispose;
}
