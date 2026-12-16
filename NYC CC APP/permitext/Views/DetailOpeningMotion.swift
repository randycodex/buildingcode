import SwiftUI
import UIKit
import WebKit

@MainActor
enum DetailOpeningMotion {
    static let duration = 0.28
    static let arrival = Animation.timingCurve(0.22, 0.8, 0.32, 1, duration: duration)

    // Keep a consistent travel distance on phones and wider iPad windows.
    static func travel(for width: CGFloat) -> CGFloat { min(48, width * 0.12) }

    static var animation: Animation { .easeInOut(duration: duration) }

    static func open(_ update: () -> Void) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction, update)
    }

    static func prepare(_ view: UIView, distance: CGFloat, reduceMotion: Bool) {
        view.alpha = 0
        view.transform = reduceMotion ? .identity : CGAffineTransform(translationX: distance, y: 0)
    }

    static func reveal(_ view: UIView, completion: @escaping () -> Void) {
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            view.transform = .identity
            view.alpha = 1
        } completion: { _ in completion() }
    }

    static func applyBackProgress(_ progress: CGFloat, to view: UIView, width: CGFloat, reduceMotion: Bool) {
        view.transform = reduceMotion ? .identity : CGAffineTransform(translationX: width * progress, y: 0)
        view.alpha = 1 - progress
    }

    static func roundSlidingView(_ view: UIView) {
        view.clipsToBounds = true
        view.layer.cornerCurve = .continuous
        view.layer.cornerRadius = min(52, view.bounds.width * 0.13)
    }
}

/// Animates a newly opened destination independently of SwiftUI's stack
/// update. The stack still owns the route, toolbar, and Back behavior.
struct DetailNavigationOpening: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        private var didReveal = false

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            revealIfReady()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            revealIfReady()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            revealIfReady()
        }

        private func revealIfReady() {
            guard !didReveal, let navigationController,
                  let destination = navigationController.topViewController,
                  let destinationView = destination.viewIfLoaded, destinationView.bounds.width > 0,
                  view.isDescendant(of: destinationView) else { return }
            didReveal = true

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = DetailOpeningMotion.duration
            var effects = [fade]
            if !UIAccessibility.isReduceMotionEnabled {
                let move = CABasicAnimation(keyPath: "transform.translation.x")
                move.fromValue = DetailOpeningMotion.travel(for: destinationView.bounds.width)
                move.toValue = 0
                move.isAdditive = true
                move.duration = DetailOpeningMotion.duration
                effects.append(move)
            }
            let opening = CAAnimationGroup()
            opening.animations = effects
            opening.duration = DetailOpeningMotion.duration
            opening.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.8, 0.32, 1)
            destinationView.layer.add(opening, forKey: "detailOpening")
        }
    }
}

