//
//  CompareSession.swift
//  Snapzy
//
//  State of one compare window.
//

import AppKit
import Combine

@MainActor
final class CompareSession: ObservableObject {
  enum Phase: Equatable {
    case loading
    case ready
    case failed(String)
  }

  enum DifferenceState {
    case idle
    case computing
    case ready(CompareDifference)
    case failed
  }

  enum ExportDestination {
    case clipboard
    case file(URL)
  }

  /// Low enough to show a slightly different gray, high enough to ignore JPEG noise in flat areas.
  static let defaultTolerancePercent = 5
  static let toleranceRange = 0 ... 50

  let olderSource: CompareSource
  let newerSource: CompareSource

  @Published private(set) var phase: Phase = .loading
  @Published private(set) var differenceState: DifferenceState = .idle
  @Published private(set) var isExporting = false
  /// `false`: the older capture is "Before".
  @Published private(set) var isSwapped = false
  @Published var viewport = CompareViewport()
  @Published var mode: CompareMode = .slider {
    didSet {
      if mode == .difference {
        computeDifferenceIfNeeded()
      }
    }
  }

  /// Position of the slider divider across the visible part of the captures, 0–1.
  @Published private(set) var divider: CGFloat = 0.5
  @Published private(set) var tolerancePercent = CompareSession.defaultTolerancePercent

  private(set) var pair: ComparePair?
  private var loadTask: Task<Void, Never>?
  private var differenceTask: Task<Void, Never>?

  init(older: CompareSource, newer: CompareSource) {
    olderSource = older
    newerSource = newer
  }

  /// Explicit and nonisolated: the synthesized main-actor deinit hops through the
  /// back-deployed swift_task_deinitOnExecutor, which aborts on macOS 13-15 (#668).
  nonisolated deinit {}

  // MARK: - Derived

  var beforeSource: CompareSource {
    isSwapped ? newerSource : olderSource
  }

  var afterSource: CompareSource {
    isSwapped ? olderSource : newerSource
  }

  var beforeImage: CompareImage? {
    isSwapped ? pair?.newer : pair?.older
  }

  var afterImage: CompareImage? {
    isSwapped ? pair?.older : pair?.newer
  }

  var difference: CompareDifference? {
    if case .ready(let difference) = differenceState {
      return difference
    }
    return nil
  }

  /// Largest channel difference (0–255) that counts as unchanged.
  var threshold: Int {
    Int((Double(tolerancePercent) * 2.55).rounded())
  }

  /// Tells the user how captures that do not match in size or scale were lined up.
  var alignmentNotice: String? {
    guard let before = beforeImage, let after = afterImage, let pair else { return nil }
    var parts: [String] = []
    if pair.hasDifferentScales, let first = before.pixelScale, let second = after.pixelScale {
      parts.append(L10n.Compare.differentScales(Self.scaleLabel(first), Self.scaleLabel(second)))
    }
    if pair.hasDifferentSizes {
      parts.append(L10n.Compare.differentSizes(Self.sizeLabel(before), Self.sizeLabel(after)))
    }
    return parts.isEmpty ? nil : parts.joined(separator: " ")
  }

  static func sizeLabel(_ image: CompareImage) -> String {
    "\(image.width) × \(image.height) px"
  }

  static func scaleLabel(_ scale: CGFloat) -> String {
    scale.rounded() == scale ? "\(Int(scale))x" : String(format: "%.2gx", Double(scale))
  }

  var differenceSummary: String? {
    guard let difference else { return nil }
    if difference.isIdentical {
      return L10n.Compare.identical
    }
    let changed = difference.changedPixels(threshold: threshold)
    if changed == 0 {
      return L10n.Compare.withinTolerance
    }
    return L10n.Compare.changed(Self.percentLabel(changed: changed, total: difference.totalPixels))
  }

  /// Never rounds a real change down to 0 % or a partial one up to 100 %.
  static func percentLabel(changed: Int, total: Int, locale: Locale = .current) -> String {
    let percent = Double(changed) / Double(max(total, 1)) * 100
    let formatter = NumberFormatter()
    formatter.locale = locale
    formatter.numberStyle = .percent
    formatter.multiplier = 1
    formatter.maximumFractionDigits = percent < 10 ? 2 : 1
    if changed > 0, percent < 0.01 {
      return "<" + (formatter.string(from: 0.01) ?? "0.01%")
    }
    if changed < total, percent > 99.9 {
      return ">" + (formatter.string(from: 99.9) ?? "99.9%")
    }
    return formatter.string(from: NSNumber(value: percent)) ?? "\(percent)%"
  }

  // MARK: - Loading

