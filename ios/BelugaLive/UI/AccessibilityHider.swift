import SwiftUI
import UIKit

/// Hides the whole UIKit navigation controller this view sits in from accessibility (VoiceOver and the UI test
/// queries): `accessibilityElementsHidden` on its view. SwiftUI's `accessibilityHidden` does not reach the
/// collection view cells of a `List` or the contents a `NavigationStack` hosts in UIKit, so the drawer's rows stayed
/// reachable while the drawer was closed (invisible, under the chat) and the home behind an open drawer stayed
/// reachable too. Put it in the stack's root content: `.background(AccessibilityHider(hidden: …))`.
struct AccessibilityHider: UIViewRepresentable {
    let hidden: Bool

    func makeUIView(context: Context) -> HiderView {
        let view = HiderView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.hide = hidden
        return view
    }

    func updateUIView(_ view: HiderView, context: Context) {
        view.hide = hidden
        view.apply()
    }

    final class HiderView: UIView {
        var hide = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func apply() {
            var responder: UIResponder? = self
            while let next = responder?.next {
                if let nav = next as? UINavigationController {
                    if nav.view.accessibilityElementsHidden != hide { nav.view.accessibilityElementsHidden = hide }
                    return
                }
                responder = next
            }
        }
    }
}
