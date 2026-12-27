import Foundation
import XCTest
@testable import PlayIPAKit
#if os(macOS)
import AppKit
import AVFoundation
import CoreVideo
import CoreImage
#endif

final class GuestVideoPlaybackTests:XCTestCase {
    func testMovieStructure() throws {
        let source = URL(fileURLWithPath:#filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/Frames.mp4")
        let original = try Data(contentsOf:source)
        try GuestMP4.validate(original)
        XCTAssertThrowsError(try GuestMP4.validate(original.dropLast()))
        var external = original
        let reference = try XCTUnwrap(external.range(of:Data("url ".utf8)))
        external[reference.upperBound+3] = 0
        XCTAssertThrowsError(try GuestMP4.validate(external))
    }

    #if os(macOS)
    @MainActor
    func testSavedMoviePlayback() async throws {
        guard let path = ProcessInfo.processInfo.environment["FRAMES_IPA"] else {
            throw XCTSkip("Run the Frames workflow with its own UIKit sample")
        }
        let source = URL(fileURLWithPath:path)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let library = Library(root:root)
        let entry = try library.add(source)
        XCTAssertEqual(entry.bundle,"example.frames")
        let saved = library.folder(entry.id).appendingPathComponent("app.ipa")
        XCTAssertEqual(try Data(contentsOf:saved),try Data(contentsOf:source))
        let frame = try library.run(entry,input:0)
        let session = try XCTUnwrap(frame.session)
        let screen = try XCTUnwrap(frame.screen)
        let button = try XCTUnwrap(screen.labels.compactMap { $0.button }.first)
        let surface = try XCTUnwrap(screen.labels.first { $0.video != nil })
        XCTAssertEqual(surface.rect,[35,260,320,180])
        let video = try XCTUnwrap(surface.video)
        XCTAssertEqual(video.rate,1)
        XCTAssertTrue(video.muted)
        let paused = try await session.tap(button)
        let pauseRequest = try XCTUnwrap(paused.screen?.labels.compactMap { $0.video }.first)
        XCTAssertEqual(pauseRequest.rate,0)
        XCTAssertTrue(paused.screen?.labels.contains { $0.text == "Resume" } == true)
        let resumed = try await session.tap(button)
        let resumeRequest = try XCTUnwrap(resumed.screen?.labels.compactMap { $0.video }.first)
        XCTAssertEqual(resumeRequest.rate,1)
        XCTAssertTrue(resumed.screen?.labels.contains { $0.text == "Pause" } == true)

        let playback = GuestVideoPlayback()
        defer { playback.stop() }
        try playback.update(pauseRequest)
        let item = try XCTUnwrap(playback.player.currentItem)
        let temporary = try XCTUnwrap((item.asset as? AVURLAsset)?.url)
        XCTAssertTrue(temporary.isFileURL)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:Int(kCVPixelFormatType_32BGRA)
        ])
        item.add(output)
        try playback.update(resumeRequest)
        XCTAssertTrue(playback.player.currentItem === item)
        XCTAssertTrue(playback.player.isMuted)
        let context = CIContext(options:[.useSoftwareRenderer:true])
        var pictures = [Data](), times = [Double]()
        for _ in 0..<300 {
            try await Task.sleep(nanoseconds:50_000_000)
            if let error = item.error { throw error }
            let now = playback.player.currentTime()
            guard now.seconds.isFinite, now.seconds >= (times.last ?? -0.8)+0.8,
                  output.hasNewPixelBuffer(forItemTime:now) else { continue }
            var display = CMTime.invalid
            guard let buffer = output.copyPixelBuffer(forItemTime:now,itemTimeForDisplay:&display) else { continue }
            XCTAssertEqual(CVPixelBufferGetWidth(buffer),320)
            XCTAssertEqual(CVPixelBufferGetHeight(buffer),180)
            let image = CIImage(cvPixelBuffer:buffer)
            let cg = try XCTUnwrap(context.createCGImage(image,from:image.extent))
            let png = try XCTUnwrap(NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]))
            times.append(display.seconds)
            pictures.append(png)
            try png.write(to:source.deletingLastPathComponent().appendingPathComponent("Frames-output-\(pictures.count).png"))
            print("decoded frame",pictures.count,"player",now.seconds,"display",display.seconds,"bytes",png.count)
            if pictures.count == 3 { break }
        }
        XCTAssertEqual(pictures.count,3)
        XCTAssertEqual(Set(pictures).count,3)
        if times.count == 3 {
            XCTAssertGreaterThan(times[1]-times[0],0.65)
            XCTAssertGreaterThan(times[2]-times[1],0.65)
        }
        try playback.update(pauseRequest)
        XCTAssertEqual(playback.player.rate,0)
        playback.stop()
        XCTAssertNil(playback.player.currentItem)
        XCTAssertFalse(FileManager.default.fileExists(atPath:temporary.path))
    }
    #endif
}
