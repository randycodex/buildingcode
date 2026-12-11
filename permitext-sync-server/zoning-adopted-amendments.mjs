import { createHash } from "node:crypto";
import { readFile } from "node:fs/promises";
import { parseZoningChapterHTML } from "./zoning-resolution.mjs";

const directory = new URL("./config/zoning-adopted-amendments/2026-11-12/", import.meta.url);
const digest = bytes => createHash("sha256").update(bytes).digest("hex");
const escape = value => String(value).replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll('"', "&quot;");
const paragraph = (text, sections) => `<p>${escape(text)
  .replace(/#([^#]+)#/g, "<strong><em>$1</em></strong>")
  .replace(/\b\d{2,3}-\d{2,3}\b/g, number => {
    const target = sections.find(section => section.sectionNumber === number);
    return target ? `<a href="${escape(target.sourceURL)}" data-permitext-zr-source="${escape(target.sourceURL)}">${number}</a>` : number;
  })}</p>`;

function uniqueIndex(blocks, predicate, label) {
  const indexes = blocks.flatMap((block, index) => predicate(block) ? [index] : []);
  if (indexes.length !== 1) throw new Error(`Expected one ${label}; found ${indexes.length}. Stop for source review.`);
  return indexes[0];
}

const queensAdoptionDate = "2026-11-19";
const queensAdoptions = [
  {
    resolution: 754, application: "N 260185 ZRQ", title: "100-12 Queens Boulevard",
    map: 4, sourceURL: "https://legistar.council.nyc.gov/LegislationDetail.aspx?GUID=52C87E4A-4D22-4CD6-A2FF-8324E158FEB5&ID=8315998"
  },
  {
    resolution: 752, application: "N 260235 ZRQ", title: "108-05 68th Road",
    map: 6, sourceURL: "https://legistar.council.nyc.gov/LegislationDetail.aspx?GUID=A02A431D-636F-4282-99BA-BFFBCF03A792&ID=8315996"
  }
];

/** Record adopted provenance and localize the two DCP inline map images. */
export async function prepareConsolidatedZoningAdoptions(sections) {
  const historical = JSON.parse(await readFile(new URL("amendments.json", directory), "utf8"));
  const adoptions = historical.amendments.map(({ sections: excerpts, maps, ...source }) => ({
    ...source, incorporatedInConsolidation: true,
    affectedSections: excerpts.map(section => section.sectionNumber),
    ...(maps ? { affectedMaps: maps.map(map => map.number) } : {})
  }));
  const index = sections.find(section => section.sourceNodeID === 21424);
  const queens = sections.find(section => section.sourceNodeID === 21768);
  if (index?.lastAmended !== queensAdoptionDate || !queens) {
    throw new Error("Missing the November 19 Appendix F index or Queens appendix.");
  }
  const embeddedAssets = new Map();
  for (const { map, ...source } of queensAdoptions) {
    const heading = uniqueIndex(queens.blocks, block => block.plainText === `Map ${map} - (11/19/26)`, `Queens CD 6 Map ${map}`);
    const imageBlock = queens.blocks[heading].html.includes("data:image/jpeg") ? queens.blocks[heading] : queens.blocks[heading + 1];
    const inlineImages = [...(imageBlock?.html || "").matchAll(/<img alt="" src="data:image\/jpeg;base64,([a-z\d+/=]+)"[^>]*>/gi)];
    if (inlineImages.length !== 1) throw new Error(`Expected one official image for Queens CD 6 Map ${map}.`);
    const [tag, data] = inlineImages[0];
    const bytes = Buffer.from(data, "base64");
    if (bytes.toString("base64") !== data || bytes.subarray(0, 3).toString("hex") !== "ffd8ff") {
      throw new Error(`Invalid official JPEG for Queens CD 6 Map ${map}.`);
    }
    // The source publishes each JPEG inside the appendix HTML, without an individual URL.
    const assetURL = `${queens.sourceURL}#queens-cd6-map-${map}.jpg`;
    const label = `Appendix F, Queens Community District 6, Map ${map} — ${source.title}, adopted November 19, 2026`;
    imageBlock.html = imageBlock.html.replace(tag, `<img src="${escape(assetURL)}" alt="${escape(label)}">`);
    queens.sourceAssets.push(assetURL);
    queens.mapReferences.push({ kind: "zoning-map", label, sourceURL: assetURL });
    embeddedAssets.set(assetURL, { bytes, contentType: "image/jpeg" });
    adoptions.push({ ...source, adoptedDate: queensAdoptionDate, effectiveDate: queensAdoptionDate,
      incorporatedInConsolidation: true, affectedSections: ["APPENDIX F"], affectedMaps: [map],
      sourceSectionIDs: [index.id, queens.id], consolidatedSourceURL: queens.sourceURL,
      mapSHA256: digest(bytes) });
    for (const section of [index, queens]) {
      const reportNumber = source.application.replaceAll(" ", "");
      section.amendmentHistory = section.amendmentHistory.filter(event => event.reportNumber !== reportNumber);
      section.amendmentHistory.unshift({
        effectiveDate: queensAdoptionDate, reportNumber, reportURL: source.sourceURL,
        projectName: source.title, action: "Amended", notes: `Council Resolution ${source.resolution}, Queens CD 6 Map ${map}.`,
        description: source.title
      });
    }
  }
  queens.lastAmended = queensAdoptionDate;
  queens.effectiveDate = queensAdoptionDate;
  return { adoptions, embeddedAssets };
}

