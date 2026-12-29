//
//  HistoryTextRecognizer.swift
//  Snapzy
//
//  Reads the text of one History screenshot for the search index.
//

import CoreGraphics
import Foundation
import ImageIO

@MainActor
enum HistoryTextRecognizer {
  /// The built-in engine only: neither `recognizeWithVision` nor `recognizeLayout` looks at the OCR model chosen for
  /// Capture Text, so a custom endpoint cannot receive these images. Its own instance because
  /// - Vision runs at utility priority, behind anything the user is waiting for;
  /// - there is no fast helper: nobody waits here, so a cold model compile is waited out
  ///   instead of indexing a lower-quality reading.
  private static let service = OCRService(
    visionRecognizer: { try await VisionOCRWorker.recognizeText(in: $0, configuration: $1, qos: .utility) },
    fastHelper: nil
  )

  /// Empty when the image has no readable text. `pauseIfNeeded` runs between the tiles of a
  /// large image.
  static func text(
    in url: URL,
    pauseIfNeeded: () async throws -> Void
  ) async throws -> String {
    let access = SandboxFileAccessManager.shared.beginAccessingURL(url)
    defer { access.stop() }

    guard let image = await Task.detached(priority: .utility, operation: { HistoryTextImage(url: url) }).value else {
      throw OCRError.imageConversionFailed
    }
    var tiles: [HistoryTextTileMerger.Tile] = []
    for rect in image.tiles {
      try await pauseIfNeeded()
      try Task.checkCancellation()
      guard let tile = image.tile(rect) else { throw OCRError.imageConversionFailed }
      let request = OCRRequest(
        image: tile,
        preferredLanguageIdentifier: AppLanguageManager.shared.activeOCRLanguageIdentifier
      )
      do {
        guard image.tiles.count > 1 else { return try await service.recognizeWithVision(request).text }
        // The same engine, with positions that map onto the image: the merge needs them.
        let lines = try await service.recognizeLayout(request).lines
        tiles.append(.init(rect: rect, lines: lines.map { line in
          let box = line.boundingBox
          return .init(text: line.text, box: CGRect(
            x: rect.minX + box.minX * rect.width,
            y: rect.minY + (1 - box.maxY) * rect.height,
            width: box.width * rect.width,
            height: box.height * rect.height
          ))
        }))
      } catch OCRError.noTextFound {
        // Kept without lines, so the rows around it still know where the overlap is.
        tiles.append(.init(rect: rect, lines: []))
      }
    }
    let read = tiles
    return await Task.detached(priority: .utility) { HistoryTextTileMerger.text(of: read) }.value
  }
}

/// A decoded screenshot, cut into pieces Vision reads well.
nonisolated struct HistoryTextImage: Sendable {
  /// 256 MB decoded, about three 6K displays. Anything larger is scaled down to fit.
  static let maxDecodedPixels = 64_000_000
  /// Vision scales its input down to find text, and small text disappears in the process:
  /// on macOS 27 it read none of a 1600 x 3072 px scrolling capture with 12 pt text at 2x.
  /// Over 24 layouts with 9 to 16 pt text at 2x, pieces of 1024 px lost nothing, 1280 px
  /// lost 2% and 2048 px lost 31%.
  static let maxTileSide = 1024
  /// Longer than a word and taller than a line, so what one tile cuts is whole in the next
  /// (`HistoryTextTileMerger` relies on it).
  static let tileOverlap = 200

  let image: CGImage
  let tiles: [CGRect]

  init?(url: URL) {
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
      let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
      let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
      width > 0, height > 0
    else { return nil }

    let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: Self.decodedLongSide(width: width, height: height),
    ] as CFDictionary)
    guard let decoded else { return nil }
    image = decoded
    tiles = Self.tiles(width: decoded.width, height: decoded.height)
  }

  func tile(_ rect: CGRect) -> CGImage? {
    tiles.count == 1 ? image : image.cropping(to: rect)
  }

  static func decodedLongSide(width: Int, height: Int) -> Int {
    let scale = min(1, (Double(maxDecodedPixels) / (Double(width) * Double(height))).squareRoot())
    return max(1, Int((Double(max(width, height)) * scale).rounded(.down)))
  }

  static func tiles(width: Int, height: Int) -> [CGRect] {
    spans(height).flatMap { y in
      spans(width).map { x in CGRect(x: x.lowerBound, y: y.lowerBound, width: x.count, height: y.count) }
    }
  }

  /// Even pieces, so the last one is not a sliver.
  private static func spans(_ length: Int) -> [Range<Int>] {
    guard length > maxTileSide else { return [0..<length] }
    let count = Int((Double(length - tileOverlap) / Double(maxTileSide - tileOverlap)).rounded(.up))
    let step = Double(length - tileOverlap) / Double(count)
    return (0..<count).map { index in
      Int(Double(index) * step)..<min(Int((Double(index + 1) * step).rounded(.up)) + tileOverlap, length)
    }
  }
}
