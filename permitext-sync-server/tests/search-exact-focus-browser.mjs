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
}

async function verifyKeyboardReturn(page, trigger, title, returnTarget = trigger) {
  await trigger.focus();
  await page.keyboard.press("Enter");
  const passage = page.locator(".reader-content [data-search-reader-focus]:focus");
  await passage.waitFor();
  assert.match(await passage.innerText(), title);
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
    await passage.waitFor();
    assert.equal(await current.count(), 1);
    assert.equal(await row.locator(title).evaluate(node => getComputedStyle(node).color), expectedColor);
    assert.equal(await passage.evaluate(node => getComputedStyle(node).color), expectedColor);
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
  assert.equal(await definitionRow.locator(".result-heading").innerText(), "FC 201 General");
  assert.match(await definitionRow.locator("p").innerText(), /^201\.1 Scope\./);
  assert.equal(await definitionRow.locator(".result-chapter, .result-parent-scope").count(), 0);

  const searchDetail = desktop.locator('.reader-panel[data-result-reader-owner^="utility:search"]');
  const fireResult = definitionRow.locator(".result-row-main");
  await fireResult.click();
  await fireResult.and(desktop.locator('[aria-current="true"]')).waitFor();
  await runQuery(desktop, "");
  const recentFire = desktop.getByRole("button", { name: /^FC 201.*General.*Fire Code/i });
  const currentRecentFire = recentFire.and(desktop.locator('[aria-current="true"]'));
  await currentRecentFire.waitFor();
  const activePassage = searchDetail.locator(".is-source-target :is(.section-block, .section-html, p)").first();
  const color = node => getComputedStyle(node).color;
  assert.equal(await activePassage.evaluate(color), "rgb(145, 232, 239)");
  assert.equal(await recentFire.locator(".search-jump-preview").evaluate(color), "rgb(145, 232, 239)");
  const closeDetail = searchDetail.getByRole("button", { name: "Close Search detail" });
  await closeDetail.click();
  await currentRecentFire.waitFor({ state: "detached" });
  await recentFire.click();
  await currentRecentFire.waitFor();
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
    await page.getByRole("button", { name: "Evidence", exact: true }).click();
    await verifySourceDetail(page, { owner: "saved", rows: page.locator(".saved-panel .saved-section-open:visible"), title: ".saved-section-title", scheme });
    await page.close();
  }
  assert.deepEqual(errors, []);
  console.log("Search and Evidence detail cards match their current rows in light and dark, transfer the highlight, and clear it on close. Search focus returns on desktop and tablet.");
} finally {
  await browser.close();
}