/// Adds the same swipe direction as the passage preview to a pushed detail.
struct DetailBackSwipe: UIViewControllerRepresentable {
    var isEnabled = true
    var usesSlideFade = false
    var prepareToClose: (() async -> Bool)? = nil
    var onBack: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.isEnabled = isEnabled
        controller.usesCustomBack = onBack != nil
        controller.onBack = onBack ?? { dismiss() }
        controller.configureSlideFade(usesSlideFade, reduceMotion: reduceMotion,
                                      prepareToClose: prepareToClose, onClosed: onBack)
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.detach()
    }

    final class Controller: UIViewController {
        var isEnabled = true
        var usesCustomBack = false
        var onBack: (() -> Void)?
        private weak var destination: UIViewController?
        private var reduceMotion = false
        private var prepareToClose: (() async -> Bool)?
        private var onClosed: (() -> Void)?
        private var slidePop: DetailSlidePop?
        private var hasAppeared = false
        private var disabledNativeGestures: [UIGestureRecognizer] = []
        private lazy var backSwipe = DetailBackPan(
            canBegin: { [weak self] in self?.canGoBack == true },
            onPan: { [weak self] in self?.handleSwipe($0) }
        )

        func configureSlideFade(_ enabled: Bool, reduceMotion: Bool, prepareToClose: (() async -> Bool)?,
                                onClosed: (() -> Void)?) {
            backSwipe.ownsNavigationGesture = enabled
            self.reduceMotion = reduceMotion
            self.prepareToClose = prepareToClose
            self.onClosed = onClosed
            updateNativeGestures()
        }

        private func handleSwipe(_ pan: DetailBackPan) {
            guard backSwipe.ownsNavigationGesture else {
                if pan.state == .ended, pan.shouldComplete, canGoBack { onBack?() }
                return
            }

            switch pan.state {
            case .began:
                guard canGoBack, let navigationController else { return }
                let pop = DetailSlidePop(reduceMotion: reduceMotion, onClosed: onClosed)
                slidePop = pop
                pop.begin(in: navigationController)
                pop.update(pan.progress)
            case .changed:
                slidePop?.update(pan.progress)
            case .ended:
                guard let pop = slidePop else { return }
                guard pan.shouldComplete else { pop.cancel(); return }
                if let prepareToClose {
                    Task { @MainActor in
                        if await prepareToClose() { pop.finish() } else { pop.cancel() }
                    }
                } else {
                    pop.finish()
                }
            case .cancelled, .failed:
                slidePop?.cancel()
            default:
                break
            }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            attachIfReady()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            hasAppeared = true
            attachIfReady()
            updateNativeGestures()
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            hasAppeared = false
            restoreNativeGestures()
        }

        private var canGoBack: Bool {
            guard isEnabled, slidePop?.isActive != true, let navigationController, let destination,
                  navigationController.topViewController === destination,
                  navigationController.viewControllers.count > 1,
                  navigationController.transitionCoordinator == nil,
                  let content = destination.viewIfLoaded, content.window != nil,
                  usesCustomBack || !destination.navigationItem.hidesBackButton else { return false }
            if let selectedTab = navigationController.tabBarController?.selectedViewController {
                return content.isDescendant(of: selectedTab.view)
            }
            return true
        }

        private func attachIfReady() {
            guard let navigationController, let destination = navigationController.topViewController,
                  let content = destination.viewIfLoaded, view.isDescendant(of: content) else { return }
            let container = navigationController.tabBarController?.view ?? navigationController.view
            guard backSwipe.view !== container else { return }
            detach()
            self.destination = destination
            backSwipe.content = content
            backSwipe.navigation = navigationController
            container?.addGestureRecognizer(backSwipe)
        }

        func detach() {
            restoreNativeGestures()
            backSwipe.view?.removeGestureRecognizer(backSwipe)
            backSwipe.content = nil
            backSwipe.navigation = nil
            destination = nil
        }

        private func updateNativeGestures() {
            guard hasAppeared, backSwipe.ownsNavigationGesture else {
                restoreNativeGestures()
                return
            }
            guard let navigationController, navigationController.topViewController === destination else { return }
            // The system's edge pan can begin before a standard pan reaches its
            // threshold. Use one recognizer for both edge and in-content swipes.
            disableNativeGesture(navigationController.interactivePopGestureRecognizer)
            if #available(iOS 26.0, *) {
                disableNativeGesture(navigationController.interactiveContentPopGestureRecognizer)
            }
        }

        private func disableNativeGesture(_ gesture: UIGestureRecognizer?) {
            guard let gesture, gesture.isEnabled else { return }
            if !disabledNativeGestures.contains(where: { $0 === gesture }) {
                disabledNativeGestures.append(gesture)
            }
            gesture.isEnabled = false
        }

        private func restoreNativeGestures() {
            for gesture in disabledNativeGestures { gesture.isEnabled = true }
            disabledNativeGestures.removeAll()
        }
    }
}

/// Drives the native pop so the previous screen stays visible and retains its state.
private final class DetailSlidePop: NSObject, UINavigationControllerDelegate, UIViewControllerAnimatedTransitioning {
    private weak var navigation: UINavigationController?
    private var previousDelegate: UINavigationControllerDelegate?
    private var outgoing: UIViewController?
    private let progress = UIPercentDrivenInteractiveTransition()
    private let reduceMotion: Bool
    private let onClosed: (() -> Void)?
    private(set) var isActive = false

    init(reduceMotion: Bool, onClosed: (() -> Void)?) {
        self.reduceMotion = reduceMotion
        self.onClosed = onClosed
        super.init()
        progress.completionCurve = .easeOut
    }

    func begin(in navigation: UINavigationController) {
        self.navigation = navigation
        outgoing = navigation.topViewController
        previousDelegate = navigation.delegate
        navigation.delegate = self
        isActive = true
        if navigation.popViewController(animated: true) == nil { restoreDelegate() }
    }

    func update(_ fraction: CGFloat) {
        if isActive { progress.update(fraction) }
    }

    func finish() { if isActive { progress.finish() } }
    func cancel() { if isActive { progress.cancel() } }

