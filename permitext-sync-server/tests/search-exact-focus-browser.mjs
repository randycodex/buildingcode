// Run against a disposable populated-workspace-performance-fixture.mjs server.
import assert from "node:assert/strict";

const { chromium } = await import(process.env.PLAYWRIGHT_MODULE_PATH || "playwright");
const fixtureURL = new URL(process.env.PERMITEXT_UX_FIXTURE_URL);
assert.equal(fixtureURL.hostname, "127.0.0.1");
assert.equal(fixtureURL.pathname, "/fixture/start");
const browser = await chromium.launch({
  headless: true,
  executablePath: process.env.CHROMIUM_PATH || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
});
const errors = [];
const searchOnly = process.argv.includes("--search-only");

async function openProject(viewport, { hasTouch = false, colorScheme = "dark" } = {}) {
  const page = await browser.newPage({ viewport, hasTouch, colorScheme, reducedMotion: "reduce" });
  page.setDefaultTimeout(15000);
  page.on("pageerror", error => errors.push(error.message));
  await page.goto(fixtureURL.href, { waitUntil: "domcontentloaded" });
  const workspace = page.locator("#workspace-actions");
  await workspace.waitFor();
  if (!await workspace.filter({ hasText: "Synthetic Project 1" }).count()) {
    await workspace.click();
    await page.getByRole("menuitemradio", { name: "Synthetic Project 1", exact: true }).click();
  }
  await workspace.filter({ hasText: "Synthetic Project 1" }).waitFor();
  return page;
}

async function openSearch(viewport, options) {
  const page = await openProject(viewport, options);
  await page.getByRole("button", { name: "Search", exact: true }).click();
  return page;
}

async function runQuery(page, query) {
  const input = page.locator(".search-input:visible");
  await input.fill(query);
  await input.press("Enter");
  if (query) {
    const edition = page.locator(".search-result-group-toggle:visible").first();
    await edition.waitFor();
    assert.equal(await edition.getAttribute("aria-expanded"), "false", "A new Codes query starts collapsed.");
    await edition.click();
  }
}

async function verifyKeyboardReturn(page, trigger, title, returnTarget = trigger) {
  await trigger.focus();
  await page.keyboard.press("Enter");
  const passage = page.locator(".reader-content [data-search-reader-focus]:focus");
  await passage.filter({ hasText: title }).waitFor();
  assert.match(await passage.textContent(), title);
  if (await trigger.evaluate(node => node.classList.contains("search-open-new-reader"))) {
    const reader = page.locator(".reader-panel:visible");
    assert.equal(await reader.getAttribute("data-result-reader-owner"), null);
    assert.equal(await reader.locator(".reader-column-tabs").isVisible(), true);
    assert.equal(await reader.locator(".panel-title").isVisible(), true);
  }
  const close = page.locator(".reader-panel:visible .reader-close");
  await close.focus();
  await page.keyboard.press("Enter");
  await close.waitFor({ state: "detached" });
  await returnTarget.and(page.locator(":focus")).waitFor();
}

async function verifySourceDetail(page, { owner, rows, title, scheme }) {
  const detail = page.locator(`.reader-panel[data-result-reader-owner^="utility:${owner}"]`);
  const close = detail.getByRole("button", { name: owner === "search" ? "Close Search detail" : "Close Evidence detail" });
  const passage = detail.locator(".is-source-target :is(.section-block, .section-html, p)").first();
  const current = rows.and(page.locator('[aria-current="true"]'));
  const expectedColor = scheme === "dark" ? "rgb(145, 232, 239)" : "rgb(0, 99, 109)";
  await rows.nth(1).waitFor();
  for (const index of [0, 1]) {
    const row = rows.nth(index);
    await row.click();
    await row.and(current).waitFor();
    assert.equal(await current.count(), 1);
    assert.equal(await row.locator(title).evaluate(node => getComputedStyle(node).color), expectedColor);
    if (owner === "saved") {
      const section = await evidenceDetailSection(detail, row);
      await section.locator(".reader-section-title[data-evidence-painted]").waitFor();
    } else {
      await passage.waitFor();
      assert.equal(await passage.evaluate(node => getComputedStyle(node).color), expectedColor);
    }
    assert.equal(await detail.locator(":scope > .panel-header > div:first-child").isVisible(), false);
    assert.equal(await detail.locator(".reader-column-tabs").isVisible(), false);
    assert.equal(await detail.locator(".selector-stack").isVisible(), false);
    const card = await detail.evaluate(node => {
      const header = node.querySelector(".panel-header");
      const body = node.querySelector(".reader-body");
      return {
        joins: Math.abs(header.getBoundingClientRect().bottom - body.getBoundingClientRect().top) < 1,
        sameSurface: getComputedStyle(header).backgroundColor === getComputedStyle(body).backgroundColor,
        rounded: parseFloat(getComputedStyle(body).borderBottomLeftRadius) > 0
      };
    });
    assert.deepEqual(card, { joins: true, sameSurface: true, rounded: true });
    const citation = await row.boundingBox();
    const panel = await detail.boundingBox();
    assert.ok(citation.x >= -1 && panel.x + panel.width <= page.viewportSize().width + 1,
      "The result and its detail share the viewport when both columns fit");
  }
  await close.click();
  await detail.waitFor({ state: "detached" });
  assert.equal(await current.count(), 0);
}

