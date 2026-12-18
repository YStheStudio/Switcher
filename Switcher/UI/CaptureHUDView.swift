import AppKit
import SwiftUI

private struct CaptureHUDContent: View {
    let title: String
    let subtitle: String
    let thumbnail: NSImage?
    let isError: Bool
    let onTap: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 68, height: 40)
                    .overlay(alignment: .bottomTrailing) {
                        Image("Movie")
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(height: 13)
                            .padding(3)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.white.opacity(0.18), lineWidth: 1)
                    )
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isError ? Color.red.opacity(0.25) : Color.white.opacity(0.14))
                        .frame(width: 40, height: 40)
                    Image(systemName: isError ? "exclamationmark.triangle.fill" : "record.circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isError ? .red : .white)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if onTap != nil && !isError {
                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 310)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.84))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )
        )
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        .contentShape(Rectangle())
        .onTapGesture {
            onTap?()
        }
    }
}

@MainActor
final class HUDWindowController {
    private var panel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?

    func showSavedClip(_ clip: SavedClip, includeInCapture: Bool = false) {
        let durationLabel = AppSettings.formatDuration(clip.durationSeconds)
        let sizeMB = Double(clip.fileSizeBytes) / (1024.0 * 1024.0)
        let formattedSize = String(format: "%.1f", sizeMB)
        let subtitle = String(localized: "\(durationLabel) • \(formattedSize) MB • Click to reveal")

        showToast(
            title: String(localized: "Successfully saved"),
            subtitle: subtitle,
            thumbnail: clip.thumbnail,
            isError: false,
            includeInCapture: includeInCapture
        ) {
            NSWorkspace.shared.activateFileViewerSelecting([clip.url])
        }
    }

    func showError(_ message: String, includeInCapture: Bool = false) {
        showToast(
            title: String(localized: "Capture unavailable"),
            subtitle: message,
            thumbnail: nil,
            isError: true,
            includeInCapture: includeInCapture,
            onTap: nil
        )
    }

    private func showToast(
        title: String,
        subtitle: String,
        thumbnail: NSImage?,
        isError: Bool,
        includeInCapture: Bool,
        onTap: (() -> Void)?
    ) {
        dismissWorkItem?.cancel()

        let view = CaptureHUDContent(
            title: title,
            subtitle: subtitle,
            thumbnail: thumbnail,
            isError: isError
        ) { [weak self] in
            onTap?()
            self?.hide()
        }

        let hostingView = NSHostingView(rootView: view)
        hostingView.setFrameSize(hostingView.fittingSize)

        let hudPanel = ensurePanel(size: hostingView.fittingSize, includeInCapture: includeInCapture)
        hudPanel.contentView = hostingView
        positionPanelTopLeft(hudPanel)

        hudPanel.alphaValue = 0
        hudPanel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            hudPanel.animator().alphaValue = 1
        }

        let workItem = DispatchWorkItem { [weak self] in
            self?.hide()
        }
        dismissWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2, execute: workItem)
    }

    private func hide() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        guard let panel else { return }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.22
            panel.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in
                panel.orderOut(nil)
            }
        })
    }

    private func ensurePanel(size: NSSize, includeInCapture: Bool) -> NSPanel {
        let sharingType: NSWindow.SharingType = includeInCapture ? .readOnly : .none
        if let existing = panel {
            existing.setContentSize(size)
            existing.sharingType = sharingType
            return existing
        }

        let newPanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.level = .statusBar
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = false
        newPanel.ignoresMouseEvents = false
        newPanel.sharingType = sharingType
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.panel = newPanel
        return newPanel
    }

    private func positionPanelTopLeft(_ panel: NSPanel) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let visibleFrame = screen?.visibleFrame else { return }
        let origin = NSPoint(
            x: visibleFrame.minX + 18,
            y: visibleFrame.maxY - panel.frame.height - 14
        )
        panel.setFrameOrigin(origin)
    }
}

#if DEBUG
private func makePreviewThumbnail() -> NSImage {
    let width = 360
    let height = 202
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        return NSImage(size: NSSize(width: width, height: height))
    }

    let colors = [
        CGColor(red: 0.10, green: 0.38, blue: 0.65, alpha: 1),
        CGColor(red: 0.04, green: 0.14, blue: 0.28, alpha: 1)
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 1]) {
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: CGFloat(height)),
            end: CGPoint(x: CGFloat(width), y: 0),
            options: []
        )
    }

    guard let cgImage = context.makeImage() else {
        return NSImage(size: NSSize(width: width, height: height))
    }
    return NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
}

#Preview("Capture Success HUD") {
    CaptureHUDContent(
        title: "Successfully Saved",
        subtitle: "30s • 72 MB • Click to reveal",
        thumbnail: makePreviewThumbnail(),
        isError: false,
        onTap: {}
    )
    .padding(24)
    .background(Color.gray.opacity(0.3))
}

#Preview("Capture Error HUD") {
    CaptureHUDContent(
        title: "Capture Unavailable",
        subtitle: "Buffer is warming up. Try again in a couple of seconds.",
        thumbnail: nil,
        isError: true,
        onTap: nil
    )
    .padding(24)
    .background(Color.gray.opacity(0.3))
}
#endif
