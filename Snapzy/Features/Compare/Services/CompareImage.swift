//
//  CompareImage.swift
//  Snapzy
//
//  Decodes a pair of captures into the same pixel format so they can be compared and
//  drawn without further conversion.
//

import CoreGraphics
import Foundation
import ImageIO

nonisolated enum CompareError: Error, Equatable {
  case missing(name: String)
  case unreadable(name: String)
  case tooLarge(name: String)
  case outOfMemory

  var message: String {
    switch self {
    case .missing(let name): L10n.Compare.fileMissing(name)
    case .unreadable(let name): L10n.Compare.fileUnreadable(name)
    case .tooLarge(let name): L10n.Compare.fileTooLarge(name)
    case .outOfMemory: L10n.Compare.notEnoughMemory
    }
  }
}

/// Premultiplied BGRA, 8 bits per channel, first row on top. Written once while it is created
/// and only read afterwards, so sharing it between threads is safe.
final nonisolated class ComparePixelBuffer: @unchecked Sendable {
  let width: Int
  let height: Int
  let bytesPerRow: Int
  let data: UnsafeMutableRawPointer
  let image: CGImage

  init(width: Int, height: Int, colorSpace: CGColorSpace, draw: (CGContext) -> Void) throws {
    let bytesPerRow = width * 4
    guard width > 0, height > 0, let data = calloc(height, bytesPerRow) else {
      throw CompareError.outOfMemory
    }
    let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    // The provider owns the memory, so an image handed out by `cropping(to:)` stays valid
    // even if it outlives this object.
    guard
      let provider = CGDataProvider(
        dataInfo: nil, data: data, size: bytesPerRow * height,
        releaseData: { _, pointer, _ in free(UnsafeMutableRawPointer(mutating: pointer)) }
      )
    else {
      free(data)
      throw CompareError.outOfMemory
    }
    guard
      let context = CGContext(
        data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
        space: colorSpace, bitmapInfo: bitmapInfo
      ),
      let image = CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
        space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo), provider: provider,
        decode: nil, shouldInterpolate: true, intent: .defaultIntent
      )
    else { throw CompareError.outOfMemory }

    draw(context)
    self.width = width
    self.height = height
    self.bytesPerRow = bytesPerRow
    self.data = data
    self.image = image
  }
}

/// A decoded capture with successively halved copies for fast drawing when zoomed out.
nonisolated struct CompareImage: Sendable {
  /// Zooming out stops halving once a level is about window-sized.
  private static let smallestLevelSide = 2_048

  /// `levels[0]` holds the true pixels.
  let levels: [ComparePixelBuffer]
  /// Pixels per point recorded in the file; `nil` when it does not say (WebP).
  let pixelScale: CGFloat?
  let colorSpace: CGColorSpace

  var pixels: ComparePixelBuffer {
    levels[0]
  }

  var width: Int {
    pixels.width
  }

  var height: Int {
    pixels.height
  }

  init(cgImage: CGImage, pixelScale: CGFloat?, colorSpace: CGColorSpace) throws {
    let bounds = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
    let base = try ComparePixelBuffer(width: cgImage.width, height: cgImage.height, colorSpace: colorSpace) {
      $0.setBlendMode(.copy)
      $0.interpolationQuality = .none
      $0.draw(cgImage, in: bounds)
    }
    var levels = [base]
    while let last = levels.last, max(last.width, last.height) > Self.smallestLevelSide {
      try Task.checkCancellation()
      let size = CGSize(width: (last.width + 1) / 2, height: (last.height + 1) / 2)
      try levels.append(
        ComparePixelBuffer(width: Int(size.width), height: Int(size.height), colorSpace: colorSpace) {
          $0.setBlendMode(.copy)
          $0.interpolationQuality = .medium
          $0.draw(last.image, in: CGRect(origin: .zero, size: size))
        }
      )
    }
    self.levels = levels
    self.pixelScale = pixelScale
    self.colorSpace = colorSpace
  }
}

nonisolated struct ComparePair: Sendable {
  let older: CompareImage
  let newer: CompareImage

  /// The smallest rectangle that holds both captures when their top-left corners meet.
  var unionSize: CGSize {
    CGSize(width: max(older.width, newer.width), height: max(older.height, newer.height))
  }

  var hasDifferentSizes: Bool {
    older.width != newer.width || older.height != newer.height
  }

  /// Only when both files say so: a missing density is not a mismatch.
  var hasDifferentScales: Bool {
    guard let first = older.pixelScale, let second = newer.pixelScale else { return false }
    return abs(first - second) > 0.01
  }
}

nonisolated enum CompareImageLoader {
  /// A 32 768 px scrolling capture, the longest Snapzy makes, of a 6K-wide window still fits.
  /// Beyond this a pair would need several gigabytes.
  static let maximumPixelCount = 200_000_000

  /// Blocking and cancellable; call it off the main thread.
  static func load(older: URL, newer: URL) throws -> ComparePair {
    let first = try source(at: older)
    let second = try source(at: newer)
    let space = workingColorSpace(first.image.colorSpace, second.image.colorSpace)
    try Task.checkCancellation()
    let olderImage = try autoreleasepool {
      try CompareImage(cgImage: first.image, pixelScale: first.pixelScale, colorSpace: space)
    }
    try Task.checkCancellation()
    let newerImage = try autoreleasepool {
      try CompareImage(cgImage: second.image, pixelScale: second.pixelScale, colorSpace: space)
    }
    return ComparePair(older: olderImage, newer: newerImage)
  }

  /// Captures that share a profile are compared as they are, so conversion rounding cannot
  /// invent differences. Otherwise both are converted to Display P3: numbers from different
  /// profiles do not mean the same color, and sRGB would clip away wide-gamut changes.
  static func workingColorSpace(_ first: CGColorSpace?, _ second: CGColorSpace?) -> CGColorSpace {
    if let first, let second, CFEqual(first, second), canRender(in: first) {
      return first
    }
    return CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
  }

  private static func canRender(in space: CGColorSpace) -> Bool {
    guard space.model == .rgb, space.supportsOutput else { return false }
    return CGContext(
      data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: space,
      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    ) != nil
  }

  private static func source(at url: URL) throws -> (image: CGImage, pixelScale: CGFloat?) {
    let name = url.lastPathComponent
    guard FileManager.default.fileExists(atPath: url.path) else { throw CompareError.missing(name: name) }
    // Not cached: the pixels are copied into our own buffer right away, and a cached decode
    // would keep a second full-size copy of a long capture alive.
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    guard
      let source = CGImageSourceCreateWithURL(url as CFURL, options),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
      let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
      width > 0, height > 0
    else { throw CompareError.unreadable(name: name) }
    // Checked before decoding, from the header alone.
    guard width <= maximumPixelCount / height else { throw CompareError.tooLarge(name: name) }
    guard let image = CGImageSourceCreateImageAtIndex(source, 0, options) else {
      throw CompareError.unreadable(name: name)
    }
    return (image, QuickAccessImageOptimizer.nativeScale(from: properties))
  }
}
