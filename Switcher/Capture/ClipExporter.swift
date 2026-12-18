import AppKit
import AVFoundation
import CoreMedia
import Foundation

struct SavedClip: Identifiable, @unchecked Sendable {
    let id = UUID()
    let url: URL
    let createdAt: Date
    let durationSeconds: Double
    let fileSizeBytes: Int64
    let thumbnail: NSImage?

    var filename: String {
        url.lastPathComponent
    }
}

enum ClipExportError: LocalizedError {
    case emptyBuffer
    case missingVideoFormat
    case writerSetupFailed(String)
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyBuffer:
            return String(localized: "No captured frames are in the buffer yet. Wait a moment and try again.")
        case .missingVideoFormat:
            return String(localized: "Video format description is unavailable.")
        case .writerSetupFailed(let message):
            return String(localized: "Could not prepare video writer: \(message)")
        case .exportFailed(let message):
            return String(localized: "Failed to export clip: \(message)")
        }
    }
}

enum ClipExporter {
    static func export(snapshot: MediaSnapshot, toDirectory directoryURL: URL) async throws -> SavedClip {
        guard !snapshot.isEmpty else {
            throw ClipExportError.emptyBuffer
        }
        guard let videoFormat = snapshot.videoFormatDescription else {
            throw ClipExportError.missingVideoFormat
        }

        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let destinationURL = uniqueClipURL(in: directoryURL, date: Date())
        let tempURL = fileManager.temporaryDirectory
            .appendingPathComponent("Switcher_\(UUID().uuidString)")
            .appendingPathExtension("mp4")

        defer {
            try? fileManager.removeItem(at: tempURL)
        }

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: tempURL, fileType: .mp4)
        } catch {
            throw ClipExportError.writerSetupFailed(error.localizedDescription)
        }

        let videoInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: nil,
            sourceFormatHint: videoFormat
        )
        videoInput.expectsMediaDataInRealTime = false

        guard writer.canAdd(videoInput) else {
            throw ClipExportError.writerSetupFailed("Cannot add passthrough video track.")
        }
        writer.add(videoInput)

        let validAudioChunks = snapshot.audioChunks.filter { $0.pts >= snapshot.startPTS }
        var audioInput: AVAssetWriterInput?
        if let firstAudio = validAudioChunks.first,
           let audioFormat = CMSampleBufferGetFormatDescription(firstAudio.sampleBuffer) {
            let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(audioFormat)?.pointee
            let sampleRate = asbd?.mSampleRate ?? 48_000
            let channels = Int(asbd?.mChannelsPerFrame ?? 2)

            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: max(1, min(channels, 2)),
                AVEncoderBitRateKey: 192_000
            ]
            let input = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: audioSettings,
                sourceFormatHint: audioFormat
            )
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            }
        }

        guard writer.startWriting() else {
            throw ClipExportError.writerSetupFailed(writer.error?.localizedDescription ?? "Unknown writer error")
        }
        writer.startSession(atSourceTime: snapshot.startPTS)

        try await writeSamples(
            writer: writer,
            videoInput: videoInput,
            videoFrames: snapshot.videoFrames,
            audioInput: audioInput,
            audioChunks: validAudioChunks
        )

        if writer.status == .failed {
            throw ClipExportError.exportFailed(writer.error?.localizedDescription ?? "Unknown export error")
        }

        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        try fileManager.moveItem(at: tempURL, to: destinationURL)

        let attributes = try? fileManager.attributesOfItem(atPath: destinationURL.path)
        let fileSize = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let thumbnail = await generateThumbnail(for: destinationURL, duration: snapshot.actualDuration)

        return SavedClip(
            url: destinationURL,
            createdAt: Date(),
            durationSeconds: snapshot.actualDuration,
            fileSizeBytes: fileSize,
            thumbnail: thumbnail
        )
    }

    private static func writeSamples(
        writer: AVAssetWriter,
        videoInput: AVAssetWriterInput,
        videoFrames: [EncodedVideoFrame],
        audioInput: AVAssetWriterInput?,
        audioChunks: [BufferedAudioChunk]
    ) async throws {
        final class FeedState<T>: @unchecked Sendable {
            var index = 0
            let items: [T]
            init(_ items: [T]) { self.items = items }
        }

        let boxWriter = UncheckedSendableBox(writer)
        let boxVideoInput = UncheckedSendableBox(videoInput)
        let boxAudioInput = audioInput.map { UncheckedSendableBox($0) }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let group = DispatchGroup()

            group.enter()
            let videoQueue = DispatchQueue(label: "com.switchcapture.export.video")
            let videoState = FeedState(videoFrames)
            boxVideoInput.value.requestMediaDataWhenReady(on: videoQueue) {
                while boxVideoInput.value.isReadyForMoreMediaData {
                    if videoState.index >= videoState.items.count {
                        boxVideoInput.value.markAsFinished()
                        group.leave()
                        return
                    }
                    let frame = videoState.items[videoState.index]
                    videoState.index += 1
                    _ = boxVideoInput.value.append(frame.sampleBuffer)
                }
            }

            if let boxAudio = boxAudioInput {
                group.enter()
                let audioQueue = DispatchQueue(label: "com.switchcapture.export.audio")
                let audioState = FeedState(audioChunks)
                boxAudio.value.requestMediaDataWhenReady(on: audioQueue) {
                    while boxAudio.value.isReadyForMoreMediaData {
                        if audioState.index >= audioState.items.count {
                            boxAudio.value.markAsFinished()
                            group.leave()
                            return
                        }
                        let chunk = audioState.items[audioState.index]
                        audioState.index += 1
                        _ = boxAudio.value.append(chunk.sampleBuffer)
                    }
                }
            }

            group.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                boxWriter.value.finishWriting {
                    continuation.resume()
                }
            }
        }
    }

    private static func generateThumbnail(for url: URL, duration: Double) async -> NSImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 360, height: 202)
        let targetSeconds = max(0, duration - 0.5)
        let time = CMTime(seconds: targetSeconds, preferredTimescale: 600)

        return await withCheckedContinuation { continuation in
            generator.generateCGImageAsynchronously(for: time) { cgImage, _, _ in
                if let cgImage {
                    continuation.resume(returning: NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    static func uniqueClipURL(in directory: URL, date: Date) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let baseName = "Switcher_\(formatter.string(from: date))"

        var candidate = directory.appendingPathComponent(baseName).appendingPathExtension("mp4")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(baseName)-\(counter)").appendingPathExtension("mp4")
            counter += 1
        }
        return candidate
    }
}

private struct UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
