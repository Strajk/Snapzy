//
//  VideoEditorFrameGrabTests.swift
//  SnapzyTests
//
//  Copy / Save / Annotate Frame: the grabbed picture is the displayed frame and the exported frame.
//

import AppKit
import AVFoundation
import Carbon.HIToolbox
import XCTest
@testable import Snapzy

@MainActor
final class VideoEditorFrameGrabTests: XCTestCase {
  private var directory: URL!
  private var sidecars: [URL] = []

  override func setUp() async throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("SnapzyTests_FrameGrab_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  override func tearDown() async throws {
    for url in sidecars { try? FileManager.default.removeItem(at: url) }
    try? FileManager.default.removeItem(at: directory)
  }

  // MARK: - Displayed frame

  func testGrabsTheDisplayedFrameIncludingFirstAndLast() async throws {
    let state = try await makeState()
    for (seconds, expected) in [(0.0, 0), (1.0 / 30, 1), (0.99, 29), (1.0, 30), (2.95, 88), (3.0, 89)] {
      try await assertDisplayedFrame(state, at: seconds, is: expected)
    }
  }

  func testGrabsTheDisplayedFrameAfterOffGridTrimsAndReorder() async throws {
    let state = try await makeState()
    // Cuts between frames, so rounding either way would show.
    let cut = try XCTUnwrap(state.splitClip(atTimeline: 1.517))
    state.updateClip(id: cut.first, sourceStart: 0.513)
    state.updateClip(id: cut.second, sourceEnd: 2.489)
    state.moveClip(id: cut.second, toIndex: 0)
    let placements = state.placements
    for placement in placements {
      for offset in [0, 0.0334, placement.clip.duration / 2, placement.clip.duration - 0.004] {
        try await assertDisplayedFrame(state, at: placement.activeStart + offset)
      }
    }
  }

  func testGrabsTheDisplayedFrameInSpeedSegments() async throws {
    let state = try await makeState()
    state.addSpeed(range: 0.5 ... 1.5, rate: 2)
    state.addSpeed(range: 1.8 ... 2.6, rate: 0.5)
    for seconds in [0.0, 0.4, 0.5, 0.7334, 1.2, 1.5, 1.9, 2.25, 2.6, 3.0] {
      try await assertDisplayedFrame(state, at: seconds)
    }
  }

  func testManyCutsDoNotDriftAwayFromTheDisplayedFrame() async throws {
    let state = try await makeState()
    // Every clip length rounds to 1/600 s when the composition is built.
    for time in stride(from: 0.1207, to: 2.8, by: 0.1207) { _ = state.splitClip(atTimeline: time) }
    XCTAssertGreaterThan(state.clips.count, 15)
    for seconds in [1.4, 2.5, 2.9] { try await assertDisplayedFrame(state, at: seconds) }
  }

  // MARK: - Exported frame

  func testPlainExportFrameMatches() async throws {
    let state = try await makeState()
    state.setTrimStart(CMTime(seconds: 0.4, preferredTimescale: 600))
    let exported = try await exportedFrames(state)
    for seconds in [0.4, 1.0, 2.0] {
      try await assertGrab(state, at: seconds, matches: exported)
    }
  }

  func testScaledExportFrameMatches() async throws {
    let state = try await makeState()
    state.exportSettings.dimensionPreset = .percent50
    let exported = try await exportedFrames(state)
    let image = try await assertGrab(state, at: 1.5, matches: exported)
    XCTAssertEqual(CGSize(width: image.width, height: image.height), CGSize(width: 320, height: 180))
  }

  /// The whole recipe at once: order, trims, speed, zoom, Follow Mouse, background, captions, text, cursor and camera.
  func testFullyEditedExportFrameMatches() async throws {
    let state = try await makeState(studio: true)
    XCTAssertTrue(state.hasEditableCursor)
    XCTAssertTrue(state.hasEditableCamera)
    let cut = try XCTUnwrap(state.splitClip(atTimeline: 1.5))
    state.updateClip(id: cut.first, sourceStart: 0.3)
    state.moveClip(id: cut.second, toIndex: 0)
    state.addSpeed(range: 0.6 ... 1.4, rate: 2)
    state.zoomSegments = [
      ZoomSegment(startTime: 0.1, duration: 1, zoomLevel: 1.8, zoomCenter: CGPoint(x: 0.3, y: 0.4)),
      ZoomSegment(startTime: 1.5, duration: 1.1, zoomLevel: 2, zoomType: .auto),
    ]
    state.backgroundStyle = .gradient(.bluePurple)
    state.backgroundPadding = 40
    state.backgroundCornerRadius = 12
    state.captions = VideoEditorCaptions(segments: [CaptionSegment(sourceRange: 0 ... 3, text: "Caption")])
    state.textOverlays = [VideoEditorTextOverlay(text: "Title", startTime: 0, duration: 2.6, normalizedY: 0.2)]

    let exported = try await exportedFrames(state)
    for seconds in [0.0, 0.5, 1.0, 1.6, 2.1, 2.6] {
      try await assertGrab(state, at: seconds, matches: exported)
    }
  }

