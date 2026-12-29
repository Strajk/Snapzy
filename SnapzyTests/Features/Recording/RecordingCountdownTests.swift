//
//  RecordingCountdownTests.swift
//  SnapzyTests
//
//  The countdown before a recording: setting, timing, window placement, interruptions and how
//  the coordinator starts, cancels and restarts. No capture, no permission, no real waiting.
//

import AppKit
@testable import Snapzy
import XCTest

@MainActor
private final class ManualClock {
  nonisolated deinit {}
  private(set) var time: TimeInterval = 100
  private var sleepers: [UUID: (due: TimeInterval, continuation: CheckedContinuation<Void, Never>)] = [:]

  var clock: RecordingCountdown.Clock {
    .init(now: { self.time }, sleep: { try await self.sleep($0) })
  }

  private func sleep(_ duration: TimeInterval) async throws {
    let id = UUID()
    let due = time + duration
    guard due > time else { return }
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        if Task.isCancelled { continuation.resume() } else { sleepers[id] = (due, continuation) }
      }
    } onCancel: {
      Task { @MainActor in self.sleepers.removeValue(forKey: id)?.continuation.resume() }
    }
    try Task.checkCancellation()
  }

  /// Moves time, then lets every task that is due run.
  func advance(_ seconds: TimeInterval) async {
    // A task created just now has to reach its sleep before time moves, as in real life.
    for _ in 0 ..< 50 { await Task.yield() }
    time += seconds
    // The epsilon absorbs rounding when steps like 0.9 + 0.1 add up.
    for (id, sleeper) in sleepers where sleeper.due <= time + 0.000_001 {
      sleepers.removeValue(forKey: id)
      sleeper.continuation.resume()
    }
    for _ in 0 ..< 50 { await Task.yield() }
  }
}

@MainActor
private final class FakeSystem {
  nonisolated deinit {}
  static let main = RecordingCountdownPresenter.Display(
    id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
    visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875), scale: 2
  )
  static let side = RecordingCountdownPresenter.Display(
    id: 2, frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
    visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1080), scale: 1
  )

  var displays = [main, side]
  var windowState = RecordingCountdownPresenter.WindowState.onScreen
  var ticks = 0

  var environment: RecordingCountdownPresenter.Environment {
    .init(
      displays: { self.displays },
      windowState: { _ in self.windowState },
      playTick: { self.ticks += 1; return nil }
    )
  }
}

@MainActor
private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
  for _ in 0 ..< 5000 where !condition() { try? await Task.sleep(nanoseconds: 1_000_000) }
  XCTAssertTrue(condition(), "timed out", file: file, line: line)
}

// MARK: - Setting and timing

@MainActor
final class RecordingCountdownTests: XCTestCase {
  private let time = ManualClock()
  private var shown: [Int] = []
  private var settled = 0

  private func start(_ countdown: RecordingCountdown, seconds: Int) async -> Task<RecordingCountdown.Outcome, Never> {
    let task = Task {
      await countdown.run(seconds: seconds, onSecond: { self.shown.append($0) }, onSettle: { self.settled += 1 })
    }
    await time.advance(0)
    return task
  }

  func testOffByDefaultAndForUnknownValues() {
    let defaults = UserDefaultsFactory.make()
    XCTAssertEqual(RecordingCountdownOption.current(defaults: defaults), .off)
    defaults.set(7, forKey: PreferencesKeys.recordingCountdownSeconds)
    XCTAssertEqual(RecordingCountdownOption.current(defaults: defaults), .off)
    defaults.set(5, forKey: PreferencesKeys.recordingCountdownSeconds)
    XCTAssertEqual(RecordingCountdownOption.current(defaults: defaults), .fiveSeconds)
    XCTAssertEqual(RecordingCountdownOption.allCases.map(\.seconds), [0, 3, 5, 10])
  }