    private func restoreDelegate() {
        if let navigation, navigation.delegate === self { navigation.delegate = previousDelegate }
        previousDelegate = nil
        outgoing = nil
        isActive = false
    }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || previousDelegate?.responds(to: selector) == true
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        previousDelegate?.responds(to: selector) == true ? previousDelegate : super.forwardingTarget(for: selector)
    }

    func navigationController(_ navigationController: UINavigationController,
                              animationControllerFor operation: UINavigationController.Operation,
                              from fromVC: UIViewController, to toVC: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        if operation == .pop, fromVC === outgoing { return self }
        return previousDelegate?.navigationController?(navigationController, animationControllerFor: operation,
                                                        from: fromVC, to: toVC)
    }

    func navigationController(_ navigationController: UINavigationController,
                              interactionControllerFor animationController: UIViewControllerAnimatedTransitioning) -> UIViewControllerInteractiveTransitioning? {
        if animationController === self { return progress }
        return previousDelegate?.navigationController?(navigationController, interactionControllerFor: animationController)
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        DetailOpeningMotion.duration
    }

    func animateTransition(using context: UIViewControllerContextTransitioning) {
        guard let from = context.view(forKey: .from), let to = context.view(forKey: .to),
              let destination = context.viewController(forKey: .to) else {
            context.completeTransition(false)
            restoreDelegate()
            return
        }

        let container = context.containerView
        let originalAlpha = from.alpha
        let preview = from.snapshotView(afterScreenUpdates: false)
        to.frame = context.finalFrame(for: destination)
        if from.superview === container {
            container.insertSubview(to, belowSubview: from)
        } else {
            container.insertSubview(to, at: 0)
        }
        if let preview {
            // Leave the hosting view's geometry in place so a cancelled swipe
            // preserves the positions of its controls and accessibility elements.
            preview.frame = container.convert(from.bounds, from: from)
            preview.isAccessibilityElement = false
            preview.isUserInteractionEnabled = false
            if !reduceMotion { DetailOpeningMotion.roundSlidingView(preview) }
            container.addSubview(preview)
            from.alpha = 0
        }
        UIView.animate(withDuration: DetailOpeningMotion.duration, delay: 0, options: [.curveLinear]) {
            DetailOpeningMotion.applyBackProgress(1, to: preview ?? from, width: container.bounds.width,
                                                  reduceMotion: self.reduceMotion || preview == nil)
        } completion: { _ in
            let finished = !context.transitionWasCancelled
            if finished { context.completeTransition(true) }
            UIView.performWithoutAnimation {
                from.alpha = originalAlpha
                preview?.removeFromSuperview()
            }
            if !finished {
                to.removeFromSuperview()
                context.completeTransition(false)
            }
            DispatchQueue.main.async {
                self.restoreDelegate()
                if finished { self.onClosed?() }
            }
        }
    }
}

private final class DetailBackPan: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    weak var content: UIView?
    weak var navigation: UINavigationController?
    var ownsNavigationGesture = false
    private let canBegin: () -> Bool
    private let onPan: (DetailBackPan) -> Void

    init(canBegin: @escaping () -> Bool, onPan: @escaping (DetailBackPan) -> Void) {
        self.canBegin = canBegin
        self.onPan = onPan
        super.init(target: nil, action: nil)
        maximumNumberOfTouches = 1
        delegate = self
        addTarget(self, action: #selector(handlePan))
    }

    var distance: CGFloat {
        guard let content else { return 0 }
        return min(content.bounds.width, max(0, translation(in: content).x))
    }

    var shouldComplete: Bool {
        guard let content, content.bounds.width > 0 else { return false }
        return distance > min(content.bounds.width * 0.3, 96) || (distance > 24 && velocity(in: content).x > 500)
    }

    var progress: CGFloat {
        guard let content, content.bounds.width > 0 else { return 0 }
        return distance / content.bounds.width
    }

    @objc private func handlePan() { onPan(self) }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let content, canBegin() else { return false }
        let velocity = velocity(in: content)
        return velocity.x > abs(velocity.y) * 1.25
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let content, canBegin() else { return false }
        let location = touch.location(in: content)
        guard content.bounds.insetBy(dx: -CodeScreenMetrics.floatingTabNavigationInset, dy: 0).contains(location) else { return false }

        let isEdgeSwipe = location.x <= 24
        var ancestor = touch.view
        while let current = ancestor, current !== view {
            if current is UITabBar { return false }
            if !isEdgeSwipe {
                // Leave sideways scrolling in tables and web content to the reader.
                if current is WKWebView { return false }
                if let scroll = current as? UIScrollView, scroll.isScrollEnabled,
                   scroll.alwaysBounceHorizontal || scroll.contentSize.width > scroll.bounds.width + 1 {
                    return false
                }
            }
            ancestor = current.superview
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        if let preview = other as? DetailBackPan, navigation != nil, preview.navigation == nil {
            return true
        }
        return !ownsNavigationGesture && isNativeBackGesture(other)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        (ownsNavigationGesture && isNativeBackGesture(other)) || (other is UIPanGestureRecognizer && other.view is UIScrollView)
    }

    private func isNativeBackGesture(_ other: UIGestureRecognizer) -> Bool {
        guard let navigation else { return false }
        if other === navigation.interactivePopGestureRecognizer { return true }
        if #available(iOS 26.0, *) { return other === navigation.interactiveContentPopGestureRecognizer }
        return false
    }
}