  // MARK: - Black screen

  func testGapGrabsBlackAndItsEdgesGrabTheClips() async throws {
    let state = try await makeState()
    let cut = try XCTUnwrap(state.splitClip(atTimeline: 1))
    state.moveClipOnTimeline(id: cut.second, toActiveStart: 2)
    let gap = try await grab(state, at: 1.5)
    XCTAssertLessThan(NumberedFrameMovie.difference(gap, try solidBlack(like: gap)), 2)
    let after = try await grab(state, at: 2)
    XCTAssertEqual(NumberedFrameMovie.number(in: after), 30)
    let before = try await grab(state, at: 0.99)
    XCTAssertEqual(NumberedFrameMovie.number(in: before), 29)
  }

  // MARK: - Time mapping

  func testCompositionTimePicksTheNearestUseOfTheSameFootage() {
    let time = { CMTime(value: $0, timescale: 600) }
    let mappings = [
      CMTimeMapping(source: CMTimeRange(start: time(0), duration: time(600)), target: CMTimeRange(start: time(0), duration: time(600))),
      CMTimeMapping(source: CMTimeRange(start: time(0), duration: time(600)), target: CMTimeRange(start: time(600), duration: time(300))),
    ]
    let first = VideoEditorFrameRenderer.compositionTime(ofSource: time(300), near: 0.4, in: mappings)
    let second = VideoEditorFrameRenderer.compositionTime(ofSource: time(300), near: 1.3, in: mappings)
    XCTAssertEqual(first?.seconds ?? 0, 0.5, accuracy: 0.0001)
    XCTAssertEqual(second?.seconds ?? 0, 1.25, accuracy: 0.0001)
    XCTAssertNil(VideoEditorFrameRenderer.compositionTime(ofSource: time(900), near: 1, in: mappings))
  }

  func testTimesOnBlackEdgesMoveToTheClip() {
    let ranges = [0.9995 ..< 1.9995]
    let moved = { VideoEditorFrameRenderer.outsideBlack(CMTime(seconds: $0, preferredTimescale: 1_000_000), ranges: ranges).seconds }
    XCTAssertLessThan(moved(0.9996), 0.9995)
    XCTAssertGreaterThanOrEqual(moved(1.9994), 1.9995)
    XCTAssertEqual(moved(0.5), 0.5, accuracy: 1e-6)
  }

  // MARK: - Actions

  func testOneFrameAtATimeAndTheEditStaysUntouched() async throws {
    let state = try await makeState()
    let clips = state.clips
    var delivered: [VideoEditorFrameAction] = []
    state.frameGrabber.delivery = VideoEditorFrameDelivery { _, _, action in delivered.append(action) }
    XCTAssertTrue(state.frameGrabber.perform(.annotate))
    XCTAssertTrue(state.frameGrabber.perform(.save), "handled, but ignored while busy")
    await state.frameGrabber.task?.value
    XCTAssertEqual(delivered, [.annotate])
    XCTAssertNil(state.frameGrabber.runningAction)
    XCTAssertFalse(state.frameGrabber.showsProgress)
    XCTAssertEqual(state.clips, clips)
    XCTAssertFalse(state.canUndo)
    XCTAssertFalse(state.hasUnsavedChanges)
  }

  func testCancelDeliversNothingAndReportsNothing() async throws {
    let state = try await makeState()
    state.frameGrabber.delivery = VideoEditorFrameDelivery { _, _, _ in XCTFail("cancelled") }
    state.frameGrabber.reportFailure = { XCTFail($0) }
    state.frameGrabber.perform(.save)
    let task = state.frameGrabber.task
    state.frameGrabber.cancel()
    await task?.value
    XCTAssertNil(state.frameGrabber.runningAction)
  }

