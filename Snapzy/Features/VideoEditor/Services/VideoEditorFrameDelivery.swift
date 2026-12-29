//
//  VideoEditorFrameDelivery.swift
//  Snapzy
//
//  Hands a grabbed video frame to the clipboard, the screenshot pipeline or Annotate.
//

import CoreGraphics
import Foundation

/// Where a finished frame goes. Replaceable, so tests never touch the real clipboard or folders.
@MainActor
struct VideoEditorFrameDelivery {
  var deliver: @MainActor (_ image: CGImage, _ scale: CGFloat, _ action: VideoEditorFrameAction) async throws -> Void

  static let live = VideoEditorFrameDelivery { image, scale, action in
    switch action {
    case .copy: try await copy(image, scale: scale)
    case .save: try await save(image, scale: scale)
    case .annotate: try await annotate(image, scale: scale)
    }
  }

  private static func copy(_ image: CGImage, scale: CGFloat) async throws {
    // Written through the screenshot encoder, so format, color profile and name match a saved one.
    let url = try await write(image, scale: scale, to: TempCaptureManager.shared.tempCaptureDirectory)
    await Task.detached(priority: .userInitiated) {
      await ClipboardHelper.copyImageOffMain(from: url)
    }.value
    // Pasting reads the file, so it has to stay unless the clipboard holds image data only.
    if ClipboardImageContentOption.current() == .imageOnly, !ClipboardHelper.isReferencedByGeneralPasteboard(url) {
      try? FileManager.default.removeItem(at: url)
    }
    AppToastManager.shared.show(message: L10n.VideoFrame.copied, style: .success)
  }

  private static func save(_ image: CGImage, scale: CGFloat) async throws {
    // "Save" is an explicit request, so it reaches the export folder even when screenshots are not
    // saved automatically. "Ask where to save" starts from a temporary file.
    let asks = AutomationStore.shared.isAskSaveLocationEnabled(for: .screenshot)
    let url = try await write(image, scale: scale, to: captureDirectory(saveOverride: asks ? nil : true))
    SoundManager.playScreenshotCapture()
    await PostCaptureActionHandler.shared.handleScreenshotCapture(url: url)
    if !PreferencesManager.shared.isActionEnabled(.showQuickAccess, for: .screenshot) {
      AppToastManager.shared.show(message: L10n.VideoFrame.saved, style: .success)
    }
  }

  private static func annotate(_ image: CGImage, scale: CGFloat) async throws {
    let url = try await write(image, scale: scale, to: captureDirectory(saveOverride: nil))
    let showsCard = PreferencesManager.shared.isActionEnabled(.showQuickAccess, for: .screenshot)
    if !showsCard, AutomationStore.shared.isAskSaveLocationEnabled(for: .screenshot) {
      // Asking may move the file, and without a card nothing reports where to. Annotate can
      // save it anywhere, so open the temporary capture instead of losing track of it.
      await PostCaptureActionHandler.shared.addScreenshotToHistory(url: url)
      AnnotateManager.shared.openAnnotation(url: url)
      return
    }
    if let item = await PostCaptureActionHandler.shared.handleScreenshotCapture(url: url) {
      AnnotateManager.shared.openAnnotation(for: item)
    } else if !PreferencesManager.shared.isActionEnabled(.openAnnotate, for: .screenshot) {
      AnnotateManager.shared.openAnnotation(url: url)
    }
  }

  private static func captureDirectory(saveOverride: Bool?) throws -> URL {
    guard let export = SandboxFileAccessManager.shared.ensureExportDirectoryForOperation(
      promptMessage: L10n.Recording.chooseSaveLocationMessage
    ) else {
      throw CaptureError.saveFailed(L10n.ScreenCapture.saveLocationPermissionRequired)
    }
    return TempCaptureManager.shared.resolveSaveDirectory(
      for: .screenshot, exportDirectory: export, saveOverride: saveOverride
    )
  }

  private static func write(_ image: CGImage, scale: CGFloat, to directory: URL) async throws -> URL {
    let result = await ScreenCaptureManager.shared.saveProcessedImage(
      image, to: directory, format: ImageFormatOption.current.format, scaleFactor: scale, emitCompletion: false
    )
    switch result {
    case .success(let url): return url
    case .failure(let error): throw error
    case .copiedToClipboard: throw CaptureError.saveFailed(L10n.ScreenCapture.failedToWriteImageToDisk)
    }
  }
}
