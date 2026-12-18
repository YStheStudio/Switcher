import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// Hardware-accelerated real-time video encoder producing monotonically ordered
/// H.264/HEVC frames (no B-frames) for zero-reencode ring buffer export.
final class VideoEncoder: @unchecked Sendable {
    private let lock = NSLock()
    private var session: VTCompressionSession?
    private var configuredWidth: Int = 0
    private var configuredHeight: Int = 0
    private var configuredFPS: Int = 0
    private var configuredCodec: VideoCodecOption = .h264

    var onEncodedFrame: (@Sendable (CMSampleBuffer, Bool) -> Void)?

    deinit {
        invalidate()
    }

    func invalidate() {
        lock.lock()
        let currentSession = session
        session = nil
        configuredWidth = 0
        configuredHeight = 0
        lock.unlock()

        if let currentSession {
            VTCompressionSessionCompleteFrames(currentSession, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(currentSession)
        }
    }

    func encode(
        pixelBuffer: CVPixelBuffer,
        presentationTimeStamp: CMTime,
        duration: CMTime,
        fps: Int,
        codec: VideoCodecOption
    ) {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else { return }

        lock.lock()
        let needsRebuild = (session == nil ||
                            configuredWidth != width ||
                            configuredHeight != height ||
                            configuredFPS != fps ||
                            configuredCodec != codec)

        if needsRebuild {
            rebuildSessionLocked(width: width, height: height, fps: fps, codec: codec)
        }

        guard let activeSession = session else {
            lock.unlock()
            return
        }
        lock.unlock()

        var infoFlags = VTEncodeInfoFlags()
        let status = VTCompressionSessionEncodeFrame(
            activeSession,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: presentationTimeStamp,
            duration: duration,
            frameProperties: nil,
            sourceFrameRefcon: nil,
            infoFlagsOut: &infoFlags
        )

        if status == kVTInvalidSessionErr {
            lock.lock()
            rebuildSessionLocked(width: width, height: height, fps: fps, codec: codec)
            lock.unlock()
        }
    }

    private func rebuildSessionLocked(width: Int, height: Int, fps: Int, codec: VideoCodecOption) {
        if let old = session {
            VTCompressionSessionInvalidate(old)
            session = nil
        }

        let codecType: CMVideoCodecType = (codec == .hevc) ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264
        let refcon = Unmanaged.passUnretained(self).toOpaque()

        var newSession: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(width),
            height: Int32(height),
            codecType: codecType,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: Self.compressionOutputCallback,
            refcon: refcon,
            compressionSessionOut: &newSession
        )

        guard status == noErr, let created = newSession else {
            return
        }

        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: fps as CFNumber)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: fps as CFNumber)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: 1.0 as CFNumber)

        let bitrate = Self.recommendedBitrate(width: width, height: height, fps: fps, codec: codec)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)

        switch codec {
        case .h264:
            VTSessionSetProperty(created, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_High_AutoLevel)
        case .hevc:
            VTSessionSetProperty(created, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_HEVC_Main_AutoLevel)
        }

        VTCompressionSessionPrepareToEncodeFrames(created)

        session = created
        configuredWidth = width
        configuredHeight = height
        configuredFPS = fps
        configuredCodec = codec
    }

    private static func recommendedBitrate(width: Int, height: Int, fps: Int, codec: VideoCodecOption) -> Int {
        let pixels = Double(width * height)
        let baseBitsPerPixel = codec == .hevc ? 0.08 : 0.12
        let raw = Int(pixels * Double(fps) * baseBitsPerPixel)
        return min(max(raw, 4_000_000), 30_000_000)
    }

    private static let compressionOutputCallback: VTCompressionOutputCallback = {
        outputCallbackRefCon, _, status, _, sampleBuffer in
        guard status == noErr,
              let outputCallbackRefCon,
              let sampleBuffer,
              CMSampleBufferDataIsReady(sampleBuffer) else {
            return
        }

        let encoder = Unmanaged<VideoEncoder>.fromOpaque(outputCallbackRefCon).takeUnretainedValue()
        let isKeyframe = VideoEncoder.isKeyframeSample(sampleBuffer)
        encoder.onEncodedFrame?(sampleBuffer, isKeyframe)
    }

    private static func isKeyframeSample(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
              let first = attachments.first else {
            return true
        }
        let notSync = first[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
        return !notSync
    }
}
