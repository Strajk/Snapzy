//
//  HistoryTextTileMerger.swift
//  Snapzy
//
//  Puts the lines read in the overlapping tiles of one image back together.
//

import CoreGraphics

/// Without this, every seam would leave half words in the index ("Cannot rea" from one tile,
/// "nnot read" from the next) and phrases crossing a seam could not be found or shown whole.
nonisolated enum HistoryTextTileMerger {
  struct Line: Equatable {
    var text: String
    /// Pixels of the whole image, y down.
    var box: CGRect
  }

  struct Tile {
    let rect: CGRect
    let lines: [Line]
  }

  /// Two readings of one line place it a few pixels apart.
  private static let tolerance: CGFloat = 8

  /// `tiles` row by row, left to right.
  static func text(of tiles: [Tile]) -> String {
    var rows: [[Tile]] = []
    for tile in tiles {
      if rows.last?.first?.rect.minY == tile.rect.minY {
        rows[rows.count - 1].append(tile)
      } else {
        rows.append([tile])
      }
    }

    var result: [Line] = []
    var previous: [Line] = []
    for (index, row) in rows.enumerated() {
      let rect = row[0].rect
      // A line belongs to the row whose half of the overlap its centre is in. That row has it
      // whole, and pieces of lines cut by the top or bottom edge fall outside.
      let top = index == 0 ? -CGFloat.infinity : (rows[index - 1][0].rect.maxY + rect.minY) / 2
      let bottom = index == rows.count - 1 ? CGFloat.infinity : (rect.maxY + rows[index + 1][0].rect.minY) / 2

      var merged: [Line] = []
      for line in row.flatMap(\.lines) {
        let center = CGPoint(x: line.box.midX, y: line.box.midY)
        guard center.y >= top - tolerance, center.y < bottom + tolerance else { continue }
        if center.y < top + tolerance, previous.contains(where: { $0.box.contains(center) }) { continue }

        if let left = merged.firstIndex(where: { continues($0.box, line.box) }) {
          merged[left] = Line(text: joined(merged[left], line), box: merged[left].box.union(line.box))
        } else {
          merged.append(line)
        }
      }
      result += merged
      previous = merged
    }
    return result.map(\.text).joined(separator: "\n")
  }

  private static func continues(_ left: CGRect, _ right: CGRect) -> Bool {
    let shared = left.intersection(right)
    return !shared.isNull && shared.width > 0 && shared.height > min(left.height, right.height) / 2
  }

  /// Joined where both readings agree, which skips what the edge cut off on either side.
  private static func joined(_ left: Line, _ right: Line) -> String {
    let shared = left.box.intersection(right.box).width
    let leftText = Array(left.text)
    let rightText = Array(right.text)
    // Letters differ in width, so look a little further than the overlap.
    func reach(_ count: Int, _ width: CGFloat) -> Int {
      min(count, Int(CGFloat(count) * shared / max(width, 1) * 1.5) + 4)
    }
    let tailStart = leftText.count - reach(leftText.count, left.box.width)
    let tail = leftText[tailStart...].map { $0.lowercased() }
    let head = rightText.prefix(reach(rightText.count, right.box.width)).map { $0.lowercased() }

    var best = (length: 0, tailEnd: 0, headEnd: 0)
    var lengths = [Int](repeating: 0, count: head.count + 1)
    for i in tail.indices {
      for j in head.indices.reversed() {
        lengths[j + 1] = tail[i] == head[j] ? lengths[j] + 1 : 0
        if lengths[j + 1] >= best.length, lengths[j + 1] > 0 {
          best = (lengths[j + 1], i + 1, j + 1)
        }
      }
    }
    guard best.length >= min(3, leftText.count, rightText.count) else { return left.text + " " + right.text }
    return String(leftText[..<(tailStart + best.tailEnd)]) + String(rightText[best.headEnd...])
  }
}