/// Mount the reader at its final viewport size while its passage is positioned.
struct ReaderDetailPresentation<Content: View>: View {
    let opening: EvidenceReaderOpening?
    var definitionCard: ReaderDefinitionCardState? = nil
    let onBack: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.tabNavigationHorizontalInset) private var tabViewportInset

    var body: some View {
        if let opening {
            PositionedReaderDetailHost(reduceMotion: reduceMotion, colorScheme: colorScheme,
                                       opening: opening, onBack: onBack) {
                content().environment(\.tabNavigationHorizontalInset, 0)
            }
                .equatable()
                .id(opening.id)
                .ignoresSafeArea(.container)
                .padding(.horizontal, -tabViewportInset)
                .allowsHitTesting(opening.isReady)
                .accessibilityHidden(!opening.isReady || definitionCard?.isPresented == true)
        }
    }
}

struct ReaderDetailScreen<Content: View, Title: View, Actions: View>: View {
    let backLabel: String
    let backIdentifier: String
    var background = CodeAppBackdrop.color
    let opening: EvidenceReaderOpening
    let onBack: () -> Void
    @ViewBuilder let content: () -> Content
    @ViewBuilder let title: () -> Title
    @ViewBuilder let actions: () -> Actions
    @State private var toolbarBounds: ClosedRange<CGFloat>?

    var body: some View {
        GeometryReader { viewport in
            if let toolbarBounds {
                let topInset = max(0, toolbarBounds.upperBound - viewport.frame(in: .global).minY)
                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .contentMargins(.top, topInset, for: .scrollContent)
                    .environment(\.readerDetailToolbarBounds, toolbarBounds)
            }
        }
        .codeTransparentBottomScrollEdge()
        .codePinnedTopBar {
            toolbar.onGeometryChange(for: ClosedRange<CGFloat>.self) { geometry in
                let frame = geometry.frame(in: .global)
                return frame.minY...frame.maxY
            } action: { bounds in
                toolbarBounds = bounds
            }
        }
        .background { background.ignoresSafeArea() }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, goBack)
    }

    private var toolbar: some View {
        HStack(alignment: .top, spacing: CodeScreenMetrics.controlSpacing) {
            Button(action: goBack) {
                ToolbarActionIcon(systemImage: "chevron.left")
                    .foregroundStyle(Color.appChrome)
            }
            .buttonStyle(.plain)
            .codeLiquidGlassCircle()
            .accessibilityLabel(backLabel)
            .accessibilityIdentifier(backIdentifier)
            title().frame(maxWidth: .infinity, minHeight: CodeScreenMetrics.toolbarButtonSize)
            actions()
                .frame(width: CodeScreenMetrics.toolbarButtonSize)
        }
        .padding(.horizontal, CodeScreenMetrics.bottomControlHorizontalPadding)
        .padding(.top, CodeScreenMetrics.fullScreenToolbarTopPadding)
        .padding(.bottom, CodeScreenMetrics.contentSpacingBelowTitle)
    }

    private func goBack() {
        if let dismiss = opening.dismiss {
            dismiss()
        } else {
            onBack()
        }
    }
}

private struct ReaderDetailToolbarBoundsKey: EnvironmentKey {
    static let defaultValue: ClosedRange<CGFloat>? = nil
}

extension EnvironmentValues {
    var readerDetailToolbarBounds: ClosedRange<CGFloat>? {
        get { self[ReaderDetailToolbarBoundsKey.self] }
        set { self[ReaderDetailToolbarBoundsKey.self] = newValue }
    }

    var evidenceDetailScrollPadding: CGFloat {
        guard #available(iOS 26.0, *), let bounds = readerDetailToolbarBounds else { return 0 }
        return bounds.upperBound - bounds.lowerBound
    }
}