async function evidenceDetailSection(detail, row) {
  const key = await row.locator("..").getAttribute("data-saved-evidence-key");
  const [, sectionID] = key.split(":");
  assert.match(sectionID, /^\d+$/);
  return detail.locator(`.chapter-section[data-section-id="${sectionID}"]`);
}

async function verifyEvidenceSaveHighlight(page, scheme) {
  const detail = page.locator('.reader-panel[aria-label="Evidence detail"]');
  const row = page.locator(".saved-panel .saved-section-open:visible").filter({ hasText: /Whole section/ }).first();
  await row.waitFor();
  const section = await evidenceDetailSection(detail, row);
  const wholeKey = await row.locator("..").getAttribute("data-saved-evidence-key");
  await row.click();
  await row.and(page.locator('[aria-current="true"]')).waitFor();
  const heading = section.locator(".reader-section-title");
  const whole = section.locator(".reader-section-saved-marker");
  const block = section.locator(".annotated-code-block").filter({ has: page.locator(".section-block, .section-html") }).first();
  const body = block.locator(":scope > :first-child");
  const passage = block.locator(".inline-bookmark-toggle");
  await heading.waitFor();
  const sectionID = await section.getAttribute("data-section-id");
  const headingPart = await heading.getAttribute("data-evidence-part");
  const passagePart = await body.getAttribute("data-evidence-part");
  const paint = (part, saved) => page.waitForFunction(({ sectionID, part, saved }) => {
    const node = document.querySelector(`[aria-label="Evidence detail"] .chapter-section[data-section-id="${sectionID}"] [data-evidence-part="${part}"]`);
    if (!node) return false;
    const painted = [...(CSS.highlights.get("reader-saved-evidence") || [])].some(range => node.contains(range.startContainer));
    return painted === saved;
  }, { sectionID, part, saved });
  const toggle = async (button, saved) => {
    await button.and(page.locator(saved ? ":not(.is-saved):not([aria-busy])" : ".is-saved:not([aria-busy])")).waitFor({ state: "attached" });
    await button.click();
    await button.and(page.locator(saved ? ".is-saved:not([aria-busy])" : ":not(.is-saved):not([aria-busy])")).waitFor({ state: "attached" });
    assert.equal(await detail.locator(".reader-save-confirmation").count(), 0);
    assert.equal(await detail.locator(".is-source-target").count(), 0);
  };
  assert.equal(await heading.evaluate(node => getComputedStyle(node).getPropertyValue("--reader-notes-active-text").trim()),
    scheme === "dark" ? "#91e8ef" : "#00636d");
  await paint(headingPart, true);
  await paint(passagePart, true);
  await toggle(whole, false);
  await paint(headingPart, false);
  await paint(passagePart, false);

  await block.hover();
  await toggle(passage, true);
  await paint(headingPart, false);
  await paint(passagePart, true);
  await heading.locator("..").hover();
  await toggle(whole, true);
  await paint(headingPart, true);
  await paint(passagePart, true);
  await toggle(whole, false);
  await paint(headingPart, false);
  await paint(passagePart, true);
  const blockID = await block.getAttribute("data-block-id");
  const savedPassageRow = page.locator(`.saved-panel [data-saved-evidence-key=${JSON.stringify(wholeKey + blockID)}] > .saved-section-open`);
  await savedPassageRow.click();
  await savedPassageRow.and(page.locator('[aria-current="true"]')).waitFor();
  await paint(passagePart, true);
  await toggle(passage, false);
  await paint(passagePart, false);

  const quote = await body.evaluate(node => {
    const walker = document.createTreeWalker(node, NodeFilter.SHOW_TEXT);
    let text, words;
    while ((text = walker.nextNode())) {
      words = text.data.match(/[A-Za-z]{3,}(?: [A-Za-z]+){1,2}/);
      if (words) break;
    }
    if (!words) throw new Error("The fixture passage must have selectable text.");
    const range = document.createRange();
    range.setStart(text, words.index);
    range.setEnd(text, words.index + words[0].length);
    getSelection().removeAllRanges();
    getSelection().addRange(range);
    return words[0];
  });
  await page.getByRole("group", { name: "Selected passage" }).getByRole("button", { name: "Save to Evidence", exact: true }).click();
  await paint(passagePart, true);
  assert.equal(await body.evaluate(node => [...CSS.highlights.get("reader-saved-evidence")]
    .filter(range => node.contains(range.startContainer)).map(mark => {
      const text = document.createRange();
      text.setStart(mark.startContainer, mark.startOffset);
      text.setEnd(mark.endContainer, mark.endOffset);
      return text.toString();
    }).join("")), quote);
  await paint(headingPart, false);
  await toggle(whole, false);
  await paint(passagePart, false);

  await heading.locator("..").hover();
  await toggle(whole, true);
  await paint(headingPart, true);
}

