//
//  CompareDifference.swift
//  Snapzy
//
//  Per-pixel difference of two captures.
//

import CoreGraphics
import Foundation

/// How much one capture differs from the other, pixel by pixel.
///
/// Stores the difference itself (one byte per pixel) rather than a changed/unchanged mask, plus
/// its histogram. A new tolerance then needs no second pass over the captures: the count is a
/// sum over the histogram, and the highlight is thresholded while drawing.
final nonisolated class CompareDifference: @unchecked Sendable {
  /// One byte per cell, written only while `compute` runs.
  final class Plane: @unchecked Sendable {
    let width: Int
    let height: Int
    let data: UnsafeMutablePointer<UInt8>

    init(width: Int, height: Int) throws {
      guard width > 0, height > 0, let memory = calloc(height, width) else { throw CompareError.outOfMemory }
      self.width = width
      self.height = height
      data = memory.assumingMemoryBound(to: UInt8.self)
    }

    deinit { free(data) }
  }

  /// `levels[n]` has one cell per 2ⁿ × 2ⁿ pixels holding the *largest* difference in it.
  /// Averaging would fade a one-pixel line away in a zoomed-out view.
  let levels: [Plane]
  /// Pixel count per difference value in the area both captures cover.
  let histogram: [Int]
  /// Pixels only one capture covers. They always count as changed.
  let uncoveredPixels: Int
  let totalPixels: Int

  private init(levels: [Plane], histogram: [Int], uncoveredPixels: Int) {
    self.levels = levels
    self.histogram = histogram
    self.uncoveredPixels = uncoveredPixels
    totalPixels = levels[0].width * levels[0].height + uncoveredPixels
  }

  var isIdentical: Bool {
    uncoveredPixels == 0 && histogram.dropFirst().allSatisfy { $0 == 0 }
  }

  /// `threshold` is the largest channel difference (0–255) that still counts as unchanged.
  func changedPixels(threshold: Int) -> Int {
    uncoveredPixels + histogram.dropFirst(max(threshold, 0) + 1).reduce(0, +)
  }

  func changedFraction(threshold: Int) -> Double {
    Double(changedPixels(threshold: threshold)) / Double(max(totalPixels, 1))
  }

  // MARK: - Computing

  private static let bandHeight = 512
  private static let stripHeight = 32

  /// Blocking, uses every core, and stops at the next band when the task is cancelled.
  static func compute(_ pair: ComparePair) throws -> CompareDifference {
    let first = pair.older.pixels
    let second = pair.newer.pixels
    let width = min(first.width, second.width)
    let height = min(first.height, second.height)
    let base = try Plane(width: width, height: height)

    try forEachStrip(rows: height) { rows in
      for y in rows {
        writeRow(
          (first.data + y * first.bytesPerRow).assumingMemoryBound(to: UInt32.self),
          (second.data + y * second.bytesPerRow).assumingMemoryBound(to: UInt32.self),
          into: base.data + y * width,
          count: width
        )
      }
    }

    var histogram = [Int](repeating: 0, count: 256)
    for y in 0 ..< height {
      if y % bandHeight == 0 {
        try Task.checkCancellation()
      }
      let row = base.data + y * width
      histogram.withUnsafeMutableBufferPointer { bins in
        for x in 0 ..< width {
          bins[Int(row[x])] += 1
        }
      }
    }

    // Down to a size no zoom shows smaller: without a matching level, cells thinner than an
    // output pixel would be skipped, and small changes with them.
    var levels = [base]
    while let last = levels.last, max(last.width, last.height) > 32 {
      try levels.append(halved(last))
    }

    let covered = width * height
    return CompareDifference(
      levels: levels,
      histogram: histogram,
      uncoveredPixels: first.width * first.height + second.width * second.height - 2 * covered
    )
  }

  /// The largest difference of any channel, alpha included. Both rows are premultiplied, so
  /// the invisible color of a fully transparent pixel cannot count as a change.
  private static func writeRow(
    _ first: UnsafeMutablePointer<UInt32>,
    _ second: UnsafeMutablePointer<UInt32>,
    into output: UnsafeMutablePointer<UInt8>,
    count: Int
  ) {
    for x in 0 ..< count {
      let a = first[x]
      let b = second[x]
      // `output` starts zeroed, and most pixels of a before/after pair are equal.
      if a == b {
        continue
      }
      var largest: Int32 = 0
      var shift: UInt32 = 0
      while shift < 32 {
        let delta = abs(Int32((a >> shift) & 0xFF) - Int32((b >> shift) & 0xFF))
        if delta > largest {
          largest = delta
        }
        shift += 8
      }
      output[x] = UInt8(largest)
    }
  }

  private static func halved(_ source: Plane) throws -> Plane {
    let result = try Plane(width: (source.width + 1) / 2, height: (source.height + 1) / 2)
    try forEachStrip(rows: result.height) { rows in
      for y in rows {
        let top = source.data + y * 2 * source.width
        let bottom = source.data + min(y * 2 + 1, source.height - 1) * source.width
        let output = result.data + y * result.width
        for x in 0 ..< result.width {
          let left = x * 2
          let right = min(left + 1, source.width - 1)
          output[x] = max(top[left], top[right], bottom[left], bottom[right])
        }
      }
    }
    return result
  }

  /// `concurrentPerform` cannot see task cancellation, so work is handed out in bands and the
  /// task is checked between them.
  private static func forEachStrip(rows: Int, _ body: @Sendable (Range<Int>) -> Void) throws {
    var start = 0
    while start < rows {
      try Task.checkCancellation()
      let band = start ..< min(start + bandHeight, rows)
      let strips = (band.count + stripHeight - 1) / stripHeight
      DispatchQueue.concurrentPerform(iterations: strips) { index in
        let lower = band.lowerBound + index * stripHeight
        body(lower ..< min(lower + stripHeight, band.upperBound))
      }
      start = band.upperBound
    }
  }
}
