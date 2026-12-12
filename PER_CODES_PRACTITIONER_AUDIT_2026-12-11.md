# Per Codes | Web and iOS practitioner review
December 11, 2026 · Local main at `1f7dbe2dd` · Read-only product audit

## Performance follow-up

Both variants include the UI refinements. The comparison isolates the subsequent performance changes. No layout, text, font or navigation changes were made in this pass.

### Browser measurements

The previous build already bundled the application. The new production build also removes whitespace left by ES library mode and minifies the workspace stylesheet. The original development files stay readable. The entry still makes one eager JavaScript request and keeps optional editors lazy.

| Production asset | Before, bytes | After, bytes | Before gzip | After gzip |
| --- | ---: | ---: | ---: | ---: |
| JavaScript | 1,871,252 | 1,559,865 | 502,820 | 456,581 |
| CSS | 649,839 | 552,313 | 97,845 | 86,140 |
| Combined | 2,521,091 | 2,112,178 | 600,665 | 542,721 |

Local Chrome used fresh browser contexts, synthetic signed-in fixtures and alternating baseline and optimized builds served through request interception. Medians in milliseconds cover navigation to the selected project, entering “wind loads” to visible results including expanding the edition, and opening the first result to a visible Reader target. Each phase was measured separately.

| Workload | Runs per build | Project ready | Search | Reader |
| --- | ---: | ---: | ---: | ---: |
| Small, 2 projects and 12 saved items | 6 | 315 → 273.5 | 110 → 99 | 180 → 178.5 |
| Large, 12 projects, 1,000 saved items and 60 notes | 18 | 376.5 → 358.5 | 146.5 → 145.5 | 259 → 252 |

The large fixture varied between batches. Its first six runs had slightly slower median readiness on the new build. The clearest measured benefit is the smaller payload. Matching light and dark Search/Reader screenshots had identical hashes for each workload. These timings exclude production network conditions and real account sign-in.

### iOS measurements

On the iOS 27 QA simulator, the inactive secondary Reader now skips speculative startup work when it shares the owner's loaded store. It retains last-chapter preparation and warms visible chapters on activation. A separate edition still prepares its own store. Remaining authored warmup runs at utility priority.

| Debug simulator signpost | Before | After |
| --- | --- | --- |
| First usable content, three relaunches, ms | 450, 397, 477 | 404, 425, 414 |
| Median, ms | 450 | 414 |
| Authored background warmup runs per launch | 2 | 1 |

The signpost starts at library initialization. It excludes process creation, pre-main work and installation. The first run after the final install reported 1,244 ms within this interval and was excluded from the relaunch comparison. No matched first-install baseline was collected. The earlier blank launch screenshot therefore remains inconclusive. The simulator build succeeded. The physical app was left installed and running as found.

## Follow-up implementation and verification

The original observations below describe the pre-change build. This follow-up supersedes those findings where noted.

- The simulator console identified missing Keychain entitlement -34018. A signed debug build launched without disabling Clerk. Unsigned debug simulators now check for that error before configuring Clerk. Release authentication is unchanged. The unsigned fallback has not been retested on an unsigned binary.
- Chapters keeps its two columns, card style and floating controls. Four rows were readable in both simulator themes. A cold launch capture was still blank at the first check around ten seconds after install. Later captures showed Chapters. Device startup timing and scrolling remain unmeasured.
- Web history drops ordinal prefixes. Generic headings now get secondary context. iOS requests extra metadata for generic headings. Both clients prioritize matching table numbers. The local Chrome fixture opened Table 1607.1 in view instead of a passing reference. Exact table targeting across every edition and native Reader navigation remain unverified.
- Coordination now uses a single conversation opener with the source pane and exact answer ID. Owner and shared-only routing passed a component check. No live collaboration session was used.
- Report code-basis metadata flags recognized construction source years differing from the recorded project default. Zoning revision dates are excluded. Existing calculation output already carries the equation, units, source and custom-factor rationale, and the existing Report destination controls were retained.
- Workspace performance, responsiveness, workflow views, smooth performance, native project cache, native Reader workflow, mixed-edition, calculation and report export checks passed. Tests used local data. No release or physical phone installation was performed.

## Original audit

### Decision

Investigate simulator launch before signing off on iOS. For daily use, put the next design effort into identifying the exact provision, table or answer and keeping it identifiable when it moves into a project.

## Findings in priority order

### 1. iOS · Launch failure in the installed QA build

