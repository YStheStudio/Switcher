import AppKit
import Carbon
import SwiftUI

struct ShortcutRecorderView: View {
    @Binding var shortcut: KeyboardShortcutConfig
    @State private var isRecording = false
    @State private var eventMonitor: Any?

    var body: some View {
        HStack(spacing: 8) {
            Button {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording()
                }
            } label: {
                HStack(spacing: 6) {
                    if isRecording {
                        Image(systemName: "record.circle")
                            .foregroundStyle(.red)
                        Text("Press shortcut...")
                            .foregroundStyle(.secondary)
                    } else {
                        Text(shortcut.displayString)
                            .fontWeight(.medium)
                            .monospaced()
                    }
                }
                .frame(minWidth: 130)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isRecording ? Color.accentColor.opacity(0.14) : Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(isRecording ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            if shortcut != .default {
                Button("Reset") {
                    stopRecording()
                    shortcut = .default
                }
                .controlSize(.small)
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Escape cancels recording without changing the shortcut
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }

            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let carbonMods = KeyboardShortcutConfig.carbonModifiers(from: modifiers)
            let isFunctionKey = (Int(event.keyCode) >= kVK_F1 && Int(event.keyCode) <= kVK_F12)

            // Require at least one modifier for non-function keys so normal typing isn't hijacked
            guard carbonMods != 0 || isFunctionKey else {
                NSSound.beep()
                return nil
            }

            shortcut = KeyboardShortcutConfig(
                keyCode: UInt32(event.keyCode),
                carbonModifiers: carbonMods
            )
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        isRecording = false
    }
}
