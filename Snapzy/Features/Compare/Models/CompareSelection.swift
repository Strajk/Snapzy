//
//  CompareSelection.swift
//  Snapzy
//
//  Decides whether a selection can be compared, and which capture is "Before".
//

import Foundation

/// One capture offered for comparison, independent of where it was selected.
nonisolated struct CompareSource: Equatable, Sendable {
  let url: URL
  let capturedAt: Date
  let isScreenshot: Bool
}

extension CompareSource {
  init(record: CaptureHistoryRecord) {
    self.init(
      url: record.fileURL,
      capturedAt: record.capturedAt,
      isScreenshot: record.captureType == .screenshot
    )
  }

  init(item: QuickAccessItem) {
    self.init(
      url: item.url,
      capturedAt: item.capturedAt,
      // Quick Access knows only screenshot and video; a GIF may arrive as either.
      isScreenshot: !item.isVideo && item.url.pathExtension.lowercased() != "gif"
    )
  }
}

nonisolated enum CompareSelection: Equatable {
  case ready(before: CompareSource, after: CompareSource)
  case needsTwoScreenshots
  case containsMedia
  case missingFile(name: String)

  static func resolve(
    _ sources: [CompareSource],
    fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
  ) -> CompareSelection {
    guard sources.count == 2 else { return .needsTwoScreenshots }
    guard sources.allSatisfy(\.isScreenshot) else { return .containsMedia }
    if let missing = sources.first(where: { !fileExists($0.url) }) {
      return .missingFile(name: missing.url.lastPathComponent)
    }

    // Captures taken in the same instant still need a stable order, so that opening the same
    // pair twice never swaps the sides.
    let ordered = sources.sorted {
      $0.capturedAt == $1.capturedAt
        ? $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        : $0.capturedAt < $1.capturedAt
    }
    return .ready(before: ordered[0], after: ordered[1])
  }

  /// Why the comparison cannot open; `nil` when it can.
  var explanation: String? {
    switch self {
    case .ready: nil
    case .needsTwoScreenshots: L10n.Compare.needsTwoScreenshots
    case .containsMedia: L10n.Compare.screenshotsOnly
    case .missingFile(let name): L10n.Compare.fileMissing(name)
    }
  }
}
