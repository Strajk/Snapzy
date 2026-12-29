//
//  RecordingCountdownPresenter.swift
//  Snapzy
//
//  Shows the recording countdown over the region about to be recorded and watches for the
//  things that make starting pointless: the window closed, the display gone, the Mac asleep.
//
//  Two panels on purpose. The number ignores the mouse so everything under it can still be
//  clicked while getting ready; a single panel could only be click-through as a whole.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class RecordingCountdownPresenter {
  /// Explicit and nonisolated: the synthesized main-actor deinit hops through the
  /// back-deployed swift_task_deinitOnExecutor, which aborts on macOS 13-15 (#668).
  nonisolated deinit {}

  struct Target: Equatable {
    /// AppKit global coordinates.
    let rect: CGRect
    /// Set in application mode.
    let windowID: CGWindowID?
  }

  struct Display: Equatable {
    let id: CGDirectDisplayID
    let frame: CGRect
    let visibleFrame: CGRect
    let scale: CGFloat
  }

  enum WindowState { case onScreen, hidden, closed }

  /// Everything the countdown reads from the system, so tests can unplug a display.
  struct Environment {
    var displays: @MainActor () -> [Display]
    var windowState: @MainActor (CGWindowID) -> WindowState
    /// Silent when "Play sounds" is off.
    var playTick: @MainActor () -> NSSound?

    static let live = Environment(
      displays: {
        NSScreen.screens.compactMap { screen in
          guard let id = screen.displayID else { return nil }
          return Display(
            id: id, frame: screen.frame, visibleFrame: screen.visibleFrame, scale: screen.backingScaleFactor
          )
        }
      },
      windowState: { windowID in
        guard let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[CFString: Any]],
              let window = info.first
        else { return .closed }
        return window[kCGWindowIsOnscreen] as? Bool == true ? .onScreen : .hidden
      },
      playTick: { SoundManager.play("Tink") }
    )
  }

  private let countdown: RecordingCountdown
  private let environment: Environment
  private let model = RecordingCountdownModel()
  private(set) var numberPanel: NSPanel?
  private(set) var controlsPanel: NSPanel?
  private var tickSound: NSSound?
  private var target: Target?
  private var display: Display?
  private var onAppTermination: (@MainActor () -> Void)?
  private var observers: Set<AnyCancellable> = []
  /// A finished run resumes asynchronously; it must not tear down a newer one's windows.
  private var runID = UUID()

  init(clock: RecordingCountdown.Clock = .live, environment: Environment = .live) {
    countdown = RecordingCountdown(clock: clock)
    self.environment = environment
  }

  var isActive: Bool { countdown.isActive }
  var remainingSeconds: Int { countdown.remainingSeconds }

  /// `onAppTermination` runs synchronously when Snapzy quits during the countdown.
  func run(
    seconds: Int,
    target: Target,
    onCancel: @escaping @MainActor () -> Void,
    onAppTermination: @escaping @MainActor () -> Void = {}
  ) async -> RecordingCountdown.Outcome {
    guard seconds > 0 else { return .finished }
    let runID = UUID()
    self.runID = runID
    self.target = target
    display = Self.display(for: target.rect, in: environment.displays())
    observeInterruptions(onAppTermination: onAppTermination)
    makePanels(onCancel: onCancel)
    // The pre-record activity ended with the toolbar; a napping app would tick late.
    let activity = ProcessInfo.processInfo.beginActivity(
      options: [.userInitiatedAllowingIdleSystemSleep], reason: "Recording countdown"
    )
    DiagnosticLogger.shared.log(.info, .recording, "Recording countdown started", context: ["seconds": "\(seconds)"])
    announce(seconds: seconds)

    var outcome = await countdown.run(
      seconds: seconds,
      onSecond: { [weak self] in self?.show($0) },
      onSettle: { [weak self] in self?.hide() }
    )
    ProcessInfo.processInfo.endActivity(activity)
    guard self.runID == runID else { return .interrupted(.sessionEnded) }
    // Last look right before recording: an app may keep a closed window around, hidden, and
    // a hidden window would record as an empty video.
    if outcome == .finished, let problem = currentProblem(isStarting: true) {
      outcome = .interrupted(problem)
    }
    tearDown()
    DiagnosticLogger.shared.log(.info, .recording, "Recording countdown ended", context: ["outcome": "\(outcome)"])
    return outcome
  }

  func startNow() { countdown.startNow() }
  func cancel() { countdown.cancel() }
  func interrupt(_ reason: RecordingCountdown.Interruption) { countdown.interrupt(reason) }

  @discardableResult
  func restart() -> Bool { countdown.restart() }

  // MARK: - Interruptions

  private func observeInterruptions(onAppTermination: @escaping @MainActor () -> Void) {
    observers.removeAll()
    let center = NotificationCenter.default
    let workspace = NSWorkspace.shared.notificationCenter
    center.publisher(for: NSApplication.didChangeScreenParametersNotification)
      .sink { [weak self] _ in MainActor.assumeIsolated { self?.interruptIfNeeded() } }
      .store(in: &observers)
    self.onAppTermination = onAppTermination
    center.publisher(for: NSApplication.willTerminateNotification)
      .sink { [weak self] _ in MainActor.assumeIsolated { self?.applicationWillTerminate() } }
      .store(in: &observers)
    for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
      workspace.publisher(for: name)
        .sink { [weak self] _ in MainActor.assumeIsolated { self?.interrupt(.suspended) } }
        .store(in: &observers)
    }
  }

  func applicationWillTerminate() {
    interrupt(.sessionEnded)
    onAppTermination?()
  }

  func interruptIfNeeded() {
    if let problem = currentProblem(isStarting: false) { interrupt(problem) }
  }

  private func currentProblem(isStarting: Bool) -> RecordingCountdown.Interruption? {
    if let display {
      guard let now = environment.displays().first(where: { $0.id == display.id }) else { return .displayRemoved }
      if now.frame != display.frame || now.scale != display.scale { return .displayChanged }
    }
    if let windowID = target?.windowID {
      switch environment.windowState(windowID) {
      case .closed: return .windowClosed
      // Minimizing it for a moment while getting ready is fine; only the start needs it.
      case .hidden: return isStarting ? .windowHidden : nil
      case .onScreen: return nil
      }
    }
    return nil
  }

  // MARK: - Windows

  /// The display ScreenCaptureKit will record: the one the region overlaps most.
  nonisolated static func display(for rect: CGRect, in displays: [Display]) -> Display? {
    func overlap(_ display: Display) -> CGFloat {
      let common = display.frame.intersection(rect)
      return common.isNull ? 0 : common.width * common.height
    }
    return displays.max { overlap($0) < overlap($1) }.flatMap { overlap($0) > 0 ? $0 : nil }
  }

  /// Number centered on the visible part of the region, controls right below it; both moved
  /// as one to stay on the display when the region is small or near an edge.
  nonisolated static func layout(
    region: CGRect, display: Display, number: CGSize, controls: CGSize
  ) -> (number: CGRect, controls: CGRect) {
    let gap: CGFloat = 12
    let margin: CGFloat = 12
    let bounds = display.visibleFrame.insetBy(dx: margin, dy: margin)
    let part = region.intersection(display.frame)
    let width = max(number.width, controls.width)
    let midX = min(max(part.midX, bounds.minX + width / 2), bounds.maxX - width / 2)
    let lowest = bounds.minY + controls.height + gap
    let numberY = min(max(part.midY - number.height / 2, lowest), bounds.maxY - number.height)
    return (
      CGRect(origin: CGPoint(x: (midX - number.width / 2).rounded(), y: numberY.rounded()), size: number),
      CGRect(
        origin: CGPoint(
          x: (midX - controls.width / 2).rounded(), y: (numberY - gap - controls.height).rounded()
        ),
        size: controls
      )
    )
  }

  private func makePanels(onCancel: @escaping @MainActor () -> Void) {
    tearDownPanels()
    let numberView = NSHostingView(rootView: RecordingCountdownNumberView(model: model))
    let controlsView = FirstMouseHostingView(rootView: RecordingCountdownControlsView(
      onCancel: onCancel,
      onStartNow: { [weak self] in self?.startNow() }
    ))
    let number = Self.makePanel(content: numberView)
    number.ignoresMouseEvents = true
    let controls = Self.makePanel(content: controlsView)

    if let target, let display {
      let frames = Self.layout(
        region: target.rect, display: display,
        number: RecordingCountdownNumberView.size, controls: controlsView.fittingSize
      )
      number.setFrame(frames.number, display: false)
      controls.setFrame(frames.controls, display: false)
    } else {
      number.setContentSize(RecordingCountdownNumberView.size)
      controls.setContentSize(controlsView.fittingSize)
      number.center()
      controls.setFrameOrigin(CGPoint(x: number.frame.midX - controls.frame.width / 2, y: number.frame.minY - 60))
    }
    numberPanel = number
    controlsPanel = controls
  }

  private static func makePanel(content: NSView) -> NSPanel {
    let panel = NSPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
    )
    panel.isFloatingPanel = true
    // Above menus, like the screenshot countdown: a menu opened to get ready must not cover it.
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.appearance = ThemeManager.shared.nsAppearance
    // Recording controls are kept out of Snapzy's own recordings, unlike the screenshot
    // countdown's `.captureOverlay`. Hiding before the first frame is the main guarantee.
    CaptureChromeWindowRegistry.configure(panel, role: .recordingControls)
    panel.contentView = content
    return panel
  }

  private func show(_ seconds: Int) {
    if let problem = currentProblem(isStarting: false) {
      interrupt(problem)
      return
    }
    model.seconds = seconds
    numberPanel?.orderFrontRegardless()
    controlsPanel?.orderFrontRegardless()
    tickSound?.stop()
    tickSound = environment.playTick()
  }

  /// Also silences a tick still ringing: speakers would carry it into a microphone track.
  private func hide() {
    tickSound?.stop()
    tickSound = nil
    numberPanel?.orderOut(nil)
    controlsPanel?.orderOut(nil)
  }

  private func tearDown() {
    observers.removeAll()
    hide()
    tearDownPanels()
    target = nil
    display = nil
    onAppTermination = nil
  }

  private func tearDownPanels() {
    // Not unregistered: the registry drops closed windows by itself, and a change there would
    // rebuild the stream's filter at the very moment the recording starts.
    numberPanel?.close()
    controlsPanel?.close()
    numberPanel = nil
    controlsPanel = nil
  }

  private func announce(seconds: Int) {
    NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
      .announcement: L10n.RecordingCountdown.startsIn(seconds),
      .priority: NSAccessibilityPriorityLevel.high.rawValue,
    ])
  }
}

// MARK: - Views

@MainActor
final class RecordingCountdownModel: ObservableObject {
  nonisolated deinit {}
  @Published var seconds = 0
}

struct RecordingCountdownNumberView: View {
  static let size = CGSize(width: 200, height: 200)

  @ObservedObject var model: RecordingCountdownModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    CaptureCountdownDigits(seconds: model.seconds, fontSize: 112)
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: model.seconds)
      .frame(width: Self.size.width, height: Self.size.height)
      .captureCountdownCard(Radius.rect(Radius.window))
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(L10n.RecordingCountdown.startsIn(model.seconds))
  }
}

struct RecordingCountdownControlsView: View {
  let onCancel: () -> Void
  let onStartNow: () -> Void

  var body: some View {
    HStack(spacing: 8) {
      LiquidGlassActionButton(title: L10n.Common.cancel, trailingKey: "esc", action: onCancel)
      // Not `.primary`: this panel never becomes key, and macOS drains the accent color from an
      // inactive window, which leaves that style's white text on pale gray.
      LiquidGlassActionButton(title: L10n.RecordingCountdown.startNow, trailingKey: "↩", action: onStartNow)
    }
    .padding(8)
    .captureCountdownCard(Capsule(style: .continuous))
    .fixedSize()
  }
}
