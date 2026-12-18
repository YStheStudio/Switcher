import CoreMedia
import Foundation

struct EncodedVideoFrame: @unchecked Sendable {
    let sampleBuffer: CMSampleBuffer
    let pts: CMTime
    let isKeyframe: Bool
    let byteSize: Int
}

struct BufferedAudioChunk: @unchecked Sendable {
    let sampleBuffer: CMSampleBuffer
    let pts: CMTime
    let duration: CMTime
    let byteSize: Int
}

struct MediaSnapshot: @unchecked Sendable {
    let videoFrames: [EncodedVideoFrame]
    let audioChunks: [BufferedAudioChunk]
    let startPTS: CMTime
    let endPTS: CMTime
    let actualDuration: Double
    let videoFormatDescription: CMFormatDescription?

    var isEmpty: Bool {
        videoFrames.isEmpty
    }
}

struct BufferStats: Sendable {
    let bufferedSeconds: Double
    let estimatedBytes: Int
    let videoFrameCount: Int
    let audioChunkCount: Int
}

/// Thread-safe rolling ring buffer that keeps encoded video frames and PCM audio chunks
/// within a configured retention window, always anchored on a leading video keyframe.
final class RollingMediaBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var videoFrames: [EncodedVideoFrame] = []
    private var audioChunks: [BufferedAudioChunk] = []
    private var totalVideoBytes = 0
    private var totalAudioBytes = 0

    private var maxRetentionSeconds: Double
    private let maxMemoryBytes: Int

    init(maxRetentionSeconds: Double = 33.0, maxMemoryBytes: Int = 1_024 * 1024 * 1024) {
        self.maxRetentionSeconds = max(maxRetentionSeconds, 10.0)
        self.maxMemoryBytes = maxMemoryBytes
    }

    func updateRetentionSeconds(_ clipDurationSeconds: Double) {
        lock.lock()
        // Keep a small margin above requested clip duration so the preceding keyframe stays available
        self.maxRetentionSeconds = max(clipDurationSeconds + 3.0, 10.0)
        if let latestPTS = videoFrames.last?.pts {
            pruneLocked(latestPTS: latestPTS)
        }
        lock.unlock()
    }

    func clear() {
        lock.lock()
        videoFrames.removeAll(keepingCapacity: false)
        audioChunks.removeAll(keepingCapacity: false)
        totalVideoBytes = 0
        totalAudioBytes = 0
        lock.unlock()
    }

    func appendVideo(_ sampleBuffer: CMSampleBuffer, isKeyframe: Bool) {
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid else { return }

        let byteSize: Int
        if let block = CMSampleBufferGetDataBuffer(sampleBuffer) {
            byteSize = CMBlockBufferGetDataLength(block)
        } else {
            byteSize = 0
        }

        let frame = EncodedVideoFrame(
            sampleBuffer: sampleBuffer,
            pts: pts,
            isKeyframe: isKeyframe,
            byteSize: byteSize
        )

        lock.lock()
        if let lastPTS = videoFrames.last?.pts, pts < lastPTS {
            // Clock reset (e.g. stream restart); reset buffer to maintain monotonic timestamps
            videoFrames.removeAll(keepingCapacity: true)
            audioChunks.removeAll(keepingCapacity: true)
            totalVideoBytes = 0
            totalAudioBytes = 0
        }

        videoFrames.append(frame)
        totalVideoBytes += byteSize
        pruneLocked(latestPTS: pts)
        lock.unlock()
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid else { return }

        let duration = CMSampleBufferGetDuration(sampleBuffer)
        let validDuration = duration.isValid ? duration : .zero
        let byteSize: Int
        if let block = CMSampleBufferGetDataBuffer(sampleBuffer) {
            byteSize = CMBlockBufferGetDataLength(block)
        } else {
            byteSize = 0
        }

        let chunk = BufferedAudioChunk(
            sampleBuffer: sampleBuffer,
            pts: pts,
            duration: validDuration,
            byteSize: byteSize
        )

        lock.lock()
        if let lastPTS = audioChunks.last?.pts, pts < lastPTS {
            audioChunks.removeAll(keepingCapacity: true)
            totalAudioBytes = 0
        }
        audioChunks.append(chunk)
        totalAudioBytes += byteSize
        lock.unlock()
    }

    func stats() -> BufferStats {
        lock.lock()
        defer { lock.unlock() }

        let duration: Double
        if let first = videoFrames.first?.pts, let last = videoFrames.last?.pts {
            duration = max(0, (last - first).seconds)
        } else {
            duration = 0
        }

        return BufferStats(
            bufferedSeconds: duration,
            estimatedBytes: totalVideoBytes + totalAudioBytes,
            videoFrameCount: videoFrames.count,
            audioChunkCount: audioChunks.count
        )
    }

    func snapshot(clipDurationSeconds: Double) -> MediaSnapshot {
        lock.lock()
        defer { lock.unlock() }

        guard let latestPTS = videoFrames.last?.pts else {
            return MediaSnapshot(
                videoFrames: [],
                audioChunks: [],
                startPTS: .invalid,
                endPTS: .invalid,
                actualDuration: 0,
                videoFormatDescription: nil
            )
        }

        let targetStart = CMTimeSubtract(
            latestPTS,
            CMTime(seconds: max(1.0, clipDurationSeconds), preferredTimescale: 600)
        )

        // Start on the latest keyframe at or before targetStart so the clip covers at least clipDurationSeconds
        // (or from the earliest keyframe if the buffer hasn't filled that long yet).
        let startIndex: Int
        if let exactOrEarlier = videoFrames.lastIndex(where: { $0.isKeyframe && $0.pts <= targetStart }) {
            startIndex = exactOrEarlier
        } else if let firstKeyframe = videoFrames.firstIndex(where: { $0.isKeyframe }) {
            startIndex = firstKeyframe
        } else {
            return MediaSnapshot(
                videoFrames: [],
                audioChunks: [],
                startPTS: .invalid,
                endPTS: .invalid,
                actualDuration: 0,
                videoFormatDescription: nil
            )
        }

        let slicedVideo = Array(videoFrames[startIndex...])
        let startPTS = slicedVideo[0].pts
        let slicedAudio = audioChunks.filter { $0.pts >= startPTS && $0.pts <= latestPTS }
        let formatDescription = CMSampleBufferGetFormatDescription(slicedVideo[0].sampleBuffer)
        let actualDuration = max(0, (latestPTS - startPTS).seconds)

        return MediaSnapshot(
            videoFrames: slicedVideo,
            audioChunks: slicedAudio,
            startPTS: startPTS,
            endPTS: latestPTS,
            actualDuration: actualDuration,
            videoFormatDescription: formatDescription
        )
    }

    private func pruneLocked(latestPTS: CMTime) {
        let cutoff = CMTimeSubtract(
            latestPTS,
            CMTime(seconds: maxRetentionSeconds, preferredTimescale: 600)
        )

        if let keepKeyframeIndex = videoFrames.lastIndex(where: { $0.isKeyframe && $0.pts <= cutoff }),
           keepKeyframeIndex > 0 {
            let removed = videoFrames[0..<keepKeyframeIndex]
            for frame in removed {
                totalVideoBytes -= frame.byteSize
            }
            videoFrames.removeFirst(keepKeyframeIndex)
        }

        // Enforce memory cap by advancing to newer keyframes if necessary
        while (totalVideoBytes + totalAudioBytes) > maxMemoryBytes, videoFrames.count > 1 {
            if let nextKeyframe = videoFrames.dropFirst().firstIndex(where: { $0.isKeyframe }) {
                for frame in videoFrames[0..<nextKeyframe] {
                    totalVideoBytes -= frame.byteSize
                }
                videoFrames.removeFirst(nextKeyframe)
            } else {
                break
            }
        }

        if let earliestVideoPTS = videoFrames.first?.pts {
            if let firstKeepAudio = audioChunks.firstIndex(where: {
                CMTimeAdd($0.pts, $0.duration) >= earliestVideoPTS
            }) {
                if firstKeepAudio > 0 {
                    for chunk in audioChunks[0..<firstKeepAudio] {
                        totalAudioBytes -= chunk.byteSize
                    }
                    audioChunks.removeFirst(firstKeepAudio)
                }
            } else if !audioChunks.isEmpty {
                audioChunks.removeAll(keepingCapacity: true)
                totalAudioBytes = 0
            }
        }
    }
}
