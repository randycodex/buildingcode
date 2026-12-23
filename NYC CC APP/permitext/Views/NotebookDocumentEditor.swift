import SwiftUI
import WebKit

/// Commands are delivered to the mounted editor, so inserting a source or image
/// retains the current selection instead of rebuilding the note's text fields.
@MainActor
final class NotebookDocumentEditorController: ObservableObject {
    @Published fileprivate(set) var isReady = false
    @Published fileprivate(set) var formatting = NotebookDocumentFormatting()
    @Published fileprivate(set) var layoutDiagnostics = ""
    @Published fileprivate(set) var inputDiagnostics = ""
    fileprivate weak var coordinator: NotebookDocumentEditor.Coordinator?

    func revealBlock(_ id: String) async -> Bool {
        guard let coordinator, isReady else { return false }
        return await coordinator.revealBlock(id)
    }

    // WKWebView may retain first responder while the document has no caret.
    // Ask the mounted editor directly, including for hardware keyboards.
    func permitsRemoteRefresh() async -> Bool {
        guard isReady, let mounted = coordinator, let view = mounted.webView else { return false }
        let script = """
        (() => {
            const active = document.activeElement;
            if (active?.isContentEditable) return globalThis.permitextIdleCaret?.() === true;
            return !!active && !active.isContentEditable &&
                !active.matches('input, textarea, select') &&
                !document.querySelector('[contenteditable="true"]:focus-within');
        })()
        """
        do {
            let permitted = try await view.evaluateJavaScript(script) as? Bool
            return permitted == true && isReady && coordinator === mounted && mounted.webView === view
        } catch { return false }
    }

    // Replacing every block maps the old caret to the document end. Release
    // only a dormant caret, immediately before applying a newer saved body.
    func releaseIdleCaretForUpdate() async -> Bool {
        guard isReady, let mounted = coordinator, let view = mounted.webView else { return false }
        let script = """
        (() => {
            const active = document.activeElement;
            if (!active || active.matches('input, textarea, select')) return false;
            if (!active.isContentEditable) return !document.querySelector('[contenteditable="true"]:focus-within');
            if (!globalThis.permitextIdleCaret?.()) return false;
            active.blur();
            return !document.querySelector('[contenteditable="true"]:focus-within');
        })()
        """
        do {
            let released = try await view.evaluateJavaScript(script) as? Bool
            return released == true && isReady && coordinator === mounted && mounted.webView === view
        } catch { return false }
    }

    @discardableResult
    func flush(finalizeEditing: Bool = false) async throws -> NotebookDocument {
        guard let coordinator else { throw NotebookDocumentEditorError.unavailable }
        return try await coordinator.snapshot(finalizeEditing: finalizeEditing)
    }

    func insertReference(_ reference: NotebookReferenceProps) async throws {
        guard let coordinator else { throw NotebookDocumentEditorError.unavailable }
        try await coordinator.performMutation(type: "reference", payload: ["reference": try Self.json(reference)])
    }

    func insertImage(_ block: NotebookBlock) async throws {
        guard block.type == "image" else { throw NotebookDocumentEditorError.invalidDocument }
        guard let coordinator else { throw NotebookDocumentEditorError.unavailable }
        try await coordinator.performMutation(type: "image", payload: ["block": try Self.json(block)])
    }

    fileprivate var referenceReturnPosition: [String: Any]?

    func focus() async throws {
        guard let coordinator else { throw NotebookDocumentEditorError.unavailable }
        _ = try await coordinator.command(type: "focus", payload: referenceReturnPosition.map { ["position": $0] } ?? [:])
        referenceReturnPosition = nil
    }

    func captureSelection() async throws {
        guard let coordinator else { throw NotebookDocumentEditorError.unavailable }
        _ = try await coordinator.command(type: "captureSelection")
    }

    func dismissKeyboard() async throws {
        guard let coordinator else { throw NotebookDocumentEditorError.unavailable }
        _ = try await coordinator.snapshot(finalizeEditing: true)
    }

    func toggleStyle(_ style: String) async throws {
        guard let coordinator else { throw NotebookDocumentEditorError.unavailable }
        try await coordinator.performMutation(type: "format", payload: ["style": style])
    }