  func testConfigRoundTripAndRejection() {
    let source = UserDefaultsFactory.make()
    source.set(10, forKey: PreferencesKeys.recordingCountdownSeconds)
    let imported = UserDefaultsFactory.make()
    let result = SnapzyConfigurationImporter.importTOML(
      SnapzyConfigurationExporter.exportTOML(defaults: source), defaults: imported
    )
    XCTAssertFalse(result.hasErrors)
    XCTAssertEqual(imported.integer(forKey: PreferencesKeys.recordingCountdownSeconds), 10)

    // The default document turns it off again.
    _ = SnapzyConfigurationImporter.importTOML(SnapzyConfigurationDefaultDocument.toml(), defaults: imported)
    XCTAssertEqual(imported.integer(forKey: PreferencesKeys.recordingCountdownSeconds), 0)

    let bad = SnapzyConfigurationImporter.importTOML(
      "schema_version = 1\n[recording]\ncountdown_seconds = 4\n", defaults: imported
    )
    XCTAssertTrue(bad.hasErrors)
    XCTAssertEqual(imported.integer(forKey: PreferencesKeys.recordingCountdownSeconds), 0)
  }

  func testCountsEverySecondThenWaitsForTheWindowsToLeave() async {
    let countdown = RecordingCountdown(clock: time.clock)
    let task = await start(countdown, seconds: 3)
    XCTAssertEqual(shown, [3])
    await time.advance(0.9)
    XCTAssertEqual(shown, [3])
    await time.advance(0.1)
    await time.advance(1)
    XCTAssertEqual(shown, [3, 2, 1])
    XCTAssertEqual(settled, 0)
    await time.advance(1)
    XCTAssertEqual(settled, 1)
    XCTAssertTrue(countdown.isActive, "still settling: the windows are leaving the screen")
    await time.advance(RecordingCountdown.settleDelay)
    let outcome = await task.value
    XCTAssertEqual(outcome, .finished)
    XCTAssertEqual(shown, [3, 2, 1])
    XCTAssertFalse(countdown.isActive)
  }

  func testLateWakeUpSkipsNumbersInsteadOfStretchingTheWait() async {
    let countdown = RecordingCountdown(clock: time.clock)
    let task = await start(countdown, seconds: 10)
    await time.advance(6.5)
    XCTAssertEqual(shown, [10, 4])
    await time.advance(0.5)
    XCTAssertEqual(shown, [10, 4, 3])
    await time.advance(60)
    await time.advance(1)
    let outcome = await task.value
    XCTAssertEqual(outcome, .finished)
  }

  func testZeroSecondsFinishesWithoutShowingAnything() async {
    let countdown = RecordingCountdown(clock: time.clock)
    let outcome = await countdown.run(seconds: 0, onSecond: { _ in XCTFail() }, onSettle: { XCTFail() })
    XCTAssertEqual(outcome, .finished)
  }

  func testStartNowTwiceFinishesOnce() async {
    let countdown = RecordingCountdown(clock: time.clock)
    let task = await start(countdown, seconds: 5)
    countdown.startNow()
    countdown.startNow()
    XCTAssertEqual(settled, 1)
    await time.advance(1)
    let outcome = await task.value
    XCTAssertEqual(outcome, .finished)
    XCTAssertEqual(shown, [5])
  }

  func testCancelWinsWhileCountingAndWhileSettling() async {
    for settleFirst in [false, true] {
      let countdown = RecordingCountdown(clock: time.clock)
      let task = await start(countdown, seconds: 3)
      if settleFirst { countdown.startNow() }
      countdown.cancel()
      countdown.startNow()
      XCTAssertFalse(countdown.isActive)
      await time.advance(10)
      let outcome = await task.value
      XCTAssertEqual(outcome, .cancelled)
    }
  }

  func testRestartCountsFromTheTop() async {
    let countdown = RecordingCountdown(clock: time.clock)
    let task = await start(countdown, seconds: 3)
    await time.advance(2)
    XCTAssertTrue(countdown.restart())
    XCTAssertEqual(shown.last, 3)
    await time.advance(2.5)
    XCTAssertTrue(countdown.isActive)
    await time.advance(0.5)
    await time.advance(1)
    let outcome = await task.value
    XCTAssertEqual(outcome, .finished)
    XCTAssertFalse(countdown.restart())
  }

  // MARK: Placement

