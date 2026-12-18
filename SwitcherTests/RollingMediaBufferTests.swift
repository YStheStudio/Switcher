import CoreMedia
import Foundation
import XCTest
@testable import Switcher

final class RollingMediaBufferTests: XCTestCase {
    func testEmptyBufferSnapshotIsEmpty() {
        let buffer = RollingMediaBuffer(maxRetentionSeconds: 33)
        let snapshot = buffer.snapshot(clipDurationSeconds: 30)
        XCTAssertTrue(snapshot.isEmpty)
        XCTAssertEqual(snapshot.actualDuration, 0)
    }

    func testSnapshotSlicesFromPrecedingKeyframe() throws {
        let buffer = RollingMediaBuffer(maxRetentionSeconds: 60)

        // Append 40 seconds of frames at 1 fps; keyframes every 5s (0, 5, 10, ..., 35)
        for sec in 0...40 {
            let isKey = (sec % 5 == 0)
            let sb = try makeDummyVideoSampleBuffer(seconds: Double(sec), byteCount: 1024)
            buffer.appendVideo(sb, isKeyframe: isKey)
        }

        // Request last 12 seconds from t=40 -> targetStart = 28 -> preceding keyframe at t=25
        let snapshot = buffer.snapshot(clipDurationSeconds: 12)
        XCTAssertFalse(snapshot.isEmpty)
        XCTAssertEqual(snapshot.startPTS.seconds, 25.0, accuracy: 0.01)
        XCTAssertEqual(snapshot.endPTS.seconds, 40.0, accuracy: 0.01)
        XCTAssertEqual(snapshot.actualDuration, 15.0, accuracy: 0.01)
        XCTAssertEqual(snapshot.videoFrames.count, 16)
        XCTAssertTrue(snapshot.videoFrames.first?.isKeyframe == true)
    }

    func testSnapshotReturnsAvailableFramesWhenBufferShorterThanRequested() throws {
        let buffer = RollingMediaBuffer(maxRetentionSeconds: 33)

        for sec in 0...10 {
            let sb = try makeDummyVideoSampleBuffer(seconds: Double(sec), byteCount: 512)
            buffer.appendVideo(sb, isKeyframe: sec % 2 == 0)
        }

        let snapshot = buffer.snapshot(clipDurationSeconds: 30)
        XCTAssertEqual(snapshot.startPTS.seconds, 0.0, accuracy: 0.01)
        XCTAssertEqual(snapshot.endPTS.seconds, 10.0, accuracy: 0.01)
        XCTAssertEqual(snapshot.videoFrames.count, 11)
    }

    func testPruningRemovesOldKeyframesAndAlignsAudio() throws {
        let buffer = RollingMediaBuffer(maxRetentionSeconds: 10)

        for sec in 0...25 {
            let videoSB = try makeDummyVideoSampleBuffer(seconds: Double(sec), byteCount: 1000)
            buffer.appendVideo(videoSB, isKeyframe: sec % 5 == 0)

            let audioSB = try makeDummyAudioSampleBuffer(seconds: Double(sec), durationSeconds: 1.0, byteCount: 200)
            buffer.appendAudio(audioSB)
        }

        // Latest PTS = 25, retention = 10 -> cutoff = 15 -> kept keyframe = 15
        let stats = buffer.stats()
        XCTAssertEqual(stats.bufferedSeconds, 10.0, accuracy: 0.01)
        XCTAssertEqual(stats.videoFrameCount, 11) // 15..25

        let snapshot = buffer.snapshot(clipDurationSeconds: 10)
        XCTAssertEqual(snapshot.startPTS.seconds, 15.0, accuracy: 0.01)
        XCTAssertTrue(snapshot.audioChunks.allSatisfy { $0.pts.seconds >= 15.0 })
    }

    func testClockResetClearsOlderFrames() throws {
        let buffer = RollingMediaBuffer(maxRetentionSeconds: 30)

        for sec in 10...15 {
            let sb = try makeDummyVideoSampleBuffer(seconds: Double(sec), byteCount: 512)
            buffer.appendVideo(sb, isKeyframe: sec == 10)
        }

        // Jump backwards to t=1
        let resetSB = try makeDummyVideoSampleBuffer(seconds: 1.0, byteCount: 512)
        buffer.appendVideo(resetSB, isKeyframe: true)

        let stats = buffer.stats()
        XCTAssertEqual(stats.videoFrameCount, 1)
    }

    // MARK: - Helpers

    private func makeDummyVideoSampleBuffer(seconds: Double, byteCount: Int) throws -> CMSampleBuffer {
        var formatDesc: CMVideoFormatDescription?
        let fmtStatus = CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: kCMVideoCodecType_H264,
            width: 1920,
            height: 1080,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        )
        XCTAssertEqual(fmtStatus, noErr)
        let format = try XCTUnwrap(formatDesc)

        var blockBuffer: CMBlockBuffer?
        let blockStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        XCTAssertEqual(blockStatus, kCMBlockBufferNoErr)
        let block = try XCTUnwrap(blockBuffer)
        XCTAssertEqual(CMBlockBufferAssureBlockMemory(block), kCMBlockBufferNoErr)

        var timing = CMSampleTimingInfo(
            duration: CMTime(seconds: 1.0, preferredTimescale: 600),
            presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 600),
            decodeTimeStamp: .invalid
        )
        var sampleSize = byteCount
        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: format,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        XCTAssertEqual(sbStatus, noErr)
        return try XCTUnwrap(sampleBuffer)
    }

    private func makeDummyAudioSampleBuffer(seconds: Double, durationSeconds: Double, byteCount: Int) throws -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )

        var formatDesc: CMAudioFormatDescription?
        let fmtStatus = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        )
        XCTAssertEqual(fmtStatus, noErr)
        let format = try XCTUnwrap(formatDesc)

        var blockBuffer: CMBlockBuffer?
        let blockStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        XCTAssertEqual(blockStatus, kCMBlockBufferNoErr)
        let block = try XCTUnwrap(blockBuffer)
        XCTAssertEqual(CMBlockBufferAssureBlockMemory(block), kCMBlockBufferNoErr)

        var timing = CMSampleTimingInfo(
            duration: CMTime(seconds: durationSeconds, preferredTimescale: 48_000),
            presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 48_000),
            decodeTimeStamp: .invalid
        )
        var sampleSize = 8
        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: format,
            sampleCount: byteCount / 8,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        XCTAssertEqual(sbStatus, noErr)
        return try XCTUnwrap(sampleBuffer)
    }
}