    func setBlockType(_ type: String, level: Int = 2) async throws {
        guard let coordinator else { throw NotebookDocumentEditorError.unavailable }
        try await coordinator.performMutation(type: "blockType", payload: ["blockType": type, "level": level])
    }

    enum FormatCommand: String {
        case fontSize, highlightColor, textColor, lineSpacing, table
    }

    func applyFormat(_ command: FormatCommand, value: String) async throws {
        guard let coordinator else { throw NotebookDocumentEditorError.unavailable }
        try await coordinator.performMutation(type: command.rawValue, payload: ["value": value])
    }

    func insertFindingTemplate() async throws {
        guard let coordinator else { throw NotebookDocumentEditorError.unavailable }
        try await coordinator.performMutation(type: "findingTemplate", payload: [:])
    }

    func createLink(url: String, text: String? = nil) async throws {
        guard let coordinator else { throw NotebookDocumentEditorError.unavailable }
        try await coordinator.performMutation(type: "link", payload: ["url": url, "text": text ?? ""])
    }

    func undo() async throws {
        guard let coordinator else { throw NotebookDocumentEditorError.unavailable }
        try await coordinator.performMutation(type: "undo", payload: [:])
    }

    func redo() async throws {
        guard let coordinator else { throw NotebookDocumentEditorError.unavailable }
        try await coordinator.performMutation(type: "redo", payload: [:])
    }

    fileprivate static func json<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }
}

struct NotebookDocumentFormatting: Decodable, Equatable {
    var bold = false
    var italic = false
    var underline = false
    var strike = false
    var highlightColor = "default"
    var textColor = "default"
    var blockType = "paragraph"
    var selectedText = ""
    var linkURL = ""
    var canUndo = false
    var canRedo = false
    var tableActions: [NotebookTableAction] = []
}

struct NotebookTableAction: Decodable, Equatable, Identifiable {
    let label: String
    let value: String
    let disabled: Bool
    var id: String { value }
}

enum NotebookDocumentEditorError: LocalizedError {
    case unavailable, invalidDocument, assetUnavailable
    case commandFailed(String)
    var errorDescription: String? {
        switch self {
        case .unavailable: return "The note editor is still loading. Please try again."
        case .invalidDocument: return "The note could not be read safely. Your saved version has not been changed."
        case .assetUnavailable: return "This image is unavailable. Try again when connected."
        case let .commandFailed(message): return message
        }
    }
}

/// A locally packaged continuous rich document. The web editor handles selection,
/// typing and undo. The SwiftUI owner still owns saves, offline drafts and access.
struct NotebookDocumentEditor: UIViewRepresentable {
    @ScaledMetric(relativeTo: .body) private var bodyFontSize = 17.0
    @Binding var document: NotebookDocument
    let isReadOnly: Bool
    let sessionID: String
    let controller: NotebookDocumentEditorController
    var evidenceLinks: [NotebookEvidenceLink] = []
    var answerReferenceTitles: [String: String] = [:]
    var initialCollapsedReferenceIDs: () -> Set<String> = { [] }
    var onCollapsedReferenceIDsChange: (Set<String>) -> Void = { _ in }
    var onHeightChange: (CGFloat) -> Void = { _ in }
    var onOpenReference: (NotebookReferenceProps, _ hadEditorFocus: Bool) -> Void = { _, _ in }
    var onRequestInsertReference: () -> Void = {}
    var onRequestInsertImage: () -> Void = {}
    var onError: (String) -> Void = { _ in }
    var onProcessExit: () -> Void = {}
    var onReplacementConflict: (NotebookDocument, NotebookDocument) -> Void = { _, _ in }
    var resolveAsset: (String) async throws -> Data
    var uploadImage: ((Data, String, String) async throws -> String)? = nil