  func testLayoutCentersOnTheRegionAndUsesTheDisplayItOverlapsMost() throws {
    let displays = [FakeSystem.main, FakeSystem.side]
    let region = CGRect(x: 1300, y: 200, width: 800, height: 600)
    let display = try XCTUnwrap(RecordingCountdownPresenter.display(for: region, in: displays))
    XCTAssertEqual(display.id, 2)
    let frames = RecordingCountdownPresenter.layout(
      region: region, display: display, number: CGSize(width: 200, height: 200), controls: CGSize(width: 220, height: 44)
    )
    // Centered on the part of the region that display 2 records, not across the bezel.
    XCTAssertEqual(frames.number.midX, 1770)
    XCTAssertEqual(frames.number.midY, 500)
    XCTAssertEqual(frames.controls.maxY, frames.number.minY - 12)
    XCTAssertNil(RecordingCountdownPresenter.display(for: CGRect(x: -900, y: 0, width: 10, height: 10), in: displays))
  }

  func testLayoutStaysOnTheDisplayForTinyRegionsAtItsEdges() {
    let display = FakeSystem.side
    for origin in [CGPoint(x: 1440, y: 0), CGPoint(x: 3340, y: 1060)] {
      let frames = RecordingCountdownPresenter.layout(
        region: CGRect(origin: origin, size: CGSize(width: 20, height: 20)), display: display,
        number: CGSize(width: 200, height: 200), controls: CGSize(width: 320, height: 44)
      )
      XCTAssertTrue(display.visibleFrame.contains(frames.number))
      XCTAssertTrue(display.visibleFrame.contains(frames.controls))
    }
  }

  // MARK: Presenter

  private let system = FakeSystem()

  private func present(windowID: CGWindowID? = nil) async
    -> (RecordingCountdownPresenter, Task<RecordingCountdown.Outcome, Never>) {
    let presenter = RecordingCountdownPresenter(clock: time.clock, environment: system.environment)
    let task = Task {
      await presenter.run(
        seconds: 3, target: .init(rect: CGRect(x: 100, y: 100, width: 640, height: 480), windowID: windowID),
        onCancel: {}
      )
    }
    await time.advance(0)
    return (presenter, task)
  }

  func testPanelsAreClickThroughNeverKeyAndGoneBeforeTheOutcome() async throws {
    let (presenter, task) = await present()
    let number = try XCTUnwrap(presenter.numberPanel)
    let controls = try XCTUnwrap(presenter.controlsPanel)
    XCTAssertTrue(number.isVisible && controls.isVisible)
    XCTAssertTrue(number.ignoresMouseEvents)
    XCTAssertFalse(controls.ignoresMouseEvents)
    XCTAssertTrue(controls.styleMask.contains(.nonactivatingPanel))
    let chrome = CaptureChromeWindowRegistry.shared.windowIDs(roles: [.recordingControls])
    XCTAssertTrue(chrome.isSuperset(of: [CGWindowID(number.windowNumber), CGWindowID(controls.windowNumber)]))

    await time.advance(1)
    await time.advance(1)
    await time.advance(1)
    XCTAssertFalse(number.isVisible || controls.isVisible)
    XCTAssertTrue(presenter.isActive, "hidden first, recording allowed after the settle delay")
    await time.advance(1)
    let outcome = await task.value
    XCTAssertEqual(outcome, .finished)
    XCTAssertEqual(system.ticks, 3)
  }

  func testUnpluggedAndChangedDisplaysInterrupt() async {
    var (presenter, task) = await present()
    system.displays = [FakeSystem.main]
    presenter.interruptIfNeeded()
    XCTAssertTrue(presenter.isActive, "another display going away does not matter")
    system.displays = [FakeSystem.side]
    await time.advance(1)
    var outcome = await task.value
    XCTAssertEqual(outcome, .interrupted(.displayRemoved))
    XCTAssertNil(presenter.numberPanel)

    system.displays = [FakeSystem.main]
    (presenter, task) = await present()
    system.displays = [.init(
      id: 1, frame: CGRect(x: 0, y: 0, width: 1280, height: 800),
      visibleFrame: CGRect(x: 0, y: 0, width: 1280, height: 775), scale: 2
    )]
    NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
    outcome = await task.value
    XCTAssertEqual(outcome, .interrupted(.displayChanged))
  }

