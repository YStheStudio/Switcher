import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import XCTest
@testable import Switcher

final class PipelineIntegrationTests: XCTestCase {
    func testVideoEncoderToBufferToClipExporterProducesValidMP4() async throws {
        let buffer = RollingMediaBuffer(maxRetentionSeconds: 10)
        let encoder = VideoEncoder()

        let encodedExpectation = expectation(description: "Frames encoded")
        encodedExpectation.expectedFulfillmentCount = 5
        encoder.onEncodedFrame = { sampleBuffer, isKeyframe in
            buffer.appendVideo(sampleBuffer, isKeyframe: isKeyframe)
            encodedExpectation.fulfill()
        }

        for index in 0..<5 {
            let pixelBuffer = try makeTestPixelBuffer(width: 320, height: 180)
            let pts = CMTime(value: CMTimeValue(index * 100), timescale: 600)
            let duration = CMTime(value: 100, timescale: 600)
            encoder.encode(
                pixelBuffer: pixelBuffer,
                presentationTimeStamp: pts,
                duration: duration,
                fps: 30,
                codec: .h264
            )
        }

        encoder.invalidate()
        await fulfillment(of: [encodedExpectation], timeout: 5.0)

        let snapshot = buffer.snapshot(clipDurationSeconds: 5)
        XCTAssertFalse(snapshot.isEmpty)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SwitcherExportTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let saved = try await ClipExporter.export(snapshot: snapshot, toDirectory: tempDir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.url.path))
        XCTAssertGreaterThan(saved.fileSizeBytes, 0)

        let asset = AVURLAsset(url: saved.url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(videoTracks.count, 1)
    }

    private func makeTestPixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            attrs as CFDictionary,
            &pixelBuffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        return try XCTUnwrap(pixelBuffer)
    }
}
