import AppKit
import Combine
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

struct DisplayInfo: Identifiable, Equatable, Sendable {
    let id: CGDirectDisplayID
    let name: String
    let width: Int
    let height: Int
    let isMain: Bool
}

enum CaptureState: Equatable, Sendable {
    case idle
    case starting
    case capturing
    case paused
    case permissionRequired
    case error(String)

    var isCapturing: Bool {
        self == .capturing
    }

    var statusLabel: String {
        switch self {
        case .idle: return String(localized: "Idle")
        case .starting: return String(localized: "Starting Capture...")
        case .capturing: return String(localized: "Always Capturing")
        case .paused: return String(localized: "Capture Paused")
        case .permissionRequired: return String(localized: "Screen Recording Permission Needed")
        case .error(let msg): return String(localized: "Error: \(msg)")
        }
    }
}

private final class StreamOutputRelay: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    var onVideoSample: ((CMSampleBuffer) -> Void)?
    var onAudioSample: ((CMSampleBuffer) -> Void)?
    var onStreamError: ((Error) -> Void)?

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }

        switch type {
        case .screen:
            onVideoSample?(sampleBuffer)
        case .audio:
            onAudioSample?(sampleBuffer)
        default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStreamError?(error)
    }
}

@MainActor
final class ScreenCaptureManager: ObservableObject {
    @Published private(set) var state: CaptureState = .idle
    @Published private(set) var availableDisplays: [DisplayInfo] = []
    @Published private(set) var bufferedSeconds: Double = 0
    @Published private(set) var estimatedMemoryMB: Double = 0
    @Published private(set) var isExporting: Bool = false
    @Published private(set) var recentClips: [SavedClip] = []
    @Published private(set) var lastErrorMessage: String?

    var onClipExported: ((SavedClip) -> Void)?
    var onExportFailed: ((String) -> Void)?

    private let settings: AppSettings
    private let buffer: RollingMediaBuffer
    private let encoder = VideoEncoder()
    private let streamRelay = StreamOutputRelay()

    private let videoQueue = DispatchQueue(label: "com.switchcapture.stream.video", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "com.switchcapture.stream.audio", qos: .userInitiated)

    private var stream: SCStream?
    private var statsTimer: Timer?
    private var currentFPS: Int = 30
    private var currentCodec: VideoCodecOption = .h264
    private var workspaceObservers: [NSObjectProtocol] = []

    init(settings: AppSettings) {
        self.settings = settings
        self.buffer = RollingMediaBuffer(maxRetentionSeconds: settings.clipDurationSeconds + 3.0)

        configurePipelineCallbacks()
        observeSystemEvents()
        startStatsTimer()
    }

    func startIfAuthorized() async {
        await refreshDisplays()
        guard settings.autoStartCapture else {
            state = .paused
            return
        }

        if CGPreflightScreenCaptureAccess() {
            await startCapture()
        } else {
            state = .permissionRequired
        }
    }