  func testClosedWindowInterruptsAtOnceHiddenWindowOnlyAtTheStart() async {
    var (_, task) = await present(windowID: 42)
    system.windowState = .closed
    await time.advance(1)
    var outcome = await task.value
    XCTAssertEqual(outcome, .interrupted(.windowClosed))

    system.windowState = .onScreen
    var presenter: RecordingCountdownPresenter
    (presenter, task) = await present(windowID: 42)
    system.windowState = .hidden
    await time.advance(1)
    XCTAssertTrue(presenter.isActive)
    presenter.startNow()
    await time.advance(1)
    outcome = await task.value
    XCTAssertEqual(outcome, .interrupted(.windowHidden))

    // Brought back in time: records.
    (presenter, task) = await present(windowID: 42)
    system.windowState = .onScreen
    presenter.startNow()
    await time.advance(1)
    outcome = await task.value
    XCTAssertEqual(outcome, .finished)
  }

  func testLiveWindowLookupKnowsOpenHiddenAndMissingWindows() async {
    let live = RecordingCountdownPresenter.Environment.live
    let panel = NSPanel(
      contentRect: CGRect(x: 0, y: 0, width: 20, height: 20), styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false
    )
    panel.isReleasedWhenClosed = false
    panel.orderFrontRegardless()
    let id = CGWindowID(panel.windowNumber)
    // The window server learns about both changes a moment later.
    await waitUntil { live.windowState(id) == .onScreen }
    panel.orderOut(nil)
    await waitUntil { live.windowState(id) != .onScreen }
    panel.close()
    XCTAssertEqual(live.windowState(CGWindowID(Int32.max)), .closed)
    XCTAssertEqual(live.displays().count, NSScreen.screens.count)
  }

  func testTickFollowsTheSoundPreference() {
    let defaults = UserDefaults.standard
    let saved = defaults.object(forKey: PreferencesKeys.playSounds)
    defer { defaults.set(saved, forKey: PreferencesKeys.playSounds) }
    defaults.set(false, forKey: PreferencesKeys.playSounds)
    XCTAssertNil(RecordingCountdownPresenter.Environment.live.playTick())
  }
}

// MARK: - Coordinator

@MainActor
final class RecordingCountdownCoordinatorTests: XCTestCase {
  private let recorder = ScreenRecordingManager.shared
  private let time = ManualClock()
  private let system = FakeSystem()
  private let rect = CGRect(x: 100, y: 100, width: 640, height: 480)
  private var saved: [String: Any?] = [:]
  private var coordinator: RecordingCoordinator!
  private var sessionEnded = 0

  override func setUp() async throws {
    let defaults = UserDefaults.standard
    for key in [PreferencesKeys.recordingLastAreaRect, PreferencesKeys.recordingCountdownSeconds,
                PreferencesKeys.recordingOutputMode, PreferencesKeys.playSounds] {
      saved[key] = defaults.object(forKey: key)
    }
    defaults.set(3, forKey: PreferencesKeys.recordingCountdownSeconds)
    defaults.set(false, forKey: PreferencesKeys.playSounds)
    coordinator = RecordingCoordinator(
      shortcutKeyTap: RecordingShortcutKeyTap(dependencies: .unavailable),
      countdown: RecordingCountdownPresenter(clock: time.clock, environment: system.environment)
    )
  }

