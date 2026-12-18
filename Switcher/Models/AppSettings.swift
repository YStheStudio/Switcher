import AppKit
import Carbon
import Combine
import Foundation
import ServiceManagement

struct KeyboardShortcutConfig: Codable, Equatable, Sendable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    static let `default` = KeyboardShortcutConfig(
        keyCode: UInt32(kVK_ANSI_S),
        carbonModifiers: UInt32(controlKey | shiftKey)
    )

    var cocoaModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if carbonModifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        if carbonModifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if carbonModifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if carbonModifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        return flags
    }

    var displayString: String {
        var result = ""
        if carbonModifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        result += Self.keyCodeToString(keyCode)
        return result
    }

    var menuKeyEquivalent: String {
        Self.keyCodeToMenuEquivalent(keyCode)
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mods: UInt32 = 0
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        return mods
    }

    static func keyCodeToString(_ keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Grave: return "`"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_Escape: return "⎋"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default: return "Key(\(keyCode))"
        }
    }

    private static func keyCodeToMenuEquivalent(_ keyCode: UInt32) -> String {
        let str = keyCodeToString(keyCode)
        if str.count == 1 {
            return str.lowercased()
        }
        return ""
    }
}

enum VideoCodecOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case h264
    case hevc

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .h264: return String(localized: "H.264 (Most Compatible)")
        case .hevc: return String(localized: "HEVC / H.265 (Smaller Files)")
        }
    }
}

enum ResolutionOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case native
    case hd1440
    case hd1080
    case hd720

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .native: return String(localized: "Native (Full Display)")
        case .hd1440: return String(localized: "1440p (Max Height)")
        case .hd1080: return String(localized: "1080p (Balanced)")
        case .hd720: return String(localized: "720p (Compact)")
        }
    }

    var maxHeight: Int? {
        switch self {
        case .native: return nil
        case .hd1440: return 1440
        case .hd1080: return 1080
        case .hd720: return 720
        }
    }
}

