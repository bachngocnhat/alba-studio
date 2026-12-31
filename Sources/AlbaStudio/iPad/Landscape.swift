#if os(iOS)
import ObjectiveC
import SwiftUI
import UIKit

/// Keeps the app on the wide side of the iPad. Since iPadOS 26 the orientations in Info.plist are only a wish:
/// the app turns itself to landscape and then asks for the orientation to be locked.
@MainActor
enum Landscape {
    private static var asked = 0.0

    static func keep() {
        guard let window = UIApplication.shared.mainWindow, let scene = window.windowScene, let root = window.rootViewController else { return }
        teach(type(of: root))
        root.setNeedsUpdateOfSupportedInterfaceOrientations()
        if #available(iOS 26.0, *) { root.setNeedsUpdateOfPrefersInterfaceOrientationLocked() }
        guard !scene.isLandscape, scene.activationState == .foregroundActive, CACurrentMediaTime() - asked > 0.5 else { return }
        asked = CACurrentMediaTime()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape)) { _ in }
    }

    private static var taught: Set<ObjectIdentifier> = []

    /// SwiftUI makes the root controller itself and has no setting for these two answers, so they are added to its class.
    private static func teach(_ type: UIViewController.Type) {
        guard taught.insert(ObjectIdentifier(type)).inserted else { return }
        let sides: @convention(block) (UIViewController) -> UInt = { _ in UIInterfaceOrientationMask.landscape.rawValue }
        class_replaceMethod(type, #selector(getter: UIViewController.supportedInterfaceOrientations), imp_implementationWithBlock(sides), "Q@:")
        if #available(iOS 26.0, *) {
            // Locked only while in landscape, or the app could not turn there.
            let lock: @convention(block) (UIViewController) -> Bool = { c in MainActor.assumeIsolated { c.view.window?.windowScene?.isLandscape == true } }
            class_replaceMethod(type, #selector(getter: UIViewController.prefersInterfaceOrientationLocked), imp_implementationWithBlock(lock), "B@:")
            // Otherwise the navigation inside is asked instead, and it never wants a lock.
            let child: @convention(block) (UIViewController) -> UIViewController? = { _ in nil }
            class_replaceMethod(type, #selector(getter: UIViewController.childForInterfaceOrientationLock), imp_implementationWithBlock(child), "@@:")
        }
    }
}

private extension UIWindowScene {
    var isLandscape: Bool {
        if #available(iOS 26.0, *) { effectiveGeometry.interfaceOrientation.isLandscape } else { interfaceOrientation.isLandscape }
    }
}
#endif
