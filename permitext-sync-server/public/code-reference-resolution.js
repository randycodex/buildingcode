// Reference navigation only. Saved evidence continues to use exact section IDs.
export function rewritePublishedLocalLawLinks(html) {
  if (!/JD_L\.L\./i.test(html)) return html;
  return html.replace(/<\s*Link\b([^>]*)>([\s\S]*?)<\s*\/\s*Link\s*>/gi, (link, attributes, label) => {
    const path = attributes.match(/\bpathname\s*:\s*['"](\/codes\/newyorkcity\/latest\/NYCadmin\/0-0-0-[0-9]+)['"]/i)?.[1];
    const fragment = attributes.match(/\bhash\s*:\s*['"]#(JD_L\.L\.\s*[0-9]{4}\/[0-9]{1,3})['"]/i)?.[1];
    if (!path || !fragment) return link;
    const href = `https://codelibrary.amlegal.com${path}#${encodeURI(fragment)}`;
    return `<a class="inline-code-reference" href="${href}" target="_blank" rel="noopener noreferrer">${label}</a>`;
  });
}

export function referenceNumber(value) {
  return String(value || "").trim().replace(/^Section\s+/i, "").replace(/\([^)]+\)/g, "").replace(/\.$/, "").toUpperCase();
}

export function codeReferenceRequest(params) {
  const required = ["include", "code", "version", "number", "kind"];
  const kinds = ["section", "article-or-section", "table", "figure", "appendix-section", "chapter", "appendix"];
  if (required.some(key => params.getAll(key).length !== 1 || !params.get(key).trim()) ||
      params.get("include") !== "metadata" || !kinds.includes(params.get("kind")) ||
      !/^[A-Z][A-Z0-9]{0,7}$/i.test(params.get("code")) || params.get("number").length > 200 ||
      !/^[A-Z0-9]+(?:[-.][A-Z0-9]+)*(?:\([A-Z0-9]+\))*$/i.test(params.get("number"))) {
    const error = new Error("Provide one code, exact edition, reference number and reference kind for metadata resolution.");
    error.statusCode = 400;
    throw error;
  }
  return {code: params.get("code").toUpperCase(), version: params.get("version"),
    number: params.get("number").toUpperCase(), kind: params.get("kind")};
}

export function indexCodeReferences(records, {code, version}) {
  const belongsToChapter = section => {
    const chapter = String(section.sourceChapterNumber || section.chapterNumber || "");
    if (!["BC", "PC", "MC", "FGC"].includes(code) || !/^\d+$/.test(chapter)) return true;
    // Imported lists can carry another section's number inside Chapter 10.
    // Use the enacted numbering hierarchy to exclude those catalog aliases.
    return new RegExp(`^${chapter}\\d{2}(?:\\.|$)`).test(referenceNumber(section.sectionNumber));
  };
  const entries = [...new Map([...records].filter(section => section.codePrefix === code && section.codeVersion === version && belongsToChapter(section))
    .map(section => [String(section.id), section])).values()];
  const byNumber = new Map();
  const byChapter = new Map();
  const numbers = new Map();
  const prefix = new RegExp(`^${code}\\s+`);
  function add(map, key, section) {
    if (!map.has(key)) map.set(key, []);
    map.get(key).push(section);
  }
  for (const section of entries) {
    const number = referenceNumber(section.sectionNumber).replace(prefix, "");
    numbers.set(section, number);
    add(byNumber, number, section);
    const chapters = new Set([section.sourceChapterNumber, section.chapterNumber, section.navigationChapterNumber]
      .map(value => String(value || "").toUpperCase()));
    for (const chapter of chapters) add(byChapter, chapter, section);
  }
  return {byNumber, byChapter, numbers};
}

export function resolveCodeReference(records, target) {
  return resolveIndexedCodeReference(indexCodeReferences(records, target), target);
}

export function resolveIndexedCodeReference(index, target) {
  const {code, number, kind} = target;
  const numberOf = section => index.numbers.get(section);
  const requested = referenceNumber(number);
  const chapter = kind === "chapter" || kind === "appendix";
  const order = (a, b) => numberOf(a).localeCompare(numberOf(b), "en", {numeric: true, sensitivity: "base"});
  let matches = [], match = "exact";
  if (chapter) {
    matches = index.byChapter.get(requested) || [];
    // Catalogs also contain numbered list aliases (1.1, 2.1). Start a
    // chapter at its enacted section, rather than at one of those aliases.
    const stem = ["AC", "T28"].includes(code) ? /^28-/ : /^\d+$/.test(requested)
      ? new RegExp(`^${requested}\\d{2}(?:\\.|$)`) : /^[A-Z]\d/.test(requested)
      ? new RegExp(`^${requested}\\d{2}(?:\\.|$)`) : new RegExp(`^${requested}\\d`);
    const numbered = matches.filter(section => stem.test(numberOf(section)));
    if (numbered.length) matches = numbered;
    match = "chapter-start";
  } else {
    matches = index.byNumber.get(requested) || [];
    if (!matches.length) {
      for (const [candidate, sections] of index.byNumber) {
        if (candidate.startsWith(`${requested}.`)) matches.push(...sections);
      }
      match = "first-subsection";
    }
    if (!matches.length) {
      let parent = requested;
      while (!matches.length && parent.includes(".")) {
        parent = parent.slice(0, parent.lastIndexOf("."));
        matches = index.byNumber.get(parent) || [];
      }
      match = "containing-section";
    }
  }
  if (!matches.length || (match === "containing-section" && /^[A-Z]$/.test(numberOf(matches[0])))) {
    const error = new Error(`${code} ${kind === "chapter" ? "Chapter " : kind === "appendix" ? "Appendix " : ""}${number} is not available in this code edition. No other section or edition was substituted.`);
    error.statusCode = 404;
    throw error;
  }
  const chapters = new Set(matches.map(section => String(section.navigationChapterID || section.chapterID)));
  if ((["exact", "containing-section"].includes(match) && matches.length !== 1) || chapters.size > 1) {
    const error = new Error("This reference matches multiple destinations in this edition. Open its exact source instead.");
    error.statusCode = 409;
    throw error;
  }
  return {section: matches.reduce((first, section) => order(section, first) < 0 ? section : first), referenceTarget: {kind, number, match}};
}

// Download generations are immutable. Keep only the last edition, including
// its pending IndexedDB scan, while a Reader follows links in that edition.
export function createInstalledCodeReferenceResolver() {
  let current;
  return async function resolveInstalled(installID, target, loadRecords) {
    const key = JSON.stringify([installID, target.code, target.version]);
    if (current?.key !== key) {
      const pending = Promise.resolve().then(loadRecords).then(records => indexCodeReferences(records, target));
      current = {key, pending};
    }
    const {pending} = current;
    let index;
    try {
      index = await pending;
    } catch (error) {
      if (current?.pending === pending) current = undefined;
      throw error;
    }
    return resolveIndexedCodeReference(index, target);
  };
}