enum MenuBarClickAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case exportImmediately
    case openMenu

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .exportImmediately: return String(localized: "Save Clip Immediately (Switch Style)")
        case .openMenu: return String(localized: "Open Menu")
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let clipLengthPresets: [Double] = [15, 30, 45, 60, 120, 300]

    private enum Keys {
        static let clipDurationSeconds = "clipDurationSeconds"
        static let captureFPS = "captureFPS"
        static let videoCodec = "videoCodec"
        static let resolution = "resolution"
        static let captureAudio = "captureAudio"
        static let includeCursor = "includeCursor"
        static let selectedDisplayID = "selectedDisplayID"
        static let saveDirectoryPath = "saveDirectoryPath"
        static let leftClickAction = "leftClickAction"
        static let shortcut = "shortcut"
        static let showHUDNotification = "showHUDNotification"
        static let includeHUDInCapture = "includeHUDInCapture"
        static let playCaptureSound = "playCaptureSound"
        static let autoStartCapture = "autoStartCapture"
    }

    private let defaults: UserDefaults

    @Published var clipDurationSeconds: Double {
        didSet {
            let clamped = Self.clampDuration(clipDurationSeconds)
            if clamped != clipDurationSeconds {
                clipDurationSeconds = clamped
            }
            defaults.set(clipDurationSeconds, forKey: Keys.clipDurationSeconds)
        }
    }

    @Published var captureFPS: Int {
        didSet { defaults.set(captureFPS, forKey: Keys.captureFPS) }
    }

    @Published var videoCodec: VideoCodecOption {
        didSet { defaults.set(videoCodec.rawValue, forKey: Keys.videoCodec) }
    }

    @Published var resolution: ResolutionOption {
        didSet { defaults.set(resolution.rawValue, forKey: Keys.resolution) }
    }

    @Published var captureAudio: Bool {
        didSet { defaults.set(captureAudio, forKey: Keys.captureAudio) }
    }

    @Published var includeCursor: Bool {
        didSet { defaults.set(includeCursor, forKey: Keys.includeCursor) }
    }

    @Published var selectedDisplayID: UInt32 {
        didSet { defaults.set(Int(selectedDisplayID), forKey: Keys.selectedDisplayID) }
    }

    @Published var saveDirectoryPath: String {
        didSet { defaults.set(saveDirectoryPath, forKey: Keys.saveDirectoryPath) }
    }

    @Published var leftClickAction: MenuBarClickAction {
        didSet { defaults.set(leftClickAction.rawValue, forKey: Keys.leftClickAction) }
    }

    @Published var shortcut: KeyboardShortcutConfig {
        didSet {
            if let data = try? JSONEncoder().encode(shortcut) {
                defaults.set(data, forKey: Keys.shortcut)
            }
        }
    }

    @Published var showHUDNotification: Bool {
        didSet { defaults.set(showHUDNotification, forKey: Keys.showHUDNotification) }
    }

    @Published var includeHUDInCapture: Bool {
        didSet { defaults.set(includeHUDInCapture, forKey: Keys.includeHUDInCapture) }
    }

    @Published var playCaptureSound: Bool {
        didSet { defaults.set(playCaptureSound, forKey: Keys.playCaptureSound) }
    }

    @Published var autoStartCapture: Bool {
        didSet { defaults.set(autoStartCapture, forKey: Keys.autoStartCapture) }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                // Ignore if running unsigned from DerivedData where registration may fail
            }
        }
    }

    var saveDirectoryURL: URL {
        URL(fileURLWithPath: (saveDirectoryPath as NSString).expandingTildeInPath, isDirectory: true)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let defaultSaveDir = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Switcher", isDirectory: true).path
            ?? (NSHomeDirectory() + "/Movies/Switcher")

        let storedDuration = defaults.object(forKey: Keys.clipDurationSeconds) as? Double ?? 30.0
        self.clipDurationSeconds = Self.clampDuration(storedDuration)

        let storedFPS = defaults.integer(forKey: Keys.captureFPS)
        self.captureFPS = (storedFPS == 30 || storedFPS == 60) ? storedFPS : 30

        let codecRaw = defaults.string(forKey: Keys.videoCodec) ?? VideoCodecOption.h264.rawValue
        self.videoCodec = VideoCodecOption(rawValue: codecRaw) ?? .h264

        let resRaw = defaults.string(forKey: Keys.resolution) ?? ResolutionOption.native.rawValue
        self.resolution = ResolutionOption(rawValue: resRaw) ?? .native

        self.captureAudio = defaults.object(forKey: Keys.captureAudio) as? Bool ?? true
        self.includeCursor = defaults.object(forKey: Keys.includeCursor) as? Bool ?? true
        self.selectedDisplayID = UInt32(defaults.integer(forKey: Keys.selectedDisplayID))
        self.saveDirectoryPath = defaults.string(forKey: Keys.saveDirectoryPath) ?? defaultSaveDir

        let actionRaw = defaults.string(forKey: Keys.leftClickAction) ?? MenuBarClickAction.exportImmediately.rawValue
        self.leftClickAction = MenuBarClickAction(rawValue: actionRaw) ?? .exportImmediately

        if let data = defaults.data(forKey: Keys.shortcut),
           let decoded = try? JSONDecoder().decode(KeyboardShortcutConfig.self, from: data) {
            self.shortcut = decoded
        } else {
            self.shortcut = .default
        }

        self.showHUDNotification = defaults.object(forKey: Keys.showHUDNotification) as? Bool ?? true
        self.includeHUDInCapture = defaults.object(forKey: Keys.includeHUDInCapture) as? Bool ?? false
        self.playCaptureSound = defaults.object(forKey: Keys.playCaptureSound) as? Bool ?? true
        self.autoStartCapture = defaults.object(forKey: Keys.autoStartCapture) as? Bool ?? true
    }

    static func clampDuration(_ seconds: Double) -> Double {
        min(max(seconds.rounded(), 5), 300)
    }

    static func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        if total < 60 {
            return "\(total)s"
        }
        let mins = total / 60
        let secs = total % 60
        return secs == 0 ? "\(mins)m" : "\(mins)m \(secs)s"
    }
}
