import SwiftUI
import UIKit

@MainActor
enum DetailOpeningMotion {
    static let duration = 0.25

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
        UIView.animate(withDuration: duration, delay: 0, options: .curveEaseInOut) {
            view.transform = .identity
            view.alpha = 1
        } completion: { _ in completion() }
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
                move.fromValue = destinationView.bounds.width
                move.toValue = 0
                move.isAdditive = true
                move.duration = DetailOpeningMotion.duration
                effects.append(move)
            }
            let opening = CAAnimationGroup()
            opening.animations = effects
            opening.duration = DetailOpeningMotion.duration
            opening.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            destinationView.layer.add(opening, forKey: "detailOpening")
        }
    }
}

/// Mount the reader at its final viewport size while its passage is positioned.
struct ReaderDetailPresentation<Content: View>: View {
    let opening: EvidenceReaderOpening?
    var isObscured = false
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
                .accessibilityHidden(!opening.isReady || isObscured)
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

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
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

            let backSwipe = UIPanGestureRecognizer(target: self, action: #selector(swipedBack(_:)))
            backSwipe.maximumNumberOfTouches = 1
            backSwipe.delegate = self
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
                DetailOpeningMotion.prepare(detail, distance: view.bounds.width, reduceMotion: reduceMotion)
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

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  didFinishOpening, !isClosing, !hasPushedDestination(in: host) else { return false }
            let velocity = pan.velocity(in: view)
            return velocity.x > abs(velocity.y) * 1.25
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // Keep the left-edge gesture available beside horizontally scrolling content.
            guard touch.location(in: view).x > 24 else { return true }
            var ancestor = touch.view
            while let current = ancestor, current !== view {
                if let scroll = current as? UIScrollView, scroll.isScrollEnabled,
                   scroll.alwaysBounceHorizontal || scroll.contentSize.width > scroll.bounds.width + 1 {
                    return false
                }
                ancestor = current.superview
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            // Let the detail reject vertical drags before the reader's scroll or selection pan takes over.
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }

        private func hasPushedDestination(in controller: UIViewController) -> Bool {
            if let navigation = controller as? UINavigationController, navigation.viewControllers.count > 1 {
                return true
            }
            return controller.children.contains(where: hasPushedDestination(in:))
        }

        @objc private func swipedBack(_ gesture: UIPanGestureRecognizer) {
            let width = view.bounds.width
            guard width > 0, !isClosing else { return }
            let distance = min(width, max(0, gesture.translation(in: view).x))
            switch gesture.state {
            case .began, .changed:
                applyBackOffset(distance)
            case .ended:
                if distance > min(width * 0.3, 96) || (distance > 24 && gesture.velocity(in: view).x > 500) {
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
            host.view.transform = reduceMotion ? .identity : CGAffineTransform(translationX: distance, y: 0)
            host.view.alpha = 1 - distance / view.bounds.width
        }

        private func restoreAfterSwipe() {
            UIView.animate(withDuration: DetailOpeningMotion.duration, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                self.applyBackOffset(0)
            }
        }

        private func close() {
            guard !isClosing else { return }
            guard didFinishOpening, view.bounds.width > 0 else {
                onBack()
                return
            }
            isClosing = true
            UIView.animate(withDuration: DetailOpeningMotion.duration, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                self.applyBackOffset(self.view.bounds.width)
            } completion: { [weak self] _ in self?.onBack() }
        }
    }
}
