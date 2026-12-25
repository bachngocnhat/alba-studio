import Foundation

public enum Lang {
    nonisolated(unsafe) public static var english = false

    static let stored: [String: String] = [
        "Của tôi": "My presets", "Đã nhập": "Imported", "Nhiệt độ màu tuyệt đối": "Absolute white balance",
        "Làm nét": "Sharpening", "Khử nhiễu": "Noise reduction", "Profile màu Adobe": "Adobe color profile",
        "Mask cục bộ": "Local masks", "Profile ống kính": "Lens profile"
    ]

    public static func term(_ saved: String) -> String { english ? stored[saved] ?? saved : saved }
}

public func tr(_ vietnamese: String, _ english: String) -> String { Lang.english ? english : vietnamese }
