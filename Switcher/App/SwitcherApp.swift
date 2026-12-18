import AppKit
import SwiftUI

@main
struct SwitcherApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private lazy var captureManager = ScreenCaptureManager(settings: settings)
    private let hotKeyManager = GlobalHotKeyManager()
    private let hudController = HUDWindowController()
    private var statusBarController: StatusBarController?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" {
            return
        }

        NSApp.setActivationPolicy(.accessory)

        captureManager.onClipExported = { [weak self] clip in
            guard let self else { return }
            self.statusBarController?.updateIcon(savedFlash: true)
            if self.settings.playCaptureSound {
                Self.playCaptureSound()
            }
            if self.settings.showHUDNotification {
                self.hudController.showSavedClip(clip, includeInCapture: self.settings.includeHUDInCapture)
            }
        }

        captureManager.onExportFailed = { [weak self] message in
            guard let self else { return }
            if self.settings.showHUDNotification {
                self.hudController.showError(message, includeInCapture: self.settings.includeHUDInCapture)
            }
        }

        statusBarController = StatusBarController(
            settings: settings,
            captureManager: captureManager,
            onExportRequested: { [weak self] in
                self?.triggerClipExport()
            },
            onOpenSettings: { [weak self] in
                self?.showSettingsWindow()
            }
        )

        hotKeyManager.onHotKeyPressed = { [weak self] in
            self?.triggerClipExport()
        }
        hotKeyManager.register(shortcut: settings.shortcut)

        Task {
            await captureManager.startIfAuthorized()
            statusBarController?.updateIcon()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettingsWindow()
        return true
    }

    private func triggerClipExport() {
        Task {
            await captureManager.exportClip()
        }
    }

    private func showSettingsWindow() {
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let rootView = SettingsView(
            settings: settings,
            captureManager: captureManager,
            onShortcutChanged: { [weak self] newShortcut in
                self?.hotKeyManager.register(shortcut: newShortcut)
            },
            onSettingsChanged: { [weak self] restartStream in
                guard let self else { return }
                Task {
                    await self.captureManager.applySettingsChanged(restartStream: restartStream)
                    self.statusBarController?.updateIcon()
                }
            },
            onExportNow: { [weak self] in
                self?.triggerClipExport()
            }
        )

        let hostingController = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: hostingController)
        window.title = String(localized: "Switcher Settings")
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.settingsWindow = window
    }

    private static let captureSoundURL = URL(
        fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/end_record.caf"
    )

    private static func playCaptureSound() {
        if let sound = NSSound(contentsOf: captureSoundURL, byReference: true)
            ?? NSSound(named: NSSound.Name("Tink"))
            ?? NSSound(named: NSSound.Name("Pop")) {
            sound.play()
        }
    }
}
