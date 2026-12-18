import AppKit
import Foundation

@MainActor
final class StatusBarController: NSObject {
    private let statusItem: NSStatusItem
    private let settings: AppSettings
    private let captureManager: ScreenCaptureManager

    private let onExportRequested: () -> Void
    private let onOpenSettings: () -> Void

    private var flashResetTask: Task<Void, Never>?

    init(
        settings: AppSettings,
        captureManager: ScreenCaptureManager,
        onExportRequested: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.settings = settings
        self.captureManager = captureManager
        self.onExportRequested = onExportRequested
        self.onOpenSettings = onOpenSettings
        super.init()

        configureButton()
        updateIcon(savedFlash: false)
    }

    func updateIcon(savedFlash: Bool = false) {
        guard let button = statusItem.button else { return }

        if savedFlash {
            button.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Clip Saved")
            button.image?.isTemplate = true
            flashResetTask?.cancel()
            flashResetTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.2))
                guard !Task.isCancelled else { return }
                self?.updateIcon(savedFlash: false)
            }
            return
        }

        let isCapturing = captureManager.state == .capturing
        button.image = Self.makeCaptureButtonIcon(isActive: isCapturing)
        button.toolTip = isCapturing
            ? String(localized: "Switcher — Click to save last \(AppSettings.formatDuration(settings.clipDurationSeconds)) • Right-click for menu")
            : String(localized: "Switcher (\(captureManager.state.statusLabel)) — Click for menu")
    }

    private func configureButton() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            showMenu()
            return
        }

        let isRightClick = event.type == .rightMouseUp || event.modifierFlags.contains(.control)
        if isRightClick {
            showMenu()
            return
        }

        if settings.leftClickAction == .exportImmediately && captureManager.state == .capturing {
            onExportRequested()
        } else {
            showMenu()
        }
    }

    private func showMenu() {
        let menu = buildMenu()
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        // Status Header
        let statusTitle: String
        switch captureManager.state {
        case .capturing:
            let buffered = Int(captureManager.bufferedSeconds.rounded())
            let formattedMB = String(format: "%.1f", captureManager.estimatedMemoryMB)
            statusTitle = String(localized: "● Capturing (\(buffered)s buffered, \(formattedMB) MB)")
        case .starting:
            statusTitle = String(localized: "Starting Capture...")
        case .paused:
            statusTitle = String(localized: "⏸ Capture Paused")
        case .idle:
            statusTitle = String(localized: "Idle")
        case .permissionRequired:
            statusTitle = String(localized: "⚠ Screen Recording Permission Needed")
        case .error(let msg):
            statusTitle = "⚠ \(msg)"
        }
        let statusHeader = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusHeader.isEnabled = false
        menu.addItem(statusHeader)

        if captureManager.state == .permissionRequired {
            let grantItem = NSMenuItem(
                title: String(localized: "Grant Screen Recording Permission..."),
                action: #selector(grantPermissionAction),
                keyEquivalent: ""
            )
            grantItem.target = self
            menu.addItem(grantItem)
        }

        menu.addItem(.separator())

        // Primary Save Action
        let durationLabel = AppSettings.formatDuration(settings.clipDurationSeconds)
        let saveTitle = captureManager.isExporting
            ? String(localized: "Saving Clip...")
            : String(localized: "Save Last \(durationLabel) (\(settings.shortcut.displayString))")
        let saveItem = NSMenuItem(title: saveTitle, action: #selector(saveClipAction), keyEquivalent: "")
        saveItem.target = self
        saveItem.isEnabled = captureManager.state == .capturing && !captureManager.isExporting
        menu.addItem(saveItem)

        // Pause / Resume
        let toggleTitle = captureManager.state == .capturing
            ? String(localized: "Pause Capture")
            : String(localized: "Start Capture")
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleCaptureAction), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        menu.addItem(.separator())

        // Clip Length Submenu
        let lengthMenu = NSMenu()
        for preset in AppSettings.clipLengthPresets {
            let item = NSMenuItem(
                title: AppSettings.formatDuration(preset),
                action: #selector(selectClipLengthAction(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = preset
            item.state = (settings.clipDurationSeconds == preset) ? .on : .off
            lengthMenu.addItem(item)
        }
        if !AppSettings.clipLengthPresets.contains(settings.clipDurationSeconds) {
            lengthMenu.addItem(.separator())
            let custom = NSMenuItem(
                title: String(localized: "Custom: \(durationLabel)"),
                action: nil,
                keyEquivalent: ""
            )
            custom.state = .on
            custom.isEnabled = false
            lengthMenu.addItem(custom)
        }
        let lengthMenuItem = NSMenuItem(title: String(localized: "Clip Length (\(durationLabel))"), action: nil, keyEquivalent: "")
        lengthMenuItem.submenu = lengthMenu
        menu.addItem(lengthMenuItem)

        // Recent Clips Submenu
        let recentMenu = NSMenu()
        if captureManager.recentClips.isEmpty {
            let emptyItem = NSMenuItem(title: String(localized: "No clips saved yet"), action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            recentMenu.addItem(emptyItem)
        } else {
            for clip in captureManager.recentClips {
                let item = NSMenuItem(
                    title: "\(clip.filename) (\(AppSettings.formatDuration(clip.durationSeconds)))",
                    action: #selector(revealRecentClipAction(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = clip.url
                recentMenu.addItem(item)
            }
        }
        let recentMenuItem = NSMenuItem(title: String(localized: "Recent Clips"), action: nil, keyEquivalent: "")
        recentMenuItem.submenu = recentMenu
        menu.addItem(recentMenuItem)

        let openFolderItem = NSMenuItem(
            title: String(localized: "Open Captures Folder"),
            action: #selector(openFolderAction),
            keyEquivalent: ""
        )
        openFolderItem.target = self
        menu.addItem(openFolderItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: String(localized: "Settings..."),
            action: #selector(openSettingsAction),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(
            title: String(localized: "Quit Switcher"),
            action: #selector(quitAction),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func saveClipAction() {
        onExportRequested()
    }

    @objc private func toggleCaptureAction() {
        Task {
            await captureManager.togglePauseResume()
            updateIcon()
        }
    }

    @objc private func grantPermissionAction() {
        Task {
            await captureManager.requestPermissionAndStart()
            updateIcon()
        }
    }

    @objc private func selectClipLengthAction(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? Double else { return }
        settings.clipDurationSeconds = seconds
        Task {
            await captureManager.applySettingsChanged(restartStream: false)
            updateIcon()
        }
    }

    @objc private func revealRecentClipAction(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func openFolderAction() {
        let dir = settings.saveDirectoryURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    @objc private func openSettingsAction() {
        onOpenSettings()
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }

    /// Draws an iconic Nintendo Switch Capture Button symbol (rounded square with centered circle)
    /// as a crisp template NSImage for the macOS menu bar.
    private static func makeCaptureButtonIcon(isActive: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let scale: CGFloat = 2
        let pixels = Int(size.width * scale)

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return NSImage(systemSymbolName: "record.circle", accessibilityDescription: "Switcher") ?? NSImage()
        }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context
            let rect = NSRect(origin: .zero, size: size)
            let outerRect = rect.insetBy(dx: 2.0, dy: 2.0)
            let outerPath = NSBezierPath(roundedRect: outerRect, xRadius: 3.5, yRadius: 3.5)
            outerPath.lineWidth = 1.6
            NSColor.labelColor.setStroke()
            outerPath.stroke()

            let circleDiameter: CGFloat = isActive ? 7.0 : 5.5
            let circleRect = NSRect(
                x: rect.midX - circleDiameter / 2,
                y: rect.midY - circleDiameter / 2,
                width: circleDiameter,
                height: circleDiameter
            )
            let circlePath = NSBezierPath(ovalIn: circleRect)
            if isActive {
                NSColor.labelColor.setFill()
                circlePath.fill()
            } else {
                circlePath.lineWidth = 1.4
                circlePath.stroke()
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: size)
        image.addRepresentation(rep)
        image.isTemplate = true
        return image
    }
}
