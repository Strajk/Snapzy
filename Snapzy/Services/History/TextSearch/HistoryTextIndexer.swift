//
//  HistoryTextIndexer.swift
//  Snapzy
//
//  Keeps the History text index in step with History, quietly and one screenshot at a time.
//

import Combine
import Foundation

extension UserDefaults {
  /// Whether text inside History screenshots is indexed for search. On unless turned off.
  var snapzyHistoryTextSearchEnabled: Bool {
    (object(forKey: PreferencesKeys.historyTextSearchEnabled) as? Bool) ?? true
  }
}

/// There is no saved queue. Each pass compares History with the index and reads whatever is
/// missing or outdated, newest first, so new captures, the backfill, a relaunch in the middle
/// and a rebuilt index are all the same case. Entries are keyed by record id, which a rename
/// or move does not change.
@MainActor
final class HistoryTextIndexer: ObservableObject {
  static let shared = HistoryTextIndexer(
    store: HistoryTextIndexStore(
      directory: DatabaseManager.defaultDatabaseURL.deletingLastPathComponent()
        .appendingPathComponent("HistoryTextIndex", isDirectory: true)
    ),
    records: CaptureHistoryStore.shared.$records.eraseToAnyPublisher(),
    fetchRecords: { CaptureHistoryStore.shared.fetchRecords() },
    recognize: HistoryTextRecognizer.text
  )

  enum Status: Equatable {
    case off
    case indexing(done: Int, total: Int)
    case upToDate(count: Int)
  }

  nonisolated struct Timing {
    /// Launch work and the OCR warm-up go first.
    var launchDelay: TimeInterval = 20
    /// Lets a new capture finish saving, renaming and thumbnailing.
    var settleDelay: TimeInterval = 3
    var pauseBetweenItems: TimeInterval = 0.5
    var busyPollInterval: TimeInterval = 2
    var engineRetryDelay: TimeInterval = 600
  }

  typealias Recognizer = @MainActor (URL, _ pauseIfNeeded: () async throws -> Void) async throws -> String

  static let maxAttempts = 3

  /// Explicit and nonisolated: see `DatabaseManager` (#668).
  nonisolated deinit {}

  let store: HistoryTextIndexStore
  /// Sends when searches may have new results.
  let contentDidChange = PassthroughSubject<Void, Never>()
  @Published private(set) var status: Status = .off

  private let recordsPublisher: AnyPublisher<[CaptureHistoryRecord], Never>
  private let fetchRecords: () -> [CaptureHistoryRecord]?
  private let recognize: Recognizer
  private let userDefaults: UserDefaults
  private let timing: Timing
  private var isCaptureBusy: () -> Bool = { false }

  private var isStarted = false
  private var isEnabled = false
  /// History screenshots by id; nil until History has really been read.
  private var screenshots: [UUID: CaptureHistoryRecord]?
  private var worker: Task<Void, Never>?
  private var needsAnotherPass = false
  private var cancellables = Set<AnyCancellable>()

  init(
    store: HistoryTextIndexStore,
    records: AnyPublisher<[CaptureHistoryRecord], Never>,
    fetchRecords: @escaping () -> [CaptureHistoryRecord]?,
    recognize: @escaping Recognizer,
    userDefaults: UserDefaults = .standard,
    timing: Timing = Timing()
  ) {
    self.store = store
    recordsPublisher = records
    self.fetchRecords = fetchRecords
    self.recognize = recognize
    self.userDefaults = userDefaults
    self.timing = timing
  }