try {
  const desktop = await openSearch({ width: 1440, height: 900 });
  await runQuery(desktop, "1004.5");
  const firstVisible = desktop.locator(".result-row-main:visible").first();
  await firstVisible.waitFor();
  assert.match(await firstVisible.innerText(), /1004\.5 Multiple occupancies\./);
  const bounds = await firstVisible.boundingBox();
  assert.ok(bounds.y >= 0 && bounds.y + bounds.height <= 900);
  const chapter = desktop.locator(".search-chapter-group[open]").filter({ has: firstVisible });
  const summary = chapter.locator("summary");
  await summary.click();
  await firstVisible.waitFor({ state: "hidden" });
  await desktop.waitForFunction(() => Object.keys(sessionStorage).filter(key => key.includes(":search-queries:"))
    .some(key => Object.values(JSON.parse(sessionStorage.getItem(key)).queries).some(instance =>
      instance.query === "1004.5" && Object.values(instance.searchPosition?.chapterExpansion || {}).includes(false))));
  await desktop.reload({ waitUntil: "domcontentloaded" });
  const exactChapter = desktop.locator(".search-chapter-summary").filter({ hasText: "Chapter 10: Means of Egress" }).first();
  await exactChapter.waitFor();
  assert.equal(await exactChapter.evaluate(node => node.parentElement.open), false,
    "An explicit chapter collapse survives reload");
  await exactChapter.click();
  const result = desktop.locator(".result-row-main:visible").filter({ hasText: "1004.5 Multiple occupancies." }).first();
  await verifyKeyboardReturn(desktop, result, /1004\.5 Multiple occupancies\./);

  const openNew = result.locator("..").getByRole("button", { name: "Open in new Reader", exact: true });
  await verifyKeyboardReturn(desktop, openNew, /1004\.5 Multiple occupancies\./);

  await runQuery(desktop, "FC 201");
  const fireDefinitions = desktop.locator(".search-chapter-group[open]")
    .filter({ has: desktop.locator(".search-chapter-title", { hasText: "Chapter 2: Definitions" }) });
  const definitionRow = fireDefinitions.locator(".result-row")
    .filter({ has: desktop.locator(".result-number", { hasText: /^FC 201$/ }) });
  await definitionRow.waitFor();
  assert.equal(await fireDefinitions.locator(".search-chapter-title").count(), 1);
  assert.match(await definitionRow.locator(".result-heading").innerText(), /^1\.\s*FC 201 General · Chapter 2: New York City Fire Code$/);
  assert.match(await definitionRow.locator("p").innerText(), /^201\.1 Scope\./);
  assert.equal(await definitionRow.locator(".result-chapter, .result-parent-scope").count(), 0);

  const searchDetail = desktop.locator('.reader-panel[data-result-reader-owner^="utility:search"]');
  const fireResult = definitionRow.locator(".result-row-main");
  await fireResult.click();
  await fireResult.and(desktop.locator('[aria-current="true"]')).waitFor();
  const activePassage = searchDetail.locator(".is-source-target :is(.section-block, .section-html, p)").first();
  await activePassage.waitFor();
  await runQuery(desktop, "");
  const recentFire = desktop.locator(".search-jump-list").getByRole("button", { name: /\b201\b.*General.*Fire Code/i });
  const currentRecentFire = recentFire.and(desktop.locator('[aria-current="true"]'));
  await currentRecentFire.waitFor();
  const color = node => getComputedStyle(node).color;
  assert.equal(await activePassage.evaluate(color), "rgb(145, 232, 239)");
  assert.equal(await recentFire.locator(".search-jump-preview").evaluate(color), "rgb(145, 232, 239)");
  const closeDetail = searchDetail.getByRole("button", { name: "Close Search detail" });
  await closeDetail.click();
  await currentRecentFire.waitFor({ state: "detached" });
  await recentFire.click();
  await currentRecentFire.waitFor();
  await activePassage.waitFor();
  assert.equal(await recentFire.locator("strong").evaluate(color), await activePassage.evaluate(color));
  await closeDetail.click();
  await currentRecentFire.waitFor({ state: "detached" });

  await runQuery(desktop, "FC 403.1");
  const subsectionRow = desktop.locator(".result-row:visible")
    .filter({ has: desktop.locator(".result-number", { hasText: /^FC 403$/ }) });
  await subsectionRow.waitFor();
  assert.match(await subsectionRow.locator(".result-title").innerText(), /Public Gatherings/i);
  assert.match(await subsectionRow.locator("p").innerText(), /^403\.1 General\./);

  await runQuery(desktop, "PC 403.1");
  await firstVisible.filter({ hasText: "Minimum number of fixtures" }).waitFor();
  assert.equal(await firstVisible.evaluate(node => node.closest(".search-result-group").dataset.codePrefix), "PC");

  const chapterRequest = /\/code\/chapters\/\d+(?:\?|$)/;
  let releaseChapter;
  const chapterCanLoad = new Promise(resolve => { releaseChapter = resolve; });
  await desktop.route(chapterRequest, async route => {
    await chapterCanLoad;
    await route.continue();
  });
  const chapterStarted = desktop.waitForRequest(chapterRequest);
  await firstVisible.press("Enter");
  await chapterStarted;
  const searchField = desktop.locator(".search-input:visible");
  await searchField.focus();
  releaseChapter();
  await desktop.locator(".reader-content .is-source-target").first().waitFor();
  assert.equal(await searchField.evaluate(node => node === document.activeElement), true,
    "An in-flight Reader must respect focus moved by the user");
  await desktop.close();

  const tablet = await openSearch({ width: 768, height: 1024 }, { hasTouch: true });
  await runQuery(tablet, "1004.5");
  const tabletResult = tablet.locator(".result-row-main").filter({ hasText: "1004.5 Multiple occupancies." }).first();
  await tabletResult.waitFor();
  await verifyKeyboardReturn(tablet, tabletResult, /1004\.5 Multiple occupancies\./);
  await tablet.close();
  for (const scheme of ["dark", "light"]) {
    const page = await openSearch({ width: 1600, height: 900 }, { colorScheme: scheme });
    await runQuery(page, "fire escape");
    await verifySourceDetail(page, { owner: "search", rows: page.locator(".search-panel .result-row-main:visible"), title: ".result-title", scheme });
    if (!searchOnly) {
      await page.getByRole("button", { name: "Evidence", exact: true }).click();
      await verifySourceDetail(page, { owner: "saved", rows: page.locator(".saved-panel .saved-section-open:visible"), title: ".saved-section-title", scheme });
      await verifyEvidenceSaveHighlight(page, scheme);
    }
    await page.close();
  }
  assert.deepEqual(errors, []);
  console.log("Search detail matches the current row in light and dark. Search focus returns on desktop and tablet.");
  if (!searchOnly) console.log("Evidence highlights track whole-section and passage bookmarks without a save banner.");
} finally {
  await browser.close();
}
