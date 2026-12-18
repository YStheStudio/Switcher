import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var captureManager: ScreenCaptureManager
    var onShortcutChanged: (KeyboardShortcutConfig) -> Void
    var onSettingsChanged: (_ restartStream: Bool) -> Void
    var onExportNow: () -> Void

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            recordingTab
                .tabItem {
                    Label("Recording", systemImage: "video.circle")
                }
        }
        .padding(20)
        .frame(width: 520, height: 470)
    }

    private var generalTab: some View {
        Form {
            if captureManager.state == .permissionRequired {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.shield.fill")
                            .font(.title2)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Screen Recording Permission Required")
                                .fontWeight(.semibold)
                            Text("Allow Switcher in System Settings to buffer your display.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Grant Access") {
                            Task {
                                await captureManager.requestPermissionAndStart()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("Capture Trigger") {
                LabeledContent("Keyboard Shortcut") {
                    ShortcutRecorderView(shortcut: Binding(
                        get: { settings.shortcut },
                        set: { newValue in
                            settings.shortcut = newValue
                            onShortcutChanged(newValue)
                        }
                    ))
                }

                Picker("Menu Bar Left-Click", selection: $settings.leftClickAction) {
                    ForEach(MenuBarClickAction.allCases) { action in
                        Text(action.displayName).tag(action)
                    }
                }
                Text("Right-clicking the menu bar icon always opens the menu.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Clip Length") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Export Duration")
                        Spacer()
                        Text(AppSettings.formatDuration(settings.clipDurationSeconds))
                            .fontWeight(.semibold)
                            .monospacedDigit()
                    }

                    Slider(
                        value: Binding(
                            get: { settings.clipDurationSeconds },
                            set: { newValue in
                                settings.clipDurationSeconds = newValue
                                onSettingsChanged(false)
                            }
                        ),
                        in: 5...300,
                        step: 5
                    )

                    HStack(spacing: 6) {
                        ForEach(AppSettings.clipLengthPresets, id: \.self) { preset in
                            Button(AppSettings.formatDuration(preset)) {
                                settings.clipDurationSeconds = preset
                                onSettingsChanged(false)
                            }
                            .buttonStyle(.bordered)
                            .tint(settings.clipDurationSeconds == preset ? .accentColor : .secondary)
                            .controlSize(.small)
                        }
                    }
                }
            }

            Section("Output & Behavior") {
                LabeledContent("Save Folder") {
                    HStack(spacing: 8) {
                        Text(abbreviatedPath(settings.saveDirectoryPath))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: 200, alignment: .trailing)

                        Button("Choose...") {
                            chooseSaveFolder()
                        }

                        Button {
                            NSWorkspace.shared.open(settings.saveDirectoryURL)
                        } label: {
                            Image(systemName: "folder")
                        }
                        .help("Open Captures Folder")
                    }
                }

                Toggle("Show HUD notification when saved", isOn: $settings.showHUDNotification)
                Toggle("Show capture success HUD in screenshots", isOn: $settings.includeHUDInCapture)
                    .disabled(!settings.showHUDNotification)
                Toggle("Play sound on capture", isOn: $settings.playCaptureSound)
                Toggle("Start capturing automatically on launch", isOn: $settings.autoStartCapture)
                Toggle("Launch at login", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.launchAtLogin = $0 }
                ))
            }
        }
        .formStyle(.grouped)
    }

    private var recordingTab: some View {
        Form {
            Section("Live Buffer Status") {
                HStack {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 9, height: 9)
                    Text(captureManager.state.statusLabel)
                        .fontWeight(.medium)
                    Spacer()
                    if captureManager.state == .capturing {
                        Text(String(format: "%.0fs • %.1f MB", captureManager.bufferedSeconds, captureManager.estimatedMemoryMB))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                HStack {
                    Button(captureManager.state == .capturing ? "Pause Capture" : "Start Capture") {
                        Task {
                            await captureManager.togglePauseResume()
                        }
                    }

                    Button("Save Last \(AppSettings.formatDuration(settings.clipDurationSeconds)) Now") {
                        onExportNow()
                    }
                    .disabled(captureManager.state != .capturing || captureManager.isExporting)
                }
            }

            Section("Display & Quality") {
                Picker("Display", selection: Binding(
                    get: { settings.selectedDisplayID },
                    set: { newValue in
                        settings.selectedDisplayID = newValue
                        onSettingsChanged(true)
                    }
                )) {
                    Text("Main Display (Automatic)").tag(UInt32(0))
                    ForEach(captureManager.availableDisplays) { display in
                        Text("\(display.name) — \(display.width)×\(display.height)")
                            .tag(display.id)
                    }
                }

                Picker("Resolution", selection: Binding(
                    get: { settings.resolution },
                    set: { newValue in
                        settings.resolution = newValue
                        onSettingsChanged(true)
                    }
                )) {
                    ForEach(ResolutionOption.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }

                Picker("Frame Rate", selection: Binding(
                    get: { settings.captureFPS },
                    set: { newValue in
                        settings.captureFPS = newValue
                        onSettingsChanged(true)
                    }
                )) {
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                }

                Picker("Video Codec", selection: Binding(
                    get: { settings.videoCodec },
                    set: { newValue in
                        settings.videoCodec = newValue
                        onSettingsChanged(false)
                    }
                )) {
                    ForEach(VideoCodecOption.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
            }

            Section("Capture Options") {
                Toggle("Capture System Audio", isOn: Binding(
                    get: { settings.captureAudio },
                    set: { newValue in
                        settings.captureAudio = newValue
                        onSettingsChanged(true)
                    }
                ))

                Toggle("Show Mouse Cursor", isOn: Binding(
                    get: { settings.includeCursor },
                    set: { newValue in
                        settings.includeCursor = newValue
                        onSettingsChanged(true)
                    }
                ))
            }
        }
        .formStyle(.grouped)
    }

    private var statusColor: Color {
        switch captureManager.state {
        case .capturing: return .green
        case .starting: return .yellow
        case .paused, .idle: return .gray
        case .permissionRequired, .error: return .red
        }
    }

    private func chooseSaveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.saveDirectoryURL
        panel.prompt = String(localized: "Select Folder")

        if panel.runModal() == .OK, let url = panel.url {
            settings.saveDirectoryPath = url.path
        }
    }

    private func abbreviatedPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}
