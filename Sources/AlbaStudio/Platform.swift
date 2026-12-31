import SwiftUI

#if os(macOS)
import AppKit
typealias PlatformColor = NSColor
typealias PlatformView = NSView
#else
import UIKit
typealias PlatformColor = UIColor
typealias PlatformView = UIView
#endif

/// The few things that differ between the Mac, the iPad and the iPhone inside shared views.
enum Device {
    #if os(macOS)
    static let isPad = false
    static let isPhone = false
    #else
    /// True on the iPhone too: both are used with fingers and work on copies of the photos.
    static let isPad = true
    /// The iPhone has screens of its own, and one collection of photos in place of sessions.
    @MainActor static let isPhone = UIDevice.current.userInterfaceIdiom == .phone
    #endif

    /// Controls are a little taller on the iPad, so a finger hits them without making them look heavy.
    static func height(_ mac: CGFloat, pad: CGFloat? = nil) -> CGFloat { isPad ? pad ?? mac + 2 : mac }

    /// Words that name the mouse, the keyboard or the Mac are different on the iPad.
    static func words(_ mac: @autoclosure () -> String, pad: @autoclosure () -> String) -> String { isPad ? pad() : mac() }
}

extension Color {
    init(platform c: PlatformColor) {
        #if os(macOS)
        self.init(nsColor: c)
        #else
        self.init(uiColor: c)
        #endif
    }
}

extension PlatformColor {
    #if os(macOS)
    static var workspace: NSColor { .underPageBackgroundColor }
    static var panel: NSColor { .windowBackgroundColor }
    static var well: NSColor { .controlBackgroundColor }
    #else
    static var workspace: UIColor { UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.16, alpha: 1) : UIColor(white: 0.83, alpha: 1) } }
    static var panel: UIColor { UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.12, alpha: 1) : UIColor(white: 0.96, alpha: 1) } }
    static var well: UIColor { UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.08, alpha: 1) : .white } }
    #endif
}

extension Image {
    init?(file: URL) {
        #if os(macOS)
        guard let i = NSImage(contentsOf: file) else { return nil }
        self.init(nsImage: i)
        #else
        guard let i = UIImage(contentsOfFile: file.path) else { return nil }
        self.init(uiImage: i)
        #endif
    }
}

extension View {
    /// Fixed on the Mac. On the iPad a sheet takes the size the system gives it.
    @ViewBuilder func sheetSize(width: CGFloat, height: CGFloat? = nil) -> some View {
        if Device.isPad { frame(maxWidth: .infinity, maxHeight: height == nil ? nil : .infinity) } else { frame(width: width, height: height) }
    }
}

enum FileViewer {
    static func reveal(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        #else
        open(url.hasDirectoryPath ? url : url.deletingLastPathComponent())
        #endif
    }

    static func open(_ folder: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(folder)
        #else
        var c = URLComponents(url: folder, resolvingAgainstBaseURL: false)
        c?.scheme = "shareddocuments"
        if let u = c?.url { UIApplication.shared.open(u) }
        #endif
    }
}