On the iOS 27 Swipe Back QA simulator, a normal launch returned to Home. Two Dec 11 crash logs (13:18 and 19:29 local time, the latter from this audit) show build 463 trapping in Clerk.configure during PermitextApp initialization. The same installation reached Chapters using the debug switch --permitext-disable-clerk. That isolates a startup path. It does not establish the underlying cause or the behavior of the phone or distribution binary.

Inspect the bundled configuration and Clerk assertion message in a fresh build. PermitextApp.swift lines 302–313 check for absent, empty and unresolved keys before calling the SDK. Verify malformed configuration and duplicate initialization separately. Retest a normal cold launch signed out and signed in, then without connectivity. Require a usable recovery screen for configuration failures. Keep authentication enabled in release testing.

### 2. Web · Coordination can lose the exact answer and repeats a request

In public/app.js lines 35998–36023, the owner path resolves an answer, fetches the conversation, assigns it globally, then opens it by ID alone. Lines 25259–25330 fetch it again when no conversation is supplied. The caller also omits focusAnswerID, which the opener supports at line 25422. A reviewer following a comment about an earlier answer may have to hunt through later replies. This is a source finding. Live feature availability and the visible landing position were not verified.

Use one authoritative open, resolve the answer to its message ID and focus it. Avoid changing global selection before checking the account and project again. Test a thread pointing to the middle of three replies, a delayed response after switching projects and the existing shared-only restriction. Expect one conversation request and the referenced answer in view.

### 3. Both · Search results need stronger context for technical work

Local 2022 BC endpoint observations below describe retrieval, not code advice. The web result row renders an ordinal, number, heading and snippet inside groups (public/app.js line 22718). Check what stays visible after scrolling away from the group header.

| Task | Observed first result | Recommended change |
| --- | --- | --- |
| Architect looking up “dead end corridor” | 1020.4 Dead ends | Keep this direct result. Show the parent topic when a heading is generic. |
| Architect checking “occupant load factor” | 1004.1.2 Multiple function occupant load | Offer a separately labeled table match when indexed. Test whether users can find the factor and its footnote without a second query. |
| Structural engineer entering “Table 1607.1” | 1607.1 General, same as entering the section number | Distinguish table and section targets. Show the table caption and open at the table with notes accessible. Verify existing deep links before changing navigation. |
| Engineer searching “wind loads” | 1609.6.1 Scope | Include the parent heading so the user can tell what the scope covers. |
| Researcher searching “seismic design category” | Definitions, then 1613.3.5 | Label definition and provision separately. Preserve both intents. |
| Engineer searching “live load reduction” | 1607.11 followed by two subprovisions | Keep this ordering and add it to regression tests. |

A good acceptance exercise is to save a table row, its units and qualifying note, then reopen it from a report. Verify the edition, table, row and note survive. This end-to-end behavior remains untested.

### 4. iOS · Chapter browsing uses too much vertical space for repeat lookups

The simulator showed six fully readable cards. The floating source selector crossed the next row of titles at rest. BrowseView.swift lines 1352–1363 reserve five title lines even for “Definitions.” This is a density issue. Permanent obstruction was not demonstrated.

Keep the visual grid and offer a remembered compact list with chapter number, full title and quick jump. Let large accessibility text wrap. Ensure the final row scrolls above both bottom controls. Test light and dark appearance, landscape and large text. Give the abbreviated AC source an accessible full name.

### 5. Web · Remove duplicate decisions and protect the research trail

An older desktop capture predating the removal of Evidence shows numbered recent items alongside numbered sections, timestamps and long excerpts. Verify the current layout before making changes. Remove ranking numbers from chronological history, retain time and source, and shorten excerpts until hover or keyboard focus. Preserve distinct recent queries and recently viewed provisions. They answer different questions.

For a project review, make the current search scope and edition visible beside the query, especially after moving between Codes and Project. Show a compact mismatch notice when a saved citation differs from the project basis. Keep historical citations intact. Verify current scope controls and any existing warnings in a signed-in session before adding UI.

Use one capture action with a visible destination when saving a provision. Keep the cited source visible alongside the interpretation in Notes and in the resulting Report. For calculations, carry assumptions, units and source references into the review view. Prefer a link back to the saved calculation over another editable copy. These are design proposals, not verified missing capabilities.

## Performance and regression evidence

Nine sequential local loopback HTTP requests included response decoding, one enabled 2022 BC source, grouped word matching and a limit of 25. First request “live load” took 177 ms. Seven other distinct queries took 22–102 ms. “Live load reduction” took 30 ms then 6 ms on repeat. These single samples exclude browser paint, mobile rendering and production network latency. They do not justify replacing the search engine.