function parseReplacement(section, html, title = section.title) {
  return parseZoningChapterHTML(`<article class="node--type-section node--view-mode-default"
    data-node-id="${section.sourceNodeID}" data-section="${escape(section.sectionNumber)}" about="${escape(section.sourcePath)}">
    <h3>${escape(title)}</h3><time datetime="2026-11-12">11/12/2026</time>
    <div class="sec-body"><div class="field--name-body field__item">${html}</div></div></article>`, {
    articleRoman: section.article.roman, articleTitle: section.article.title,
    chapterNumber: section.chapter.number, chapterTitle: section.chapter.title,
    canonicalChapterNumber: section.chapter.canonicalNumber, sourcePath: section.sourcePath
  }).sections[0];
}

/** Apply only the finally adopted resolutions, retaining all omitted/unchanged law. */
export async function applyZoningAdoptedAmendments(sections) {
  const renderParagraph = text => paragraph(text, sections);
  const manifest = JSON.parse(await readFile(new URL("amendments.json", directory), "utf8"));
  const embeddedAssets = new Map();
  for (const adoption of manifest.amendments) {
    const original = await readFile(new URL(`../${adoption.sourceFile}`, import.meta.url));
    if (digest(original) !== adoption.sourceSHA256) throw new Error(`Council resolution ${adoption.resolution} source checksum changed.`);
    const affected = [];
    for (const enacted of adoption.sections) {
      const section = sections.find(section => section.sectionNumber === enacted.sectionNumber);
      if (!section) throw new Error(`Missing amended section ${enacted.sectionNumber}.`);
      if (section.lastAmended >= adoption.adoptedDate) throw new Error(`DCP already revised ${enacted.sectionNumber}; reconcile the adopted supplement before importing.`);
      let html;
      if (enacted.sectionNumber === "81-744") {
        // Resolution 737 prints only the changed opening and paragraph (a).
        // Paragraphs (b), (c), and the contribution-rate footnote remain law.
        const blocks = section.blocks.map(block => ({ ...block }));
        const granting = uniqueIndex(blocks, block => block.plainText.startsWith('A “granting site”'), "granting-site definition");
        const definition = enacted.paragraphs.find(text => text.startsWith('A “granting site”'));
        if (!definition) throw new Error("Missing adopted granting-site definition.");
        blocks[granting].html = renderParagraph(definition);
        const maximum = uniqueIndex(blocks, block => /^\(1\)\s+the maximum amount of floor area transferred/.test(block.plainText), "81-744(a)(1)");
        const start = enacted.paragraphs.findIndex(text => /^\(1\)/.test(text));
        const end = enacted.paragraphs.findIndex((text, index) => index > start && /^\(2\)/.test(text));
        if (start < 0 || end < 0) throw new Error("Unrecognized 81-744(a)(1) adopted excerpt.");
        blocks.splice(maximum, 1, ...enacted.paragraphs.slice(start, end).map(text => ({ html: renderParagraph(text) })));
        html = blocks.map(block => block.html).join("\n");
      } else {
        html = enacted.paragraphs.map(renderParagraph).join("\n");
      }
      const replacement = parseReplacement(section, html, enacted.title);
      Object.assign(section, replacement, {
        chapterID: section.chapterID,
        amendmentHistory: section.amendmentHistory,
        consolidatedSourceContentHash: section.sourceContentHash,
        supplementaryAdoptions: [adoption.application]
      });
      affected.push(section);
    }
    if (adoption.maps) {
      const section = sections.find(section => section.sourceNodeID === 21188);
      if (!section) throw new Error("South Richmond Appendix A must be imported with its chapter.");
      const blocks = section.blocks.map(block => ({ ...block }));
      for (const map of adoption.maps) {
        const heading = uniqueIndex(blocks, block => block.plainText.startsWith(`Map ${map.number} — Open Space Network`), `South Richmond Map ${map.number}`);
        const image = heading + 1 + uniqueIndex(blocks.slice(heading + 1).slice(0, 2), block => block.html.includes("<img"), `Map ${map.number} image`);
        blocks[heading].html = renderParagraph(`Map ${map.number} — Open Space Network (11/12/2026)`);
        blocks[image].html = map.images.map((asset, index) => `<img src="${escape(asset.sourceURL)}" alt="Map ${map.number} — Open Space Network${map.images.length > 1 && index === 0 ? ' legend' : ''}; adopted November 12, 2026, Resolution 736">`).join("\n");
        for (const asset of map.images) {
          const bytes = await readFile(new URL(asset.file, directory));
          if (digest(bytes) !== asset.sha256) throw new Error(`Map ${map.number} checksum changed.`);
          embeddedAssets.set(asset.sourceURL, { bytes, contentType: asset.contentType });
        }
      }
      const replacement = parseReplacement(section, blocks.map(block => block.html).join("\n"));
      Object.assign(section, replacement, {
        chapterID: section.chapterID, appendix: section.appendix,
        amendmentHistory: section.amendmentHistory,
        amendmentHistorySourceURL: section.amendmentHistorySourceURL,
        consolidatedSourceContentHash: section.sourceContentHash,
        supplementaryAdoptions: [adoption.application]
      });
      affected.push(section);
    }
    for (const section of affected) {
      section.amendmentHistory = section.amendmentHistory.filter(event =>
        event.reportNumber !== adoption.application.replaceAll(" ", ""));
      section.amendmentHistory.unshift({ effectiveDate: adoption.effectiveDate,
        reportNumber: adoption.application.replaceAll(" ", ""), reportURL: adoption.sourceURL,
        projectName: adoption.title, action: "Amended", notes: `Council Resolution ${adoption.resolution}; adopted ${adoption.adoptedDate}; DCP consolidation through ${manifest.consolidatedTextChangesThrough}.`,
        description: adoption.title });
    }
  }
  return { manifest, embeddedAssets };
}
