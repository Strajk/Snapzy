//
//  VideoEditorFrameGrabController.swift
//  Snapzy
//
//  Runs Copy / Save / Annotate Frame for one editor window: one at a time, cancellable.
//

import AVFoundation
import Combine
import Foundation

nonisolated enum VideoEditorFrameAction: CaseIterable {
  case copy, save, annotate

  var shortcutKind: VideoEditorActionShortcutKind {
    switch self {
    case .copy: .copyFrame
    case .save: .saveFrame
    case .annotate: .annotateFrame
    }
  }
}

@MainActor
final class VideoEditorFrameGrabController: ObservableObject {
  nonisolated deinit {}

  /// Waiting before the spinner keeps quick frames from flashing it.
  static let progressDelay: TimeInterval = 0.25

  @Published private(set) var runningAction: VideoEditorFrameAction?
  @Published private(set) var showsProgress = false
  /// False once the picture is being written: a half-done save cannot be taken back.
  @Published private(set) var canCancel = false

  var delivery: VideoEditorFrameDelivery = .live
  var reportFailure: @MainActor (String) -> Void = { message in
    AppToastManager.shared.show(message: message, style: .error, duration: 4)
  }

  private weak var state: VideoEditorState?
  private(set) var task: Task<Void, Never>?

  init(state: VideoEditorState) {
    self.state = state
  }

  /// Returns false when frames are unavailable here, so a shortcut can pass through.
  @discardableResult
  func perform(_ action: VideoEditorFrameAction) -> Bool {
    guard let state, !state.isGIF, !state.isExporting else { return false }
    guard runningAction == nil else { return true }
    guard let target = state.frameTargetAtPlayhead() else {
      fail(VideoEditorFrameRenderer.FrameError.noFrame)
      return true
    }
    runningAction = action
    canCancel = true
    let scale = state.framePixelScale
    task = Task { [weak self] in
      let progress = Task { [weak self] in
        try await Task.sleep(nanoseconds: UInt64(Self.progressDelay * 1_000_000_000))
        self?.showsProgress = true
      }
      do {
        let snapshot = try await VideoEditorExporter.prepareSnapshot(for: state)
        let image = try await VideoEditorFrameRenderer.render(target, from: snapshot)
        try Task.checkCancellation()
        self?.canCancel = false
        try await self?.delivery.deliver(image, scale, action)
      } catch {
        // AVFoundation reports a cancelled render as its own error.
        if !Task.isCancelled { self?.fail(error) }
      }
      progress.cancel()
      self?.finish()
    }
    return true
  }

  func cancel() {
    guard canCancel else { return }
    task?.cancel()
  }

  private func finish() {
    task = nil
    runningAction = nil
    showsProgress = false
    canCancel = false
  }

  private func fail(_ error: Error) {
    DiagnosticLogger.shared.logError(.editor, error, "Video frame grab failed")
    reportFailure(L10n.VideoFrame.failed(error.localizedDescription))
  }
}

extension VideoEditorState {
  /// Pixels per point of the recorded screen, so a frame opens at the size a screenshot would.
  var framePixelScale: CGFloat {
    guard let width = recordingMetadata?.captureSize.width, width > 0, naturalSize.width > 0 else { return 1 }
    return min(3, max(1, naturalSize.width / width))
  }
}
