//
//  RecordingCountdown.swift
//  Snapzy
//
//  Countdown before a screen recording: the length setting and the timing. No UI and no
//  capture here, so every transition can be tested with a manual clock.
//

import Foundation

/// Countdown length, stored in seconds under `PreferencesKeys.recordingCountdownSeconds`.
enum RecordingCountdownOption: Int, CaseIterable, Identifiable {
  case off = 0
  case threeSeconds = 3
  case fiveSeconds = 5
  case tenSeconds = 10

  var id: Int { rawValue }
  var seconds: Int { rawValue }

  var displayName: String {
    self == .off ? L10n.Common.off : L10n.PreferencesCapture.delayedCaptureSeconds(seconds)
  }

  /// Label for the narrow pills in the recording toolbar's Options.
  var shortName: String {
    self == .off ? L10n.Common.off : L10n.RecordingCountdown.secondsShort(seconds)
  }

  /// Unset or unknown stored values mean Off: a recording is never delayed by accident.
  static func current(defaults: UserDefaults = .standard) -> RecordingCountdownOption {
    RecordingCountdownOption(rawValue: defaults.integer(forKey: PreferencesKeys.recordingCountdownSeconds)) ?? .off
  }
}

/// Counts whole seconds down, then waits briefly for the countdown windows to leave the screen.
///
/// Remaining time is always derived from the start time rather than by counting ticks (as the
/// screenshot countdown does): ten late wake-ups would otherwise add up, and a busy main thread
/// would stretch the wait.
@MainActor
final class RecordingCountdown {
  /// Explicit and nonisolated: the synthesized main-actor deinit hops through the
  /// back-deployed swift_task_deinitOnExecutor, which aborts on macOS 13-15 (#668).
  nonisolated deinit {}

  struct Clock {
    /// Monotonic seconds.
    var now: @MainActor () -> TimeInterval
    var sleep: @MainActor (TimeInterval) async throws -> Void

    static let live = Clock(
      now: { ProcessInfo.processInfo.systemUptime },
      sleep: { try await Task.sleep(nanoseconds: UInt64(max(0, $0) * 1_000_000_000)) }
    )
  }

  enum Interruption: Equatable {
    /// The recording session ended (deleted, cancelled, app quitting).
    case sessionEnded
    case windowClosed
    /// The window still exists but is minimized, hidden or on another Space.
    case windowHidden
    case displayRemoved
    /// Same display, new resolution or position: the prepared capture geometry is stale.
    case displayChanged
    /// The Mac goes to sleep or another user takes over the screen.
    case suspended
  }

  enum Outcome: Equatable {
    case finished
    case cancelled
    case interrupted(Interruption)
  }

  private enum Phase { case idle, counting, settling }

  /// Time for the windows to leave the screen before the first frame is captured.
  nonisolated static let settleDelay: TimeInterval = 0.15

  private let clock: Clock
  private var phase: Phase = .idle
  private var totalSeconds = 0
  private var startTime: TimeInterval = 0
  private var work: Task<Void, Never>?
  private var continuation: CheckedContinuation<Outcome, Never>?
  private var onSecond: (@MainActor (Int) -> Void)?
  private var onSettle: (@MainActor () -> Void)?
  private(set) var remainingSeconds = 0

  init(clock: Clock = .live) {
    self.clock = clock
  }

  /// Counting or settling. False once the outcome is decided.
  var isActive: Bool { phase != .idle }

  /// Counts `seconds` down. `onSecond` runs for every number shown, `onSettle` once the count
  /// is over and its windows must go. Returns exactly one outcome.
  func run(
    seconds: Int,
    onSecond: @escaping @MainActor (Int) -> Void,
    onSettle: @escaping @MainActor () -> Void
  ) async -> Outcome {
    guard seconds > 0 else { return .finished }
    finish(.interrupted(.sessionEnded))
    return await withCheckedContinuation { continuation in
      self.continuation = continuation
      self.onSecond = onSecond
      self.onSettle = onSettle
      totalSeconds = seconds
      beginCounting()
    }
  }

  func startNow() {
    guard phase == .counting else { return }
    beginSettling()
  }

  func cancel() {
    finish(.cancelled)
  }

  func interrupt(_ reason: Interruption) {
    finish(.interrupted(reason))
  }

  /// Starts the count over. Returns false when no countdown is running.
  @discardableResult
  func restart() -> Bool {
    guard isActive else { return false }
    beginCounting()
    return true
  }

  private func beginCounting() {
    work?.cancel()
    phase = .counting
    startTime = clock.now()
    remainingSeconds = 0
    show(totalSeconds)
    // `onSecond` may already have interrupted the countdown.
    guard phase == .counting else { return }
    work = Task { [weak self] in
      while !Task.isCancelled, let wait = self?.advance() {
        try? await self?.clock.sleep(wait)
      }
    }
  }

  /// Shows the number due now. Returns the time until the next one, nil when the count is over.
  private func advance() -> TimeInterval? {
    guard phase == .counting else { return nil }
    let left = Double(totalSeconds) - (clock.now() - startTime)
    guard left > 0.001 else {
      beginSettling()
      return nil
    }
    // The millisecond keeps a wake-up that lands a hair early from repeating a number.
    let number = Int((left - 0.001).rounded(.up))
    show(number)
    return left - Double(number - 1)
  }

  private func show(_ number: Int) {
    guard number != remainingSeconds else { return }
    remainingSeconds = number
    onSecond?(number)
  }

  private func beginSettling() {
    work?.cancel()
    phase = .settling
    onSettle?()
    work = Task { [weak self] in
      try? await self?.clock.sleep(Self.settleDelay)
      guard !Task.isCancelled else { return }
      self?.finish(.finished)
    }
  }

  private func finish(_ outcome: Outcome) {
    guard let continuation else { return }
    self.continuation = nil
    phase = .idle
    work?.cancel()
    work = nil
    onSecond = nil
    onSettle = nil
    continuation.resume(returning: outcome)
  }
}
