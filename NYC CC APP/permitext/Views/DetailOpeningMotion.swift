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