private struct PositionedReaderDetailHost<Content: View>: UIViewControllerRepresentable, Equatable {
    let reduceMotion: Bool
    let colorScheme: ColorScheme
    let opening: EvidenceReaderOpening
    let onBack: () -> Void
    @ViewBuilder let content: () -> Content

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.opening.id == rhs.opening.id && lhs.reduceMotion == rhs.reduceMotion && lhs.colorScheme == rhs.colorScheme
    }

    func makeUIViewController(context: Context) -> Controller {
        Controller(content: content(), reduceMotion: reduceMotion, opening: opening, onBack: onBack)
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.host.rootView = content()
        controller.reduceMotion = reduceMotion
        controller.onBack = onBack
    }

    final class Controller: UIViewController {
        let host: UIHostingController<Content>
        var reduceMotion: Bool
        var onBack: () -> Void
        private let opening: EvidenceReaderOpening
        private var didStartOpening = false
        private var didFinishOpening = false
        private var isClosing = false

        init(content: Content, reduceMotion: Bool, opening: EvidenceReaderOpening, onBack: @escaping () -> Void) {
            host = UIHostingController(rootView: content)
            self.reduceMotion = reduceMotion
            self.opening = opening
            self.onBack = onBack
            super.init(nibName: nil, bundle: nil)
            opening.onReady = { [weak self] in
                // Let SwiftUI commit the positioned text before animating its hosting view.
                DispatchQueue.main.async { [weak self] in self?.beginOpeningIfReady() }
            }
            opening.dismiss = { [weak self] in self?.close() }
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            view.clipsToBounds = true
            addChild(host)
            host.view.backgroundColor = .clear
            host.view.layer.opacity = 0
            host.view.frame = view.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(host.view)
            host.didMove(toParent: self)

            let backSwipe = DetailBackPan(canBegin: { [weak self] in
                guard let self else { return false }
                return didFinishOpening && !isClosing && !hasPushedDestination(in: host)
            }, onPan: { [weak self] in self?.swipedBack($0) })
            backSwipe.content = view
            view.addGestureRecognizer(backSwipe)
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            beginOpeningIfReady()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            beginOpeningIfReady()
        }

        private func beginOpeningIfReady() {
            guard opening.isReady, !didStartOpening, view.window != nil, view.bounds.width > 0,
                  view.bounds.height > 0, let detail = host.viewIfLoaded else { return }
            didStartOpening = true
            detail.layoutIfNeeded()
            UIView.performWithoutAnimation {
                detail.layer.opacity = 1
                DetailOpeningMotion.prepare(detail, distance: DetailOpeningMotion.travel(for: view.bounds.width), reduceMotion: reduceMotion)
            }
            LocalPerformanceRecorder.record(opening.started)
            DetailOpeningMotion.reveal(detail) { [weak self, opening] in
                self?.didFinishOpening = true
                LocalPerformanceRecorder.record(opening.settled)
            }
            if opening.revealsPositioningPreview {
                DispatchQueue.main.async { [opening] in opening.animationStarted() }
            }
        }

        private func hasPushedDestination(in controller: UIViewController) -> Bool {
            if let navigation = controller as? UINavigationController, navigation.viewControllers.count > 1 {
                return true
            }
            return controller.children.contains(where: hasPushedDestination(in:))
        }

        private func swipedBack(_ gesture: DetailBackPan) {
            guard view.bounds.width > 0, !isClosing else { return }
            switch gesture.state {
            case .began:
                if !reduceMotion { DetailOpeningMotion.roundSlidingView(host.view) }
                applyBackOffset(gesture.distance)
            case .changed:
                applyBackOffset(gesture.distance)
            case .ended:
                if gesture.shouldComplete {
                    close()
                } else {
                    restoreAfterSwipe()
                }
            case .cancelled, .failed:
                restoreAfterSwipe()
            default:
                break
            }
        }

        private func applyBackOffset(_ distance: CGFloat) {
            DetailOpeningMotion.applyBackProgress(distance / view.bounds.width, to: host.view,
                                                  width: view.bounds.width, reduceMotion: reduceMotion)
        }

        private func restoreAfterSwipe() {
            UIView.animate(withDuration: DetailOpeningMotion.duration, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                self.applyBackOffset(0)
                self.host.view.layer.cornerRadius = 0
            }
        }

        private func close() {
            guard !isClosing else { return }
            guard didFinishOpening, view.bounds.width > 0 else {
                onBack()
                return
            }
            isClosing = true
            if !reduceMotion { DetailOpeningMotion.roundSlidingView(host.view) }
            UIView.animate(withDuration: DetailOpeningMotion.duration, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                self.applyBackOffset(self.view.bounds.width)
            } completion: { [weak self] _ in self?.onBack() }
        }
    }
}