  /// `isCaptureBusy` pauses the work while the user captures or records.
  func start(isCaptureBusy: @escaping () -> Bool) {
    guard !isStarted else { return }
    isStarted = true
    self.isCaptureBusy = isCaptureBusy

    recordsPublisher
      .sink { [weak self] in self?.historyDidChange($0) }
      .store(in: &cancellables)
    NotificationCenter.default.publisher(for: .captureHistoryFileDidChange)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in self?.requestPass() }
      .store(in: &cancellables)
    // The toggle and a config.toml import both only write the preference.
    NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in self?.applyPreference() }
      .store(in: &cancellables)

    if userDefaults.snapzyHistoryTextSearchEnabled {
      enable(after: timing.launchDelay)
    } else {
      // Turned off in config.toml while Snapzy was closed.
      store.destroy()
    }
  }

  // MARK: - Preference

  private func applyPreference() {
    let enabled = userDefaults.snapzyHistoryTextSearchEnabled
    guard enabled != isEnabled else { return }
    if enabled {
      enable(after: 0)
    } else {
      isEnabled = false
      worker?.cancel()
      worker = nil
      store.destroy()
      status = .off
      contentDidChange.send()
      DiagnosticLogger.shared.log(.info, .history, "History text index turned off and deleted")
    }
  }

  private func enable(after delay: TimeInterval) {
    isEnabled = true
    store.activate()
    if let screenshots { store.removeAll(except: Set(screenshots.keys)) }
    requestPass(after: delay)
  }

  // MARK: - History changes

  private func historyDidChange(_ records: [CaptureHistoryRecord]) {
    // The list is also empty before History has loaded and when the database cannot be read.
    // Only a confirmed empty History may clear the index.
    if records.isEmpty, fetchRecords()?.isEmpty != true { return }

    let current = Dictionary(
      records.lazy.filter { $0.captureType == .screenshot }.map { ($0.id, $0) },
      uniquingKeysWith: { first, _ in first }
    )
    let previous = screenshots
    screenshots = current
    guard isEnabled else { return }

    // At once, not with the next pass: the text must not outlive its record.
    if previous == nil || previous!.keys.contains(where: { current[$0] == nil }) {
      store.removeAll(except: Set(current.keys))
    }
    requestPass()
  }

  // MARK: - Indexing

  private func requestPass(after delay: TimeInterval? = nil) {
    guard isEnabled else { return }
    guard worker == nil else {
      needsAnotherPass = true
      return
    }
    let delay = delay ?? timing.settleDelay
    worker = Task(priority: .utility) { [weak self] in
      do {
        try await Self.sleep(delay)
        while let self, try await self.runPass() {
          try await Self.sleep(self.timing.settleDelay)
        }
        self?.worker = nil
      } catch {
        // Only cancellation ends here, and whoever cancels also replaces `worker`.
      }
    }
  }

  /// Returns whether another pass should follow.
  private func runPass() async throws -> Bool {
    needsAnotherPass = false
    guard let screenshots else { return false }

    let states = await store.states()
    let plan = await Self.plan(for: Array(screenshots.values), states: states)
    try Task.checkCancellation()
    updateStatus(done: plan.done, remaining: plan.pending.count)

    var done = plan.done
    for (index, id) in plan.pending.enumerated() {
      if index > 0 { try await Self.sleep(timing.pauseBetweenItems) }
      try await waitWhileBusy()
      // Start over so the newest capture is next, not last.
      if needsAnotherPass { return true }

      switch try await indexScreenshot(id) {
      case .indexed: done += 1
      case .skipped: break
      case .engineUnavailable:
        try await Self.sleep(timing.engineRetryDelay)
        return true
      }
      updateStatus(done: done, remaining: plan.pending.count - index - 1)
    }
    return needsAnotherPass
  }

  private enum Outcome {
    case indexed
    case skipped
    case engineUnavailable
  }

  private func indexScreenshot(_ id: UUID) async throws -> Outcome {
    // Looked up now: the file may have been renamed or the record deleted since the plan.
    guard let url = screenshots?[id]?.fileURL,
      let signature = await Self.signature(of: url)
    else { return .skipped }

    store.beginAttempt(id: id, signature: signature)
    let text: String
    do {
      text = try await recognize(url) { [weak self] in try await self?.waitWhileBusy() }
    } catch let error as CancellationError {
      throw error
    } catch OCRError.engineUnavailable {
      try Task.checkCancellation()
      // Nothing is wrong with this file, so it must not use up its attempts.
      store.remove(id)
      DiagnosticLogger.shared.log(.warning, .history, "History text indexing paused; recognition is unavailable")
      return .engineUnavailable
    } catch {
      try Task.checkCancellation()
      DiagnosticLogger.shared.logError(.history, error, "History screenshot could not be read for text search")
      return .skipped
    }
    try Task.checkCancellation()

    // Deleted while it was being read. The delete already ran, so nothing would remove a save.
    guard let current = screenshots?[id] else {
      store.remove(id)
      return .skipped
    }
    guard await Self.signature(of: current.fileURL) == signature else {
      // Edited meanwhile: the text may be from the old version.
      store.remove(id)
      needsAnotherPass = true
      return .skipped
    }
    try Task.checkCancellation()
    guard screenshots?[id] != nil else {
      store.remove(id)
      return .skipped
    }
    store.save(id: id, signature: signature, text: text)
    contentDidChange.send()
    return .indexed
  }

  private func updateStatus(done: Int, remaining: Int) {
    let next: Status = remaining == 0 ? .upToDate(count: done) : .indexing(done: done, total: done + remaining)
    if status != next { status = next }
  }

  private func waitWhileBusy() async throws {
    while isCaptureBusy() || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue {
      try await Self.sleep(timing.busyPollInterval)
    }
  }

  private static func sleep(_ seconds: TimeInterval) async throws {
    try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
  }

  // MARK: - Planning (off the main actor: it checks every file)

  private struct Plan: Sendable {
    /// Newest first.
    let pending: [UUID]
    let done: Int
  }

  private static func plan(
    for records: [CaptureHistoryRecord],
    states: [UUID: HistoryTextIndexStore.EntryState]
  ) async -> Plan {
    let maxAttempts = maxAttempts
    return await Task.detached(priority: .utility) {
      var pending: [UUID] = []
      var done = 0
      for record in records.sorted(by: { $0.capturedAt > $1.capturedAt }) {
        let state = states[record.id]
        guard let signature = HistoryFileSignature(fileAt: record.filePath) else {
          // Missing now, maybe on a disk that is not connected: keep what was read before.
          if state?.isComplete == true { done += 1 }
          continue
        }
        if let state, state.signature == signature, state.isComplete || state.attempts >= maxAttempts {
          if state.isComplete { done += 1 }
        } else {
          pending.append(record.id)
        }
      }
      return Plan(pending: pending, done: done)
    }.value
  }

  private static func signature(of url: URL) async -> HistoryFileSignature? {
    await Task.detached(priority: .utility) { HistoryFileSignature(fileAt: url.path) }.value
  }
}

// MARK: - Capture state

extension HistoryTextIndexer {
  /// Anything where the user is capturing, or waiting for text recognition of their own.
  static func isCapturingOrRecording(_ viewModel: ScreenCaptureViewModel?) -> Bool {
    ScreenMemorySessionGate().isBusy()
      || HeadlessRecordingService.shared.isActive
      || AllInOneCaptureController.shared.isActive
      || viewModel.map { $0.isAreaSelectionActive || $0.isCapturing || $0.isOCRProcessing } == true
  }
}