  func testFailureIsReportedAndTheNextTryRuns() async throws {
    let state = try await makeState()
    var messages: [String] = []
    state.frameGrabber.reportFailure = { messages.append($0) }
    state.frameGrabber.delivery = VideoEditorFrameDelivery { _, _, _ in throw CaptureError.saveFailed("disk full") }
    state.frameGrabber.perform(.save)
    await state.frameGrabber.task?.value
    XCTAssertEqual(messages.count, 1)
    XCTAssertTrue(messages.first?.contains("disk full") == true, messages.first ?? "")
    XCTAssertNil(state.frameGrabber.runningAction)
    XCTAssertTrue(state.frameGrabber.perform(.save))
    await state.frameGrabber.task?.value
    XCTAssertEqual(messages.count, 2)
  }

  func testGIFsAndRunningExportsLetTheShortcutPass() async throws {
    let gif = VideoEditorState(url: directory.appendingPathComponent("a.gif"))
    XCTAssertFalse(gif.frameGrabber.perform(.copy))
    let state = try await makeState()
    state.isExporting = true
    XCTAssertFalse(state.frameGrabber.perform(.copy))
  }

  func testSavedFrameUsesTheScreenshotFormatAndSRGB() async throws {
    let state = try await makeState(studio: true)
    XCTAssertEqual(state.framePixelScale, 2, "640 px recorded from 320 pt")
    let image = try await grab(state, at: 1)
    let result = await ScreenCaptureManager.shared.saveProcessedImage(
      image, to: directory, format: .png, scaleFactor: state.framePixelScale, emitCompletion: false
    )
    guard case .success(let url) = result else { return XCTFail("\(result)") }
    let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
    let saved = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    XCTAssertEqual(CGSize(width: saved.width, height: saved.height), CGSize(width: image.width, height: image.height))
    XCTAssertEqual(saved.colorSpace?.name, CGColorSpace.sRGB)
    XCTAssertEqual(properties[kCGImagePropertyDPIWidth] as? Double ?? 0, 144, accuracy: 1)
    XCTAssertLessThan(NumberedFrameMovie.difference(saved, image), 1)
  }

  // MARK: - Helpers

  private func makeState(studio: Bool = false) async throws -> VideoEditorState {
    let url = try await NumberedFrameMovie.make(in: directory, name: "\(UUID().uuidString).mov")
    var session: VideoEditorSessionData?
    if studio {
      let copy = directory.appendingPathComponent("camera-\(UUID().uuidString).mov")
      try FileManager.default.copyItem(at: url, to: copy)
      let camera = try RecordingMetadataStore.storeSidecar(from: copy, kind: .camera)
      sidecars.append(camera)
      session = VideoEditorSessionData(sourceSnapshotURL: url, recordingMetadata: RecordingMetadata(
        captureSize: CGSize(width: 320, height: 180), samplesPerSecond: 30,
        mouseSamples: (0 ... 90).map {
          let progress = Double($0) / 90
          return RecordedMouseSample(time: progress * 3, normalizedX: 0.1 + 0.8 * progress, normalizedY: 0.5, isInsideCapture: true)
        },
        cursorCapture: RecordingCursorCapture(clicks: [
          RecordedClick(time: 1, button: .left, phase: .down, normalizedX: 0.4, normalizedY: 0.5),
          RecordedClick(time: 1.1, button: .left, phase: .up, normalizedX: 0.4, normalizedY: 0.5),
        ]),
        isCursorBaked: false,
        cameraSource: RecordingCameraSource(
          fileName: camera.lastPathComponent, naturalSize: NumberedFrameMovie.size, shape: "rectangle",
          normalizedFrame: CGRect(x: 0.7, y: 0.65, width: 0.25, height: 0.25), pointSize: CGSize(width: 80, height: 45)
        )
      ))
    }
    let state = VideoEditorState(url: url, sessionData: session)
    await state.loadMetadata()
    addTeardownBlock { @MainActor in
      state.pause()
      state.cancelPendingPerformanceWork()
    }
    return state
  }

  private func grab(_ state: VideoEditorState, at seconds: TimeInterval) async throws -> CGImage {
    state.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
    try await Task.sleep(nanoseconds: 250_000_000)
    return try await grab(state)
  }