The workspace entry app.js is 2,340,985 bytes uncompressed and styles.css is 649,621 bytes. Measure compressed transfer, script evaluation and time to first usable search before splitting infrequent editing or export code. Preserve offline availability. On iPhone measure cold launch to usable content and Reader scroll hitches on a long illustrated chapter. No device frame rate, memory or production latency measurements were collected.

Passed local checks included citation workflows, mixed-edition references, report evidence export, search relevance, offline group pagination, Reader visibility and windowing, scroll measurement, column expansion, request cancellation and prepared ranking. Native component checks passed for search cancellation and scope isolation, 17 search pack cases, image preparation, history preview and off-main cache operations.

Three distinct blockers interrupted broader suites. Repair these before treating the performance suite as a release signal.

- reader-split-cache.mjs lacks rewritePublishedLocalLawLinks in its isolated context. The app imports it at line 109.
- native-project-hub-cache-worker-contract.py compiles a fixture missing personalCacheScope. The application defines it in CodeModels.swift line 2157.
- Workflow and responsiveness checks expect an anchorPane call signature absent from the coordination path. Verify intended pane placement and exact answer focus with a behavioral test before changing that expectation.

## Original audit coverage limits

The web review used local source, a repository UI capture, local HTTP requests and tests. No live signed-in browser walkthrough was performed. iOS evidence includes simulator launch, the Chapters screen, Swift source and component tests. The installed binary was not rebuilt from this commit. The physical phone and its automation were left untouched. No production changes, deployments or app edits were made.

## Physical iPhone profiling retry

Instruments attached to the existing Per Codes process (PID 5277) on the iPhone 17 Pro. No app was installed or relaunched. These samples describe the installed build, not the local optimizations.

- Activity Monitor, 10 seconds. Seven footprint samples ranged from 173.58 to 173.60 MiB. Reported CPU ranged from 0.0% to 0.1% after the initial sample.
- Animation Hitches, 15 seconds. Two potential main-thread interaction delays of 34.06 and 33.23 ms occurred consecutively. No confirmed hitches were recorded. Only two frame lifetimes were captured, insufficient for a scrolling or frame-rate conclusion.
- Active use, memory growth over time and cold launch remain unmeasured on this device.

## Physical stress test on the latest local changes

Nine device checks passed on the iPhone 17 Pro. The signed Debug QA app used its own app and runner IDs and synthetic accounts. Its Swift sources matched the local application. The build 582 record identifies the same base commit, 1f7dbe2dd. The QA build inherited project number 463 because the normal release command overrides that number. Timing comparisons with the everyday Release app would require matched builds.

| Workload | Device result |
| --- | --- |
| Three measured app process launches | 489, 487 and 522 ms. Mean 499 ms. This is XCTest launch timing, excluding installation and distinct from first usable library content. |
| Five measured long 2014 BC chapter scrolls | XCTest reported 81.4 fps, mean peak physical memory 176 MB and 2.75 CPU seconds per measured gesture including settling. The separate frame count field returned zero, so treat the rate as indicative. |
| Four measured five-step project tab cycles after warmup | Notes → Reader → Search → Reader → Project. Mean CPU time 2.13 seconds per cycle. End footprints were 101.6, 101.4, 101.4 and 105.6 MB. The final increase warrants longer sampling. |
| Current five-tab Chapter 7 open, two fast scrolls and back | One warmup plus three measured cycles, 3.56 CPU seconds per measured cycle. End footprints 112.5, 112.2 and 112.0 MB. Peaks rose from 145.8 to 180.2 MB. |
| Current Reader display link | Eight flings recorded 1,118 callback intervals with a 16.7 ms median and 99th percentile. No interval exceeded 33.34 ms. These are app callbacks, not GPU presentation. |
| Navigation and sources | Notes toolbar navigation, horizontal Fuel Gas table scrolling, 2022 passage return and 1968 to 2022 search passed. Cross-edition lookup was repeated inside a project with Notes present. |

Instruments identified 17 potential main-thread delays during a 24-second project-tab sample. Five bursts around tab taps lasted approximately 95–120 ms. Of 1,977 sampled main-thread stacks, 1,098 included accessibility calls while XCTest was inspecting the UI. SwiftUI and layout work were also visible. The trace does not isolate a single application-level cause. No confirmed hitches were counted, but the trace only contained four frame lifetimes. Smoothness during normal manual use remains unverified. No speculative production changes were made based on this sample.

The older isolated UI remains in the Debug harness for Reader and Research checks. The QA app and its runner were removed from the phone after the tests. The everyday build 582 and pre-existing Note QA build 569 remained installed. The local result bundles are under /private/tmp/per-audit.gf9k/device.