    func requestPermissionAndStart() async {
        let granted = CGRequestScreenCaptureAccess()
        if granted {
            await startCapture()
        } else {
            state = .permissionRequired
            openScreenRecordingSettings()
        }
    }

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func refreshDisplays() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let mainID = CGMainDisplayID()
            let screens = NSScreen.screens
            let mapped = content.displays.enumerated().map { index, display in
                let screenName = screens.first(where: {
                    ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.displayID
                })?.localizedName ?? String(localized: "Display \(index + 1)")

                return DisplayInfo(
                    id: display.displayID,
                    name: display.displayID == mainID ? String(localized: "\(screenName) (Main)") : screenName,
                    width: display.width,
                    height: display.height,
                    isMain: display.displayID == mainID
                )
            }
            availableDisplays = mapped
        } catch {
            // Keep existing list if permission isn't granted yet
        }
    }

    func startCapture() async {
        guard state != .starting else { return }
        state = .starting
        lastErrorMessage = nil

        await stopStreamOnly()
        buffer.clear()
        buffer.updateRetentionSeconds(settings.clipDurationSeconds)

        currentFPS = settings.captureFPS
        currentCodec = settings.videoCodec

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            await refreshDisplays()

            guard let targetDisplay = selectDisplay(from: content.displays) else {
                state = .error(String(localized: "No display available for capture."))
                return
            }

            let filter = SCContentFilter(display: targetDisplay, excludingWindows: [])
            let config = buildConfiguration(for: targetDisplay)

            let newStream = SCStream(filter: filter, configuration: config, delegate: streamRelay)
            try newStream.addStreamOutput(streamRelay, type: .screen, sampleHandlerQueue: videoQueue)
            if settings.captureAudio {
                try newStream.addStreamOutput(streamRelay, type: .audio, sampleHandlerQueue: audioQueue)
            }

            try await newStream.startCapture()
            self.stream = newStream
            self.state = .capturing
        } catch {
            let nsError = error as NSError
            if nsError.domain == SCStreamErrorDomain,
               nsError.code == SCStreamError.userDeclined.rawValue {
                state = .permissionRequired
            } else if !CGPreflightScreenCaptureAccess() {
                state = .permissionRequired
            } else {
                state = .error(error.localizedDescription)
                lastErrorMessage = error.localizedDescription
            }
        }
    }

    func pauseCapture() async {
        await stopStreamOnly()
        buffer.clear()
        bufferedSeconds = 0
        estimatedMemoryMB = 0
        state = .paused
    }

    func togglePauseResume() async {
        if state == .capturing {
            await pauseCapture()
        } else {
            await startCapture()
        }
    }

    func applySettingsChanged(restartStream: Bool) async {
        buffer.updateRetentionSeconds(settings.clipDurationSeconds)
        currentFPS = settings.captureFPS
        currentCodec = settings.videoCodec

        if restartStream && state == .capturing {
            await startCapture()
        }
    }

    func exportClip(durationSeconds: Double? = nil) async {
        guard !isExporting else { return }
        let requestedDuration = durationSeconds ?? settings.clipDurationSeconds
        let snapshot = buffer.snapshot(clipDurationSeconds: requestedDuration)

        guard !snapshot.isEmpty else {
            let msg = state == .capturing
                ? String(localized: "Buffer is warming up. Try again in a couple of seconds.")
                : String(localized: "Capture is not active.")
            lastErrorMessage = msg
            onExportFailed?(msg)
            return
        }

        isExporting = true
        defer { isExporting = false }

        let destinationDir = settings.saveDirectoryURL
        do {
            let saved = try await Task.detached(priority: .userInitiated) {
                try await ClipExporter.export(snapshot: snapshot, toDirectory: destinationDir)
            }.value

            recentClips.insert(saved, at: 0)
            if recentClips.count > 10 {
                recentClips.removeLast(recentClips.count - 10)
            }
            onClipExported?(saved)
        } catch {
            lastErrorMessage = error.localizedDescription
            onExportFailed?(error.localizedDescription)
        }
    }

    // MARK: - Private

    private func configurePipelineCallbacks() {
        encoder.onEncodedFrame = { [weak buffer] sampleBuffer, isKeyframe in
            buffer?.appendVideo(sampleBuffer, isKeyframe: isKeyframe)
        }

        streamRelay.onVideoSample = { [weak self] sampleBuffer in
            guard let self else { return }
            guard let statusRaw = Self.frameStatusRawValue(sampleBuffer),
                  statusRaw == SCFrameStatus.complete.rawValue,
                  let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                return
            }

            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let duration = CMSampleBufferGetDuration(sampleBuffer)
            self.encoder.encode(
                pixelBuffer: pixelBuffer,
                presentationTimeStamp: pts,
                duration: duration,
                fps: self.currentFPS,
                codec: self.currentCodec
            )
        }

        streamRelay.onAudioSample = { [weak buffer] sampleBuffer in
            if let cloned = Self.clonePCMSampleBuffer(sampleBuffer) {
                buffer?.appendAudio(cloned)
            }
        }

        streamRelay.onStreamError = { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.state == .capturing {
                    self.lastErrorMessage = error.localizedDescription
                    self.state = .error(error.localizedDescription)
                }
            }
        }
    }

    private func observeSystemEvents() {
        let wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.state == .capturing || self.state != .paused else { return }
                if self.settings.autoStartCapture && CGPreflightScreenCaptureAccess() {
                    try? await Task.sleep(for: .seconds(1))
                    await self.startCapture()
                }
            }
        }

        let screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.refreshDisplays()
                if self.state == .capturing {
                    await self.startCapture()
                }
            }
        }

        workspaceObservers = [wakeObserver, screenObserver]
    }

    private func startStatsTimer() {
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let stats = self.buffer.stats()
                self.bufferedSeconds = stats.bufferedSeconds
                self.estimatedMemoryMB = Double(stats.estimatedBytes) / (1024.0 * 1024.0)
            }
        }
    }

    private func stopStreamOnly() async {
        if let currentStream = stream {
            stream = nil
            try? await currentStream.stopCapture()
        }
        encoder.invalidate()
    }

    private func selectDisplay(from displays: [SCDisplay]) -> SCDisplay? {
        if settings.selectedDisplayID != 0,
           let match = displays.first(where: { $0.displayID == settings.selectedDisplayID }) {
            return match
        }
        let mainID = CGMainDisplayID()
        return displays.first(where: { $0.displayID == mainID }) ?? displays.first
    }

    private func buildConfiguration(for display: SCDisplay) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()

        let scaleFactor = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.displayID
        })?.backingScaleFactor ?? 2.0

        var pixelWidth = Double(display.width) * scaleFactor
        var pixelHeight = Double(display.height) * scaleFactor

        if let maxHeight = settings.resolution.maxHeight, pixelHeight > Double(maxHeight) {
            let ratio = Double(maxHeight) / pixelHeight
            pixelWidth *= ratio
            pixelHeight = Double(maxHeight)
        }

        // Video encoders require even pixel dimensions for 4:2:0 chroma subsampling
        config.width = max(2, (Int(pixelWidth.rounded()) / 2) * 2)
        config.height = max(2, (Int(pixelHeight.rounded()) / 2) * 2)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(settings.captureFPS))
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.showsCursor = settings.includeCursor
        config.capturesAudio = settings.captureAudio
        config.excludesCurrentProcessAudio = true
        config.queueDepth = 5
        return config
    }

    private static func frameStatusRawValue(_ sampleBuffer: CMSampleBuffer) -> Int? {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = attachments.first?[.status] as? Int else {
            return nil
        }
        return status
    }

    /// Deep-copies incoming SCStream audio sample data so ScreenCaptureKit's internal buffer pool is never retained.
    private static func clonePCMSampleBuffer(_ source: CMSampleBuffer) -> CMSampleBuffer? {
        guard let formatDesc = CMSampleBufferGetFormatDescription(source),
              let sourceBlock = CMSampleBufferGetDataBuffer(source) else {
            return nil
        }

        let length = CMBlockBufferGetDataLength(sourceBlock)
        guard length > 0 else { return nil }

        var destBlock: CMBlockBuffer?
        let createStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: length,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: length,
            flags: 0,
            blockBufferOut: &destBlock
        )
        guard createStatus == kCMBlockBufferNoErr, let destBlock else { return nil }
        guard CMBlockBufferAssureBlockMemory(destBlock) == kCMBlockBufferNoErr else { return nil }

        let tempStorage = UnsafeMutableRawPointer.allocate(byteCount: length, alignment: 16)
        defer { tempStorage.deallocate() }

        guard CMBlockBufferCopyDataBytes(sourceBlock, atOffset: 0, dataLength: length, destination: tempStorage) == kCMBlockBufferNoErr,
              CMBlockBufferReplaceDataBytes(with: tempStorage, blockBuffer: destBlock, offsetIntoDestination: 0, dataLength: length) == kCMBlockBufferNoErr else {
            return nil
        }

        let numSamples = CMSampleBufferGetNumSamples(source)
        let pts = CMSampleBufferGetPresentationTimeStamp(source)

        var cloned: CMSampleBuffer?
        let status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: destBlock,
            formatDescription: formatDesc,
            sampleCount: numSamples,
            presentationTimeStamp: pts,
            packetDescriptions: nil,
            sampleBufferOut: &cloned
        )
        guard status == noErr else { return nil }
        return cloned
    }
}