  private func grab(_ state: VideoEditorState) async throws -> CGImage {
    var image: CGImage?
    var failure: String?
    state.frameGrabber.delivery = VideoEditorFrameDelivery { grabbed, _, _ in image = grabbed }
    state.frameGrabber.reportFailure = { failure = $0 }
    XCTAssertTrue(state.frameGrabber.perform(.save))
    await state.frameGrabber.task?.value
    return try XCTUnwrap(image, failure ?? "nothing delivered")
  }

  /// Compares with what the player itself decoded for the screen, not with a second calculation.
  private func assertDisplayedFrame(
    _ state: VideoEditorState, at seconds: TimeInterval, is expected: Int? = nil,
    file: StaticString = #filePath, line: UInt = #line
  ) async throws {
    state.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
    try await Task.sleep(nanoseconds: 250_000_000)
    let item = try XCTUnwrap(state.player.currentItem, file: file, line: line)
    let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ])
    item.add(output)
    defer { item.remove(output) }
    var buffer: CVPixelBuffer?
    for _ in 0 ..< 100 where buffer == nil {
      try await Task.sleep(nanoseconds: 20_000_000)
      buffer = output.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil)
    }
    let displayed = try NumberedFrameMovie.number(in: XCTUnwrap(buffer, "player shows nothing at \(seconds)", file: file, line: line))
    let image = try await grab(state)
    let grabbed = NumberedFrameMovie.number(in: image)
    XCTAssertEqual(grabbed, displayed, "at \(seconds)", file: file, line: line)
    if let expected { XCTAssertEqual(grabbed, expected, "at \(seconds)", file: file, line: line) }
  }

  private struct ExportedFrame {
    let time: TimeInterval
    let image: CGImage
  }

  private func exportedFrames(_ state: VideoEditorState) async throws -> [ExportedFrame] {
    let url = directory.appendingPathComponent("export-\(UUID().uuidString).mov")
    try await VideoEditorExporter.exportTrimmed(state: state, to: url) { _ in }
    let asset = AVURLAsset(url: url)
    let tracks = try await asset.loadTracks(withMediaType: .video)
    let track = try XCTUnwrap(tracks.first)
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ])
    reader.add(output)
    XCTAssertTrue(reader.startReading())
    let context = CIContext(options: nil)
    var frames: [ExportedFrame] = []
    while let sample = output.copyNextSampleBuffer() {
      guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
      let image = CIImage(cvPixelBuffer: buffer)
      frames.append(ExportedFrame(
        time: CMSampleBufferGetPresentationTimeStamp(sample).seconds,
        image: try XCTUnwrap(context.createCGImage(image, from: image.extent))
      ))
    }
    return frames
  }

  /// The grab has to match the exported frame shown at that moment, and match it better than the frames around it.
  @discardableResult
  private func assertGrab(
    _ state: VideoEditorState, at seconds: TimeInterval, matches exported: [ExportedFrame],
    file: StaticString = #filePath, line: UInt = #line
  ) async throws -> CGImage {
    let image = try await grab(state, at: seconds)
    // A playhead over a trimmed edge moves to footage that plays.
    let playhead = CMTimeGetSeconds(state.currentTime)
    let sequence = try XCTUnwrap(state.playbackSequenceTime(atTimeline: playhead), file: file, line: line)
    let time = state.sequenceMap.toOutput(sequence)
    // Slack for float error only: a playhead tick is 1.7 ms and can end just before a cut.
    let index = try XCTUnwrap(exported.lastIndex { $0.time <= time + 0.0005 }, file: file, line: line)
    let frame = exported[index].image
    XCTAssertEqual(image.width, frame.width, file: file, line: line)
    XCTAssertEqual(image.height, frame.height, file: file, line: line)
    let difference = NumberedFrameMovie.difference(image, frame)
    XCTAssertLessThan(difference, 5, "at \(seconds)", file: file, line: line)
    for neighbour in [index - 2, index + 2] where exported.indices.contains(neighbour) {
      XCTAssertLessThan(
        difference, NumberedFrameMovie.difference(image, exported[neighbour].image),
        "frame \(neighbour) is closer than \(index) at \(seconds)", file: file, line: line
      )
    }
    return image
  }

  private func solidBlack(like image: CGImage) throws -> CGImage {
    let context = try XCTUnwrap(CGContext(
      data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ))
    context.setFillColor(gray: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return try XCTUnwrap(context.makeImage())
  }
}