    static func preload() { NotebookDocumentWebView.preload() }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> WKWebView {
        let view = NotebookDocumentWebView.takePreloadedPage()
        view.configuration.userContentController.add(context.coordinator, name: "permitextNotebook")
        view.inputAssistantItem.leadingBarButtonGroups = []
        view.inputAssistantItem.trailingBarButtonGroups = []
        view.navigationDelegate = context.coordinator
        view.onWidthChange = { [weak coordinator = context.coordinator] width in coordinator?.updateWidth(width) }
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.bounces = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.accessibilityIdentifier = "native-notebook-document-editor"
        context.coordinator.attach(view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.update(self)
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.detach()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "permitextNotebook")
        view.navigationDelegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: NotebookDocumentEditor
        weak var webView: WKWebView?
        private weak var suspendedTableScrollPan: UIPanGestureRecognizer?
        private var mountedSession: String
        private var documentURL: URL?
        private var ready = false
        private var configuring = false
        private var detached = false
        private var revision = -1
        private var displayedDocument: NotebookDocument
        private var pendingReplacement: NotebookDocument?
        private var rejectedReplacement: NotebookDocument?
        private var availableWidth: CGFloat = 0
        private var appliedBodyFontSize: Double?
        private var nativeInputTrace: [[String: Any]] = []
        private var inputTracingEnabled: Bool {
#if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            return arguments.contains("--native-notebook-reference-fixture")
                && arguments.contains("--native-notebook-input-diagnostics")
#else
            return false
#endif
        }
        private var appliedReadOnly: Bool
        private var appliedEvidenceLinks: [NotebookEvidenceLink] = []
        private var appliedAnswerReferenceTitles: [String: String] = [:]
        private var tasks: [String: Task<Void, Never>] = [:]

        init(parent: NotebookDocumentEditor) {
            self.parent = parent
            mountedSession = parent.sessionID
            displayedDocument = parent.document
            appliedReadOnly = parent.isReadOnly
        }

        fileprivate func attach(_ view: NotebookDocumentWebView) {
            webView = view
            parent.controller.coordinator = self
            publishReadinessAfterViewUpdate()
            guard let url = NotebookDocumentWebView.shellURL else {
                report("The bundled note editor is missing. Reinstall this build before editing Notes.")
                return
            }
            documentURL = url
            LocalPerformanceRecorder.record(.notebookEditorLoadRequested)
            if view.didFinishPreloading {
                configure()
            } else {
                view.loadShellIfNeeded(from: url)
            }
        }

        func update(_ incoming: NotebookDocumentEditor) {
            guard !detached else { return }
            // The owner should key this view by note ID. Refuse a stale bridge if
            // SwiftUI reuses a UIView across accounts/projects/notes anyway.
            guard incoming.sessionID == mountedSession else {
                report("The note changed while its editor was open. Reopen the note to continue.")
                return
            }
            parent = incoming
            guard ready else { return }
            if incoming.evidenceLinks != appliedEvidenceLinks {
                appliedEvidenceLinks = incoming.evidenceLinks
                tasks["passageLinks"]?.cancel()
                tasks["passageLinks"] = Task { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    do { _ = try await command(type: "passageLinks", payload: ["evidenceLinks": Self.passageLinks(appliedEvidenceLinks)]) }
                    catch { if !Task.isCancelled { report(error.localizedDescription) } }
                }
            }
            if incoming.answerReferenceTitles != appliedAnswerReferenceTitles {
                appliedAnswerReferenceTitles = incoming.answerReferenceTitles
                tasks["answerTitles"]?.cancel()
                tasks["answerTitles"] = Task { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    do { _ = try await command(type: "answerTitles", payload: ["titles": appliedAnswerReferenceTitles]) }
                    catch { if !Task.isCancelled { report(error.localizedDescription) } }
                }
            }
            if incoming.bodyFontSize != appliedBodyFontSize {
                appliedBodyFontSize = incoming.bodyFontSize
                tasks["typography"]?.cancel()
                tasks["typography"] = Task { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    do { _ = try await command(type: "typography", payload: ["bodyFontSize": parent.bodyFontSize]) }
                    catch { if !Task.isCancelled { report(error.localizedDescription) } }
                }
            }
            if incoming.isReadOnly != appliedReadOnly {
                appliedReadOnly = incoming.isReadOnly
                if incoming.isReadOnly { setTableResizing(false) }
                tasks["access"]?.cancel()
                tasks["access"] = Task { [weak self] in
                    guard let self else { return }
                    do { _ = try await command(type: "readOnly", payload: ["readOnly": appliedReadOnly]) }
                    catch { if !Task.isCancelled { report(error.localizedDescription) } }
                }
            }
            // Most updates are echoes of changes sent by JS or save acks. Do
            // not replace them: replacement discards selection and undo history.
            if incoming.document != displayedDocument,
               incoming.document != rejectedReplacement, pendingReplacement == nil {
                let replacement = incoming.document
                let expectedRevision = revision
                pendingReplacement = replacement
                tasks["replace"] = Task { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    defer { if pendingReplacement == replacement { pendingReplacement = nil } }
                    do {
                        let result = try await command(type: "replace", payload: [
                            "document": try NotebookDocumentEditorController.json(replacement),
                            "expectedRevision": expectedRevision
                        ])
                        guard !Task.isCancelled else { return }
                        if (result as? [String: Any])?["replacementRejected"] as? Bool == true {
                            let retained = try decodedSnapshot(result)
                            let local = retained.revision >= revision ? retained.document : displayedDocument
                            // Reject this proposal once. Rendering the same
                            // incoming server binding again must not requeue an
                            // overwrite with a newly advanced revision.
                            rejectedReplacement = replacement
                            parent.onReplacementConflict(local, replacement)
                            _ = try acceptSnapshot(result)
                        } else {
                            let newerProposal = parent.document != replacement && parent.document != displayedDocument
                            _ = try acceptSnapshot(result, publish: !newerProposal)
                            if newerProposal {
                                pendingReplacement = nil
                                update(parent)
                            }
                        }
                    } catch { if !Task.isCancelled { report(error.localizedDescription) } }
                }
            }
        }

        func updateWidth(_ width: CGFloat) {
            guard width.isFinite, width > 0, width != availableWidth, !detached else { return }
            availableWidth = width
            guard ready else { return }
            tasks["width"]?.cancel()
            tasks["width"] = Task { [weak self] in
                guard let self, !Task.isCancelled else { return }
                do { _ = try await command(type: "layout", payload: ["availableWidth": availableWidth]) }
                catch { if !Task.isCancelled { report(error.localizedDescription) } }
            }
        }

        func detach() {
            setTableResizing(false)
            detached = true
            ready = false
            for task in tasks.values { task.cancel() }
            tasks.removeAll()
            if parent.controller.coordinator === self {
                parent.controller.coordinator = nil
                publishReadinessAfterViewUpdate()
            }
        }

        func snapshot(finalizeEditing: Bool = false) async throws -> NotebookDocument {
            guard ready, !detached else { throw NotebookDocumentEditorError.unavailable }
            return try acceptSnapshot(await command(type: "snapshot", payload: ["finalizeEditing": finalizeEditing]))
        }

        func performMutation(type: String, payload: [String: Any]) async throws {
            guard ready, !detached, !parent.isReadOnly else { throw NotebookDocumentEditorError.unavailable }
            _ = try acceptSnapshot(await command(type: type, payload: payload))
        }

        func command(type: String, payload: [String: Any] = [:]) async throws -> Any {
            guard let webView, !detached else { throw NotebookDocumentEditorError.unavailable }
            var input = payload
            input["type"] = type
            input["session"] = mountedSession
            let result = try await webView.callAsyncJavaScript(
                """
                try {
                    return await window.PermitextNativeNotebook.dispatch(command);
                } catch (error) {
                    return { commandError: error?.message || "The note editor could not complete this action." };
                }
                """,
                arguments: ["command": input], in: nil, contentWorld: .page
            )
            guard !detached, parent.sessionID == mountedSession else { throw CancellationError() }
            if let message = (result as? [String: Any])?["commandError"] as? String {
                throw NotebookDocumentEditorError.commandFailed(message)
            }
            return result ?? NSNull()
        }

        @discardableResult
        private func decodedSnapshot(_ value: Any) throws -> (revision: Int, document: NotebookDocument) {
            guard let message = value as? [String: Any], message["session"] as? String == mountedSession,
                  let number = message["revision"] as? Int,
                  let content = message["document"], JSONSerialization.isValidJSONObject(content) else {
                throw NotebookDocumentEditorError.invalidDocument
            }
            let decoded = try JSONDecoder().decode(NotebookDocument.self, from: JSONSerialization.data(withJSONObject: content))
            guard decoded.schema == "permitext-notebook-card", decoded.schemaVersion == 2,
                  decoded.format == "blocknote-json" else { throw NotebookDocumentEditorError.invalidDocument }
            return (number, decoded)
        }

        @discardableResult
        private func acceptSnapshot(_ value: Any, publish: Bool = true) throws -> NotebookDocument {
            let snapshot = try decodedSnapshot(value)
            let number = snapshot.revision
            let decoded = snapshot.document
            if inputTracingEnabled {
                let block = decoded.document.first
                let encoded = try? JSONEncoder().encode(block)
                nativeInputTrace.append(["milliseconds": Int(Date().timeIntervalSince1970 * 1000),
                    "revision": number, "previousRevision": revision, "accepted": number >= revision,
                    "publish": publish, "firstBlock": encoded.flatMap { String(data: $0, encoding: .utf8) } ?? ""])
                if nativeInputTrace.count > 40 { nativeInputTrace.removeFirst() }
            }
            guard number >= revision else { return displayedDocument }
            revision = number
            displayedDocument = decoded
            acceptFormatting((value as? [String: Any])?["formatting"])
            if publish && parent.document != decoded { parent.document = decoded }
            return decoded
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !detached, message.frameInfo.isMainFrame,
                  let body = message.body as? [String: Any], body["version"] as? Int == 1,
                  let type = body["type"] as? String else { return }
            if type == "loaded" { configure(); return }
            guard body["session"] as? String == mountedSession else { return }
            switch type {
            case "change":
                do { _ = try acceptSnapshot(body) } catch { report(error.localizedDescription) }
            case "height":
                if let height = body["height"] as? Double, height.isFinite, height > 0 {
                    parent.onHeightChange(CGFloat(min(height, 10_000_000)))
                }
            case "inputDiagnostics":
                guard inputTracingEnabled, let trace = body["trace"] as? [[String: Any]] else { break }
                let combined: [String: Any] = ["bridge": Array(trace.suffix(100)), "native": nativeInputTrace]
                if let data = try? JSONSerialization.data(withJSONObject: combined, options: [.sortedKeys]),
                   let text = String(data: data, encoding: .utf8) {
                    parent.controller.inputDiagnostics = text
                }
            case "diagnostics":
                guard ProcessInfo.processInfo.arguments.contains("--native-notebook-layout-diagnostics"),
                      var diagnostics = body["diagnostics"] as? [String: Any], let webView else { break }
                diagnostics["nativeBoundsWidth"] = webView.bounds.width
                diagnostics["nativeFrameWidth"] = webView.frame.width
                diagnostics["nativeScrollWidth"] = webView.scrollView.bounds.width
                diagnostics["nativeContentWidth"] = webView.scrollView.contentSize.width
                diagnostics["nativeAvailableWidth"] = availableWidth
                if let data = try? JSONSerialization.data(withJSONObject: diagnostics, options: [.sortedKeys]),
                   let text = String(data: data, encoding: .utf8), text != parent.controller.layoutDiagnostics {
                    parent.controller.layoutDiagnostics = text
                }
            case "caret": revealCaret(body)
            case "tableResize": setTableResizing(body["active"] as? Bool == true)
            case "formatting": acceptFormatting(body["formatting"])
            case "collapsedReferences":
                if let ids = body["ids"] as? [String] {
                    parent.onCollapsedReferenceIDsChange(Set(ids))
                }
            case "reference":
                if let object = body["reference"], JSONSerialization.isValidJSONObject(object),
                   let data = try? JSONSerialization.data(withJSONObject: object),
                   let reference = try? JSONDecoder().decode(NotebookReferenceProps.self, from: data) {
                    parent.controller.referenceReturnPosition = body["position"] as? [String: Any]
                    parent.onOpenReference(reference, body["hadEditorFocus"] as? Bool == true)
                }
            case "insert":
                guard !parent.isReadOnly else { return }
                if body["kind"] as? String == "image" { parent.onRequestInsertImage() }
                else { parent.onRequestInsertReference() }
            case "asset", "upload": resolveImage(type: type, message: body)
            case "error": report(body["message"] as? String ?? "The note editor could not complete this action.")
            default: break
            }
        }

        private func acceptFormatting(_ value: Any?) {
            guard let value, JSONSerialization.isValidJSONObject(value),
                  let data = try? JSONSerialization.data(withJSONObject: value),
                  let formatting = try? JSONDecoder().decode(NotebookDocumentFormatting.self, from: data),
                  formatting != parent.controller.formatting else { return }
            parent.controller.formatting = formatting
        }

        private func configure() {
            guard !configuring, !ready, !detached else { return }
            LocalPerformanceRecorder.record(.notebookEditorShellLoaded)
            configuring = true
            tasks["configure"] = Task { [weak self] in
                guard let self else { return }
                do {
                    let initial = parent.document
                    let initialWidth = availableWidth
                    let initialEvidenceLinks = parent.evidenceLinks
                    let initialAnswerTitles = parent.answerReferenceTitles
                    let response = try await command(type: "configure", payload: [
                        "document": try NotebookDocumentEditorController.json(initial), "readOnly": parent.isReadOnly,
                        "evidenceLinks": Self.passageLinks(initialEvidenceLinks),
                        "answerTitles": initialAnswerTitles,
                        "collapsedReferenceIDs": parent.initialCollapsedReferenceIDs().sorted(),
                        "bodyFontSize": parent.bodyFontSize, "availableWidth": initialWidth,
                        "referenceColors": CodeSectionThemeProfile.notebookReferenceProfiles.mapValues {
                            ["light": $0.lightAccentHex, "dark": $0.darkAccentHex]
                        },
                        "diagnostics": ProcessInfo.processInfo.arguments.contains("--native-notebook-layout-diagnostics"),
                        "inputDiagnostics": inputTracingEnabled, "syntheticFixture": inputTracingEnabled
                    ])
                    guard !Task.isCancelled else { return }
                    LocalPerformanceRecorder.record(.notebookEditorDocumentMounted)
                    // Mounting can normalize old block IDs. Accept only if the
                    // owner did not receive a fresher server/draft while loading.
                    _ = try acceptSnapshot(response, publish: parent.document == initial)
                    appliedEvidenceLinks = initialEvidenceLinks
                    appliedAnswerReferenceTitles = initialAnswerTitles
                    ready = true
                    // Layout may have resolved while the JS editor mounted.
                    // Apply the latest bounds even if its initial width was zero.
                    if availableWidth != initialWidth {
                        _ = try await command(type: "layout", payload: ["availableWidth": availableWidth])
                    }
                    configuring = false
                    publishReadinessAfterViewUpdate()
                    update(parent)
                } catch {
                    configuring = false
                    if !Task.isCancelled { report(error.localizedDescription) }
                }
            }
        }

        private static func passageLinks(_ links: [NotebookEvidenceLink]) -> [[String: Any]] {
            links.map { link in
                ["id": link.id, "passages": link.passages.map { ["exact": $0.exact] }]
            }
        }

        private func resolveImage(type: String, message: [String: Any]) {
            guard let requestID = message["requestID"] as? String else { return }
            let key = "asset:\(requestID)"
            guard tasks[key] == nil else { return }
            tasks[key] = Task { [weak self] in
                guard let self else { return }
                defer { tasks.removeValue(forKey: key) }
                var reply: [String: Any] = ["requestID": requestID]
                do {
                    if type == "asset", let url = message["url"] as? String {
                        let data = try await parent.resolveAsset(url)
                        guard data.count <= 16 * 1024 * 1024, let mime = Self.imageMIMEType(data) else { throw NotebookDocumentEditorError.assetUnavailable }
                        reply["value"] = "data:\(mime);base64,\(data.base64EncodedString())"
                    } else if type == "upload", !parent.isReadOnly, let upload = parent.uploadImage,
                              let encoded = message["base64"] as? String, encoded.utf8.count <= 12 * 1024 * 1024,
                              let data = Data(base64Encoded: encoded), data.count <= 8 * 1024 * 1024,
                              let mime = Self.imageMIMEType(data) {
                        reply["value"] = try await upload(data, message["name"] as? String ?? "Notebook image", mime)
                    } else {
                        throw NotebookDocumentEditorError.assetUnavailable
                    }
                } catch { reply["error"] = error.localizedDescription }
                guard !Task.isCancelled, !detached else { return }
                do { _ = try await command(type: "assetReply", payload: reply) }
                catch { if !Task.isCancelled { report(error.localizedDescription) } }
            }
        }

        private static func imageMIMEType(_ data: Data) -> String? {
            let bytes = Array(data.prefix(12))
            if bytes.starts(with: [0x89, 0x50, 0x4e, 0x47]) { return "image/png" }
            if bytes.starts(with: [0xff, 0xd8, 0xff]) { return "image/jpeg" }
            if bytes.starts(with: [0x47, 0x49, 0x46, 0x38]) { return "image/gif" }
            if bytes.count >= 12, String(bytes: bytes[0..<4], encoding: .ascii) == "RIFF",
               String(bytes: bytes[8..<12], encoding: .ascii) == "WEBP" { return "image/webp" }
            return nil
        }

        private var noteScrollView: UIScrollView? {
            var ancestor = webView?.superview
            while let view = ancestor {
                if let scroll = view as? UIScrollView, scroll.isScrollEnabled { return scroll }
                ancestor = view.superview
            }
            return nil
        }

        private func setTableResizing(_ active: Bool) {
            if active {
                guard suspendedTableScrollPan == nil, let pan = noteScrollView?.panGestureRecognizer, pan.isEnabled else { return }
                // WebKit reports touch coordinates relative to its moving frame. Give the handle the full drag.
                suspendedTableScrollPan = pan
                pan.isEnabled = false
            } else {
                suspendedTableScrollPan?.isEnabled = true
                suspendedTableScrollPan = nil
            }
        }

        // A Reader append should reveal the first inserted passage without
        // changing the caret, focusing the editor or opening the keyboard.
        func revealBlock(_ id: String) async -> Bool {
            guard let webView else { return false }
            for _ in 0..<10 {
                guard !Task.isCancelled, !detached, let scroll = noteScrollView,
                      !scroll.isTracking, !scroll.isDragging, !scroll.isDecelerating else { return false }
                let result = try? await webView.callAsyncJavaScript(
                    """
                    const block = document.querySelector('[data-id="' + CSS.escape(blockID) + '"]');
                    return block?.getBoundingClientRect().top ?? null;
                    """,
                    arguments: ["blockID": id], in: nil, contentWorld: .page)
                guard !Task.isCancelled, !detached else { return false }
                if let top = result as? Double, top.isFinite, top >= 0, top < webView.bounds.height {
                    let origin = webView.convert(CGPoint(x: 0, y: top), to: scroll)
                    let inset = scroll.adjustedContentInset
                    let end = scroll.contentSize.height - scroll.bounds.height + inset.bottom
                    let offset = max(-inset.top, min(origin.y - inset.top - 16, end))
                    scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: offset), animated: false)
                    return true
                }
                // WebKit measures the page before SwiftUI applies its new height.
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return false }
            }
            return false
        }

        private func revealCaret(_ message: [String: Any]) {
            guard suspendedTableScrollPan == nil, let webView, let scroll = noteScrollView,
                  let x = message["x"] as? Double, let y = message["y"] as? Double,
                  let height = message["height"] as? Double, x.isFinite, y.isFinite, height.isFinite else { return }
            let caret = CGRect(x: x, y: y, width: 2, height: max(height, 22)).insetBy(dx: 0, dy: -24)
            scroll.scrollRectToVisible(webView.convert(caret, to: scroll), animated: false)
        }

        private func publishReadinessAfterViewUpdate() {
            let controller = parent.controller
            DispatchQueue.main.async { [weak controller] in
                guard let controller else { return }
                // Read the live mount, not the coordinator that queued this
                // callback: teardown may be followed by attachment in one render.
                let active = controller.coordinator
                let isReady = active?.ready == true && active?.configuring == false && active?.detached == false
                if controller.isReady != isReady { controller.isReady = isReady }
            }
        }

        private func report(_ message: String) {
            guard !detached else { return }
            // Missing-bundle and session-mismatch failures originate inside
            // make/updateUIView. Deliver their @State callback after rendering.
            DispatchQueue.main.async { [weak self] in
                guard let self, !detached, parent.controller.coordinator === self else { return }
                parent.onError(message)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { report(error.localizedDescription) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { report(error.localizedDescription) }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // If the shell posted its loaded message during preloading, no
            // coordinator was attached yet to receive it.
            configure()
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard !detached, self.webView === webView, parent.controller.coordinator === self else { return }
            // Retire the failed bridge before mounting a replacement. Ignore a
            // late callback from a note that has since been closed or replaced.
            let recover = parent.onProcessExit
            detach()
            recover()
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
            if url.isFileURL, url.standardizedFileURL == documentURL?.standardizedFileURL { decisionHandler(.allow); return }
            decisionHandler(.cancel)
            if navigationAction.navigationType == .linkActivated,
               ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                UIApplication.shared.open(url)
            }
        }
    }
}