  override func tearDown() async throws {
    if coordinator.isActive { coordinator.cancel() }
    await waitUntil { !self.coordinator.isActive }
    recorder.setStateForTesting(.idle)
    for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) }
  }

  /// Puts the session where a real start is once permissions, stream and writer are ready.
  private func beginCountdown(
    window target: WindowCaptureTarget? = nil, processingDirectory: URL? = nil
  ) async throws -> (RecordingToolbarWindow, Task<Bool, Never>) {
    if !coordinator.isActive {
      coordinator.showToolbar(
        for: rect, captureMode: target == nil ? .area : .application, windowTarget: target,
        onSessionEnded: { [weak self] in self?.sessionEnded += 1 }
      )
    }
    let window = try XCTUnwrap(coordinator.toolbarWindow)
    recorder.setStateForTesting(.preparing)
    let task = Task { [coordinator] in
      await coordinator!.waitForStartCountdown(
        generation: coordinator!.testRecordingGeneration, window: window, processingDirectory: processingDirectory
      )
    }
    await waitUntil { self.coordinator.countdown.isActive }
    return (window, task)
  }

  private func key(_ code: UInt16, timestamp: TimeInterval? = nil, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
    try XCTUnwrap(NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: modifiers,
      timestamp: timestamp ?? ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
      characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code
    ))
  }

  func testOffStartsRightAway() async throws {
    UserDefaults.standard.set(0, forKey: PreferencesKeys.recordingCountdownSeconds)
    coordinator.showToolbar(for: rect)
    let window = try XCTUnwrap(coordinator.toolbarWindow)
    let starts = await coordinator.waitForStartCountdown(
      generation: coordinator.testRecordingGeneration, window: window, processingDirectory: nil
    )
    XCTAssertTrue(starts)
    XCTAssertTrue(window.isVisible)
    XCTAssertNil(coordinator.countdown.numberPanel)
  }

  func testHidesTheToolbarAndAllowsTheStartOnce() async throws {
    let (window, task) = try await beginCountdown()
    XCTAssertFalse(window.isVisible)
    // Record pressed again: the countdown goes on, nothing else starts.
    window.onRecord?()
    XCTAssertTrue(coordinator.countdown.isActive)
    for _ in 0 ..< 4 { await time.advance(1) }
    let starts = await task.value
    XCTAssertTrue(starts)
    XCTAssertTrue(coordinator.toolbarWindow === window)
    XCTAssertEqual(recorder.state, .preparing)
    XCTAssertEqual(recorder.elapsedSeconds, 0)
  }

  func testEscapeReturnsToTheToolbarWithEverySettingAndTheSamePressDoesNotCloseIt() async throws {
    coordinator.showToolbar(for: rect, onSessionEnded: { [weak self] in self?.sessionEnded += 1 })
    let toolbar = try XCTUnwrap(coordinator.toolbarWindow)
    toolbar.selectedFormat = .mp4
    toolbar.selectedQuality = .low
    toolbar.outputMode = .gif
    toolbar.captureMicrophone = true
    toolbar.captureAudio = false
    toolbar.state.showCursor = false
    let (_, task) = try await beginCountdown()

    let press = try key(53)
    XCTAssertTrue(coordinator.testHandlePreRecordKeyEvent(press))
    XCTAssertTrue(coordinator.testHandlePreRecordKeyEvent(press), "same press through a second monitor")
    let starts = await task.value
    XCTAssertFalse(starts)

    let restored = try XCTUnwrap(coordinator.toolbarWindow)
    XCTAssertTrue(restored.isVisible)
    XCTAssertFalse(toolbar.isVisible)
    XCTAssertEqual(restored.selectedFormat, .mp4)
    XCTAssertEqual(restored.selectedQuality, .low)
    XCTAssertEqual(restored.outputMode, .gif)
    XCTAssertTrue(restored.captureMicrophone)
    XCTAssertFalse(restored.captureAudio)
    XCTAssertFalse(restored.state.showCursor)
    XCTAssertFalse(restored.state.isPreparingToRecord)
    XCTAssertEqual(recorder.state, .idle)
    XCTAssertEqual(sessionEnded, 0)

    // A new press closes the toolbar as always.
    coordinator.testHandlePreRecordKeyEvent(try key(53))
    await waitUntil { !self.coordinator.isActive }
    XCTAssertEqual(sessionEnded, 1)
  }

  func testRecordingShortcutCancelsBackToTheToolbar() async throws {
    let (_, task) = try await beginCountdown()
    coordinator.stopFromStatusItem()
    let starts = await task.value
    XCTAssertFalse(starts)
    XCTAssertTrue(coordinator.isActive)
    XCTAssertEqual(coordinator.toolbarWindow?.isVisible, true)
  }

  func testReturnStartsNowOnlyDuringTheCountdownAndWithoutModifiers() async throws {
    coordinator.showToolbar(for: rect)
    XCTAssertFalse(coordinator.testShouldConsumePreRecordKeyEvent(try key(36)))
    let (_, task) = try await beginCountdown()
    XCTAssertFalse(coordinator.testShouldConsumePreRecordKeyEvent(try key(36, modifiers: .command)))
    XCTAssertTrue(coordinator.testHandlePreRecordKeyEvent(try key(76)))
    await time.advance(1)
    let starts = await task.value
    XCTAssertTrue(starts)
    XCTAssertFalse(coordinator.testShouldConsumePreRecordKeyEvent(try key(36)))
  }

  func testRestartDuringTheCountdownStartsTheCountOver() async throws {
    let (_, task) = try await beginCountdown()
    await time.advance(2)
    XCTAssertEqual(coordinator.countdown.remainingSeconds, 1)
    coordinator.restartFromShortcut()
    XCTAssertEqual(coordinator.countdown.remainingSeconds, 3)
    for _ in 0 ..< 4 { await time.advance(1) }
    let starts = await task.value
    XCTAssertTrue(starts)
  }

  func testRestartedRecordingHidesTheStatusBarAndDropsTheOldDrawings() async throws {
    coordinator.showToolbar(for: rect)
    let started = await coordinator.completeRecordingStart(for: rect) { _ in }
    XCTAssertTrue(started)
    let window = try XCTUnwrap(coordinator.toolbarWindow)
    window.annotationState.isAnnotationEnabled = true
    let (_, task) = try await beginCountdown()
    XCTAssertFalse(window.isVisible)
    XCTAssertFalse(window.annotationState.isAnnotationEnabled)
    // Any preference write used to re-show the status bar of a running recording.
    NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
    XCTAssertFalse(window.isVisible)
    coordinator.cancelCountdown()
    _ = await task.value
    XCTAssertEqual(coordinator.toolbarWindow?.isVisible, true)
  }

  func testDeleteDuringTheCountdownEndsTheSession() async throws {
    let (_, task) = try await beginCountdown()
    coordinator.deleteFromShortcut()
    let starts = await task.value
    XCTAssertFalse(starts)
    await waitUntil { !self.coordinator.isActive }
    XCTAssertEqual(sessionEnded, 1)
    XCTAssertNil(coordinator.countdown.numberPanel)
  }

  func testUnpluggedDisplayEndsTheSession() async throws {
    let (_, task) = try await beginCountdown()
    system.displays = [FakeSystem.side]
    await time.advance(1)
    let starts = await task.value
    XCTAssertFalse(starts)
    await waitUntil { !self.coordinator.isActive }
    XCTAssertEqual(sessionEnded, 1)
    XCTAssertEqual(recorder.state, .idle)
  }

  func testQuittingRemovesThePreparedFolder() async throws {
    let plan = try TempCaptureManager.shared.makeRecordingSavePlan(
      exportDirectory: FileManager.default.temporaryDirectory
    )
    XCTAssertTrue(FileManager.default.fileExists(atPath: plan.processingDirectory.path))
    let (_, task) = try await beginCountdown(processingDirectory: plan.processingDirectory)
    // Only the countdown's own observer: posting the real notification would shut the test host's app down.
    coordinator.countdown.applicationWillTerminate()
    XCTAssertFalse(FileManager.default.fileExists(atPath: plan.processingDirectory.path))
    let starts = await task.value
    XCTAssertFalse(starts)
  }

  /// Automations record through the same toolbar, where a person presses Record, so they count
  /// down too. Cancelling must keep the run attached for the next try.
  func testAutomationCountsDownAndCancelKeepsItsSession() async throws {
    coordinator.showToolbar(
      for: rect, routing: .automation(runID: UUID()), onSessionEnded: { [weak self] in self?.sessionEnded += 1 }
    )
    let (_, task) = try await beginCountdown()
    coordinator.cancelCountdown()
    let starts = await task.value
    XCTAssertFalse(starts)
    XCTAssertEqual(sessionEnded, 0)
    guard case .automation = coordinator.testRouting else { return XCTFail("automation lost") }
  }

  /// `snapzy record` talks to the recorder directly. The setting must not reach that file.
  func testCommandLineRecordingDoesNotUseTheCountdown() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let source = try String(contentsOf: root.appendingPathComponent(
      "Snapzy/Services/Capture/HeadlessCapture/HeadlessRecordingService.swift"
    ), encoding: .utf8)
    XCTAssertFalse(source.localizedCaseInsensitiveContains("countdown"))
    XCTAssertTrue(source.contains("recorder.startRecording()"))
  }
}