  func load() {
    guard loadTask == nil else { return }
    let older = olderSource.url
    let newer = newerSource.url
    let accesses = [older, newer].map { SandboxFileAccessManager.shared.beginAccessingURL($0) }
    let work = Task.detached(priority: .userInitiated) { try CompareImageLoader.load(older: older, newer: newer) }
    loadTask = Task { [weak self] in
      defer { accesses.forEach { $0.stop() } }
      let result = await withTaskCancellationHandler {
        await work.result
      } onCancel: {
        work.cancel()
      }
      guard let self, !Task.isCancelled else { return }
      switch result {
      case .success(let pair):
        self.pair = pair
        viewport.setContent(size: pair.unionSize)
        phase = .ready
        DiagnosticLogger.shared.log(.info, .ui, "Compare captures loaded", context: [
          "older": "\(pair.older.width)x\(pair.older.height)",
          "newer": "\(pair.newer.width)x\(pair.newer.height)",
        ])
        if mode == .difference {
          computeDifferenceIfNeeded()
        }
      case .failure(let error):
        phase = .failed((error as? CompareError)?.message ?? error.localizedDescription)
        DiagnosticLogger.shared.logError(.ui, error, "Compare captures failed to load")
      }
    }
  }

  /// The difference does not depend on which side is "Before", so swapping never recomputes it.
  private func computeDifferenceIfNeeded() {
    guard let pair, case .idle = differenceState else { return }
    differenceState = .computing
    let work = Task.detached(priority: .userInitiated) { try CompareDifference.compute(pair) }
    differenceTask = Task { [weak self] in
      let result = await withTaskCancellationHandler {
        await work.result
      } onCancel: {
        work.cancel()
      }
      guard let self, !Task.isCancelled else { return }
      switch result {
      case .success(let difference):
        differenceState = .ready(difference)
      case .failure(let error):
        differenceState = .failed
        DiagnosticLogger.shared.logError(.ui, error, "Compare difference failed")
      }
    }
  }

  /// Stops running work and frees the pixels when the window closes.
  func close() {
    loadTask?.cancel()
    differenceTask?.cancel()
    pair = nil
    differenceState = .idle
  }

  // MARK: - Actions

  func swap() {
    guard phase == .ready else { return }
    isSwapped.toggle()
  }

  func setDivider(_ value: CGFloat) {
    guard value.isFinite else { return }
    let clamped = min(max(value, 0), 1)
    if clamped != divider {
      divider = clamped
    }
  }

  func setTolerance(_ percent: Int) {
    let clamped = min(max(percent, Self.toleranceRange.lowerBound), Self.toleranceRange.upperBound)
    if clamped != tolerancePercent {
      tolerancePercent = clamped
    }
  }

  // MARK: - Export

  var canExport: Bool {
    guard phase == .ready, !isExporting else { return false }
    return mode != .difference || difference != nil
  }

  func suggestedFileName() -> String {
    let base = afterSource.url.deletingPathExtension().lastPathComponent
    let suffix = mode == .difference ? L10n.Compare.fileSuffixDifference : L10n.Compare.fileSuffixComparison
    return "\(base) \(suffix)"
  }

  func export(to destination: ExportDestination, isDark: Bool) {
    guard canExport, let pair, let before = beforeImage, let after = afterImage else { return }
    let request = CompareExporter.Request(
      pair: pair, before: before, after: after,
      difference: mode == .difference ? difference : nil,
      threshold: threshold, style: CompareStyle(isDark: isDark),
      beforeLabel: L10n.Compare.before, afterLabel: L10n.Compare.after
    )
    isExporting = true
    Task {
      do {
        switch destination {
        case .clipboard: try await copy(request)
        case .file(let url): try await save(request, to: url)
        }
        SoundManager.play("Pop")
      } catch {
        SoundManager.play("Basso")
        DiagnosticLogger.shared.logError(.export, error, "Compare export failed")
        let message = switch error as? CompareExporter.Failure {
        case .tooLarge: L10n.Compare.exportTooLarge
        case .encoding: L10n.Compare.exportFailed
        case nil: error.localizedDescription
        }
        AppToastManager.shared.show(message: message, style: .error)
      }
      isExporting = false
    }
  }

  private func copy(_ request: CompareExporter.Request) async throws {
    let fileExtension = ImageFormatOption.current.format.fileExtension
    let directory = TempCaptureManager.shared.tempCaptureDirectory
    let url = try await Task.detached(priority: .userInitiated) {
      try CompareExporter.writeForClipboard(request, preferredExtension: fileExtension, directory: directory)
    }.value
    // Encodes off the main thread too; the file must stay for apps that paste it later.
    await ClipboardHelper.copyImageOffMain(from: url)
    AppToastManager.shared.show(
      message: L10n.Common.copiedToClipboard, style: .success, duration: 1.6, variant: .compact
    )
  }

  private func save(_ request: CompareExporter.Request, to url: URL) async throws {
    let fileExtension = url.pathExtension
    let data = try await Task.detached(priority: .userInitiated) {
      try CompareExporter.encode(request, fileExtension: fileExtension)
    }.value
    try SandboxFileAccessManager.shared.withScopedAccess(to: url.deletingLastPathComponent()) {
      try ScreenshotMarker.writeImage(data, to: url, preservingMarkerFrom: nil)
    }
    AppToastManager.shared.show(
      message: L10n.Compare.saved(url.lastPathComponent), style: .success, duration: 1.8, variant: .compact
    )
  }
}