/// WebKit forwards its focused content's accessory request through WKWebView's
/// public UIResponder property. Notes supplies one native formatting toolbar,
/// so the browser's previous/next/Done form accessory is redundant.
private final class NotebookDocumentWebView: WKWebView, WKNavigationDelegate {
    static let shellURL = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "NotebookEditor")
    private static let dataStore = WKWebsiteDataStore.nonPersistent()
    private static var preloadedPage: NotebookDocumentWebView?
    private static var preloadExpiry: Task<Void, Never>?

    private var didRequestShell = false
    private var preloadFailed = false
    private(set) var didFinishPreloading = false

    private static func makePage() -> NotebookDocumentWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        // A saved body can keep its caret indefinitely. Defer while typing,
        // composing, dragging, or selecting, including with a hardware keyboard.
        let idleCaretScript = """
        (() => {
            let last = performance.now(), composing = false, dragging = false;
            for (const name of ["focusin","selectionchange","keydown","beforeinput","input","pointerdown",
                                "pointerup","pointercancel","compositionstart","compositionend","focusout"]) {
                document.addEventListener(name, () => {
                    last = performance.now();
                    if (name === "compositionstart") composing = true;
                    if (name === "compositionend" || name === "focusout") composing = false;
                    if (name === "pointerdown") dragging = true;
                    if (["pointerup","pointercancel","focusout"].includes(name)) dragging = false;
                }, true);
            }
            globalThis.permitextIdleCaret = () => !composing && !dragging &&
                performance.now() - last >= 10000 && document.getSelection()?.isCollapsed === true;
        })()
        """
        configuration.userContentController.addUserScript(WKUserScript(
            source: idleCaretScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        return NotebookDocumentWebView(frame: .zero, configuration: configuration)
    }

    static func preload() {
        guard preloadedPage == nil, let shellURL else { return }
        let view = makePage()
        // Load only the bundled shell. Each mounted note gets its own page
        // and bridge session, and a used page never returns to this slot.
        view.navigationDelegate = view
        preloadedPage = view
        view.loadShellIfNeeded(from: shellURL)
        preloadExpiry = Task {
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            preloadedPage?.stopLoading()
            preloadedPage = nil
            preloadExpiry = nil
        }
    }

    static func takePreloadedPage() -> NotebookDocumentWebView {
        defer {
            preloadedPage = nil
            preloadExpiry?.cancel()
            preloadExpiry = nil
        }
        guard let preloadedPage, !preloadedPage.preloadFailed else { return makePage() }
        return preloadedPage
    }

    func loadShellIfNeeded(from url: URL) {
        guard !didRequestShell else { return }
        didRequestShell = true
        loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { didFinishPreloading = true }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { preloadFailed = true }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { preloadFailed = true }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { preloadFailed = true }

    override var inputAccessoryView: UIView? { nil }
    var onWidthChange: ((CGFloat) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onWidthChange?(bounds.width)
    }
}
