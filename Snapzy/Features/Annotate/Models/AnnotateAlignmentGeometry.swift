//
//  AnnotateAlignmentGeometry.swift
//  Snapzy
//
//  Pure math behind the Annotate alignment guides and the align / distribute
//  commands. Rectangles are the items' visible bounds in image coordinates
//  (y-up: the visual top is maxY). No AppKit, no state.
//

import CoreGraphics
import Foundation

// MARK: - Axis helpers

nonisolated enum AnnotateAlignmentAxis: Equatable {
  /// Positions along x, so its guide lines are vertical.
  case x
  /// Positions along y, so its guide lines are horizontal.
  case y

  var cross: AnnotateAlignmentAxis { self == .x ? .y : .x }
}

nonisolated private extension CGRect {
  func lower(_ axis: AnnotateAlignmentAxis) -> CGFloat { axis == .x ? minX : minY }
  func upper(_ axis: AnnotateAlignmentAxis) -> CGFloat { axis == .x ? maxX : maxY }
  func middle(_ axis: AnnotateAlignmentAxis) -> CGFloat { axis == .x ? midX : midY }
  func length(_ axis: AnnotateAlignmentAxis) -> CGFloat { axis == .x ? width : height }

  func replacing(_ axis: AnnotateAlignmentAxis, lower: CGFloat, length: CGFloat) -> CGRect {
    axis == .x
      ? CGRect(x: lower, y: minY, width: length, height: height)
      : CGRect(x: minX, y: lower, width: width, height: length)
  }
}

// MARK: - Guides

/// What the canvas draws while a gesture is snapped.
nonisolated struct AnnotateAlignmentGuides: Equatable {
  /// A line through everything that shares `position` on `axis`, running from
  /// `crossMin` to `crossMax` on the other axis.
  struct Line: Equatable {
    var axis: AnnotateAlignmentAxis
    var position: CGFloat
    var crossMin: CGFloat
    var crossMax: CGFloat
  }

  /// One of several equal gaps between neighbors along `axis`.
  struct Gap: Equatable {
    var axis: AnnotateAlignmentAxis
    var start: CGFloat
    var end: CGFloat
    var crossMin: CGFloat
    var crossMax: CGFloat

    var length: CGFloat { end - start }
  }

  var lines: [Line] = []
  var gaps: [Gap] = []

  var isEmpty: Bool { lines.isEmpty && gaps.isEmpty }
}

// MARK: - Snapping

/// Everything a gesture can snap to. Built once when a gesture starts snapping:
/// positions are sorted up front so each pointer move is a few binary searches
/// plus one pass over the neighbors, with no per-item allocation.
nonisolated struct AnnotateSnapTargets {
  /// Positions closer than this count as the same line. Guards against floating
  /// point noise only; it is far below anything visible.
  static let coincidence: CGFloat = 0.01
  /// Gaps smaller than this are touching items, not spacing.
  private static let minimumGap: CGFloat = 0.5

  private struct Mark {
    let position: CGFloat
    let crossMin: CGFloat
    let crossMax: CGFloat
  }

  /// Edges snap to edges and centers to centers. Mixing them would offer an
  /// edge-on-center match every few points and make the guides noise.
  private struct Marks {
    var edges: [Mark] = []
    var centers: [Mark] = []
  }

  private let x: Marks
  private let y: Marks
  private let neighbors: [CGRect]

  /// - Parameters:
  ///   - items: visible bounds of the annotations that stay put.
  ///   - canvas: image or applied crop; its edges and center attract.
  ///   - image: the image when it is not the canvas (a crop expanded past it);
  ///     only its edges attract.
  init(items: [CGRect], canvas: CGRect, image: CGRect? = nil) {
    let usable = items.filter { Self.isUsable($0) }
    neighbors = usable
    x = Self.marks(.x, items: usable, canvas: canvas, image: image)
    y = Self.marks(.y, items: usable, canvas: canvas, image: image)
  }

  private static func isUsable(_ rect: CGRect) -> Bool {
    !rect.isNull && rect.minX.isFinite && rect.minY.isFinite && rect.maxX.isFinite && rect.maxY.isFinite
  }

  private static func marks(
    _ axis: AnnotateAlignmentAxis,
    items: [CGRect],
    canvas: CGRect,
    image: CGRect?
  ) -> Marks {
    var marks = Marks()
    marks.edges.reserveCapacity(items.count * 2 + 4)
    marks.centers.reserveCapacity(items.count + 1)
    func add(_ rect: CGRect, center: Bool) {
      let crossMin = rect.lower(axis.cross)
      let crossMax = rect.upper(axis.cross)
      marks.edges.append(Mark(position: rect.lower(axis), crossMin: crossMin, crossMax: crossMax))
      marks.edges.append(Mark(position: rect.upper(axis), crossMin: crossMin, crossMax: crossMax))
      if center {
        marks.centers.append(Mark(position: rect.middle(axis), crossMin: crossMin, crossMax: crossMax))
      }
    }
    for item in items { add(item, center: true) }
    if isUsable(canvas) { add(canvas, center: true) }
    if let image, isUsable(image) { add(image, center: false) }
    marks.edges.sort { $0.position < $1.position }
    marks.centers.sort { $0.position < $1.position }
    return marks
  }

  private func marks(_ axis: AnnotateAlignmentAxis) -> Marks { axis == .x ? x : y }

  // MARK: Move

  /// Snaps a rigidly moving rectangle. Returns the extra offset to apply and the
  /// guides for where it ends up.
  func move(_ rect: CGRect, tolerance: CGFloat) -> (offset: CGVector, guides: AnnotateAlignmentGuides) {
    let dx = moveDelta(rect, axis: .x, tolerance: tolerance) ?? 0
    let dy = moveDelta(rect, axis: .y, tolerance: tolerance) ?? 0
    let snapped = rect.offsetBy(dx: dx, dy: dy)

    // Guides come from the final position, so they never claim a line-up that
    // the snap on the other axis broke.
    var guides = AnnotateAlignmentGuides()
    for axis in [AnnotateAlignmentAxis.x, .y] {
      appendLine(axis, edge: snapped.lower(axis), rect: snapped, to: &guides)
      appendLine(axis, edge: snapped.upper(axis), rect: snapped, to: &guides)
      // Items of one size share all three lines; with both edges marked the center one
      // adds nothing and would strike through their text.
      if guides.lines.lazy.filter({ $0.axis == axis }).count < 2 {
        appendLine(axis, center: snapped.middle(axis), rect: snapped, to: &guides)
      }
      appendEqualGaps(axis, around: snapped, to: &guides)
    }
    return (CGVector(dx: dx, dy: dy), guides)
  }

  private func moveDelta(_ rect: CGRect, axis: AnnotateAlignmentAxis, tolerance: CGFloat) -> CGFloat? {
    let marks = marks(axis)
    var best: CGFloat?
    // Strictly closer wins, so on a tie line-ups beat spacing.
    func consider(_ delta: CGFloat?) {
      guard let delta, abs(delta) <= tolerance else { return }
      if let current = best, abs(delta) >= abs(current) - Self.coincidence { return }
      best = delta
    }
    consider(Self.nearestDelta(to: rect.lower(axis), in: marks.edges))
    consider(Self.nearestDelta(to: rect.upper(axis), in: marks.edges))
    consider(Self.nearestDelta(to: rect.middle(axis), in: marks.centers))

    let before = neighborBefore(rect.lower(axis), axis: axis, crossOf: rect, slack: tolerance)
    let after = neighborAfter(rect.upper(axis), axis: axis, crossOf: rect, slack: tolerance)
    if let before, let after {
      let slack = after.lower(axis) - before.upper(axis) - rect.length(axis)
      if slack / 2 >= Self.minimumGap {
        consider(before.upper(axis) + slack / 2 - rect.lower(axis))
      }
    }
    if let before {
      let row = Self.crossOverlap(before, rect, axis)
      if let previous = neighborBefore(before.lower(axis), axis: axis, cross: row, slack: 0) {
        let gap = before.lower(axis) - previous.upper(axis)
        if gap >= Self.minimumGap { consider(before.upper(axis) + gap - rect.lower(axis)) }
      }
    }
    if let after {
      let row = Self.crossOverlap(after, rect, axis)
      if let next = neighborAfter(after.upper(axis), axis: axis, cross: row, slack: 0) {
        let gap = next.lower(axis) - after.upper(axis)
        if gap >= Self.minimumGap { consider(after.lower(axis) - gap - rect.upper(axis)) }
      }
    }
    return best
  }

  // MARK: Resize

  /// Which way the dragged corner faces on each axis: -1 moves the lower edge,
  /// 1 the upper edge.
  struct Corner: Equatable {
    var x: Int
    var y: Int

    /// The same corner after turning the item counterclockwise by 90° steps.
    func rotated(quarterTurns: Int) -> Corner {
      switch ((quarterTurns % 4) + 4) % 4 {
      case 1: Corner(x: -y, y: x)
      case 2: Corner(x: -x, y: -y)
      case 3: Corner(x: y, y: -x)
      default: self
      }
    }
  }

  /// Snaps the edges `corner` moves. The opposite edges stay fixed, or mirror the
  /// move when `fromCenter`. `keepsAspect` holds the proposed width : height, so
  /// only the closer edge can snap.
  func resize(
    _ proposed: CGRect,
    corner: Corner,
    fromCenter: Bool,
    keepsAspect: Bool,
    minimumSize: CGFloat,
    tolerance: CGFloat
  ) -> (rect: CGRect, guides: AnnotateAlignmentGuides) {
    let growX = outwardDelta(proposed, axis: .x, sign: corner.x, fromCenter: fromCenter, tolerance: tolerance)
    let growY = outwardDelta(proposed, axis: .y, sign: corner.y, fromCenter: fromCenter, tolerance: tolerance)
    var rect = proposed
    if keepsAspect {
      if let scale = aspectScale(
        proposed, growX: growX, growY: growY, fromCenter: fromCenter, tolerance: tolerance
      ), min(proposed.width, proposed.height) * scale >= minimumSize {
        rect = Self.resized(rect, .x, to: proposed.width * scale, sign: corner.x, fromCenter: fromCenter)
        rect = Self.resized(rect, .y, to: proposed.height * scale, sign: corner.y, fromCenter: fromCenter)
      }
    } else {
      let factor: CGFloat = fromCenter ? 2 : 1
      for (axis, grow, sign) in [(AnnotateAlignmentAxis.x, growX, corner.x), (.y, growY, corner.y)] {
        guard let grow else { continue }
        let length = proposed.length(axis) + grow * factor
        guard length >= minimumSize else { continue }
        rect = Self.resized(rect, axis, to: length, sign: sign, fromCenter: fromCenter)
      }
    }

    var guides = AnnotateAlignmentGuides()
    for (axis, sign) in [(AnnotateAlignmentAxis.x, corner.x), (.y, corner.y)] {
      if fromCenter || sign < 0 { appendLine(axis, edge: rect.lower(axis), rect: rect, to: &guides) }
      if fromCenter || sign > 0 { appendLine(axis, edge: rect.upper(axis), rect: rect, to: &guides) }
    }
    return (rect, guides)
  }

  /// How far the moving edge should travel outward (negative: inward) to snap.
  private func outwardDelta(
    _ rect: CGRect,
    axis: AnnotateAlignmentAxis,
    sign: Int,
    fromCenter: Bool,
    tolerance: CGFloat
  ) -> CGFloat? {
    let edges = marks(axis).edges
    var best: CGFloat?
    func consider(_ delta: CGFloat?) {
      guard let delta, abs(delta) <= tolerance else { return }
      if let current = best, abs(delta) >= abs(current) { return }
      best = delta
    }
    if fromCenter || sign > 0 { consider(Self.nearestDelta(to: rect.upper(axis), in: edges)) }
    if fromCenter || sign < 0 { consider(Self.nearestDelta(to: rect.lower(axis), in: edges).map { -$0 }) }
    return best
  }

  /// Scale that puts one moving edge on its target. On a wide or tall box a small
  /// step on the short side is a big one on the long side, so a candidate counts
  /// only when both edges stay within the snap distance.
  private func aspectScale(
    _ rect: CGRect,
    growX: CGFloat?,
    growY: CGFloat?,
    fromCenter: Bool,
    tolerance: CGFloat
  ) -> CGFloat? {
    guard rect.width > 0, rect.height > 0 else { return nil }
    let factor: CGFloat = fromCenter ? 2 : 1
    var best: (scale: CGFloat, travel: CGFloat)?
    for (grow, length) in [(growX, rect.width), (growY, rect.height)] {
      guard let grow else { continue }
      let scale = (length + grow * factor) / length
      let travel = max(rect.width, rect.height) * abs(scale - 1) / factor
      guard travel <= tolerance else { continue }
      if let current = best, travel >= current.travel { continue }
      best = (scale, travel)
    }
    return best?.scale
  }

  private static func resized(
    _ rect: CGRect,
    _ axis: AnnotateAlignmentAxis,
    to length: CGFloat,
    sign: Int,
    fromCenter: Bool
  ) -> CGRect {
    let lower: CGFloat = if fromCenter {
      rect.middle(axis) - length / 2
    } else if sign < 0 {
      rect.upper(axis) - length
    } else {
      rect.lower(axis)
    }
    return rect.replacing(axis, lower: lower, length: length)
  }

  // MARK: Endpoint

  /// Snaps one end of a line or arrow. A point has no edges of its own, so it
  /// takes edges and centers alike, and `anchor` (the other end) makes the line
  /// exactly horizontal or vertical.
  func point(
    _ point: CGPoint,
    anchor: CGPoint,
    tolerance: CGFloat
  ) -> (point: CGPoint, guides: AnnotateAlignmentGuides) {
    func snapped(_ value: CGFloat, _ anchorValue: CGFloat, _ axis: AnnotateAlignmentAxis) -> CGFloat {
      let marks = marks(axis)
      let deltas = (
        anchorValue - value,
        Self.nearestDelta(to: value, in: marks.edges) ?? .infinity,
        Self.nearestDelta(to: value, in: marks.centers) ?? .infinity
      )
      var best = deltas.0
      if abs(deltas.1) < abs(best) { best = deltas.1 }
      if abs(deltas.2) < abs(best) { best = deltas.2 }
      return abs(best) <= tolerance ? value + best : value
    }
    let result = CGPoint(x: snapped(point.x, anchor.x, .x), y: snapped(point.y, anchor.y, .y))
    let rect = CGRect(origin: result, size: .zero)

    var guides = AnnotateAlignmentGuides()
    for (axis, value, anchorValue, anchorCross) in [
      (AnnotateAlignmentAxis.x, result.x, anchor.x, anchor.y),
      (.y, result.y, anchor.y, anchor.x),
    ] {
      appendLine(axis, edge: value, rect: rect, to: &guides)
      appendLine(axis, center: value, rect: rect, to: &guides)
      if abs(value - anchorValue) <= Self.coincidence {
        let cross = rect.lower(axis.cross)
        Self.append(
          .init(axis: axis, position: value, crossMin: min(cross, anchorCross), crossMax: max(cross, anchorCross)),
          to: &guides
        )
      }
    }
    return (result, guides)
  }

  // MARK: Guide lines

  private func appendLine(
    _ axis: AnnotateAlignmentAxis, edge: CGFloat, rect: CGRect, to guides: inout AnnotateAlignmentGuides
  ) {
    appendLine(axis, at: edge, marks: marks(axis).edges, rect: rect, to: &guides)
  }

  private func appendLine(
    _ axis: AnnotateAlignmentAxis, center: CGFloat, rect: CGRect, to guides: inout AnnotateAlignmentGuides
  ) {
    appendLine(axis, at: center, marks: marks(axis).centers, rect: rect, to: &guides)
  }

  /// One line spanning the moving rectangle and every mark at `position`.
  private func appendLine(
    _ axis: AnnotateAlignmentAxis,
    at position: CGFloat,
    marks: [Mark],
    rect: CGRect,
    to guides: inout AnnotateAlignmentGuides
  ) {
    var index = Self.lowerBound(of: position - Self.coincidence, in: marks)
    guard index < marks.count, marks[index].position <= position + Self.coincidence else { return }
    var line = AnnotateAlignmentGuides.Line(
      axis: axis, position: position, crossMin: rect.lower(axis.cross), crossMax: rect.upper(axis.cross)
    )
    while index < marks.count, marks[index].position <= position + Self.coincidence {
      line.crossMin = min(line.crossMin, marks[index].crossMin)
      line.crossMax = max(line.crossMax, marks[index].crossMax)
      index += 1
    }
    Self.append(line, to: &guides)
  }

  /// Merges lines at one position, so a zero-width item or an edge that is also a
  /// center is not stroked twice.
  private static func append(_ line: AnnotateAlignmentGuides.Line, to guides: inout AnnotateAlignmentGuides) {
    if let index = guides.lines.firstIndex(where: {
      $0.axis == line.axis && abs($0.position - line.position) <= coincidence
    }) {
      guides.lines[index].crossMin = min(guides.lines[index].crossMin, line.crossMin)
      guides.lines[index].crossMax = max(guides.lines[index].crossMax, line.crossMax)
    } else {
      guides.lines.append(line)
    }
  }

  // MARK: Equal spacing

  /// Marks the gaps around `rect` that repeat: the ones on both of its sides, or
  /// the one next to it and those further along the same row.
  private func appendEqualGaps(
    _ axis: AnnotateAlignmentAxis, around rect: CGRect, to guides: inout AnnotateAlignmentGuides
  ) {
    let before = gapRun(axis, from: rect, forward: false)
    let after = gapRun(axis, from: rect, forward: true)
    if let first = before.first, let second = after.first,
       abs(first.length - second.length) <= Self.coincidence {
      guides.gaps += before + after
      return
    }
    if before.count > 1 { guides.gaps += before }
    if after.count > 1 { guides.gaps += after }
  }

  /// Consecutive equal gaps walking away from `rect`, starting with its own.
  private func gapRun(
    _ axis: AnnotateAlignmentAxis, from rect: CGRect, forward: Bool
  ) -> [AnnotateAlignmentGuides.Gap] {
    var run: [AnnotateAlignmentGuides.Gap] = []
    var current = rect
    var row = (rect.lower(axis.cross), rect.upper(axis.cross))
    while let next = forward
      ? neighborAfter(current.upper(axis), axis: axis, cross: row, slack: Self.coincidence)
      : neighborBefore(current.lower(axis), axis: axis, cross: row, slack: Self.coincidence) {
      let start = forward ? current.upper(axis) : next.upper(axis)
      let end = forward ? next.lower(axis) : current.lower(axis)
      guard end - start >= Self.minimumGap else { break }
      if let first = run.first, abs(first.length - (end - start)) > Self.coincidence { break }
      // Narrow to what both share, so every marked gap lies between facing sides.
      row = (max(row.0, next.lower(axis.cross)), min(row.1, next.upper(axis.cross)))
      run.append(.init(axis: axis, start: start, end: end, crossMin: row.0, crossMax: row.1))
      current = next
    }
    return run
  }

  private static func crossOverlap(
    _ first: CGRect, _ second: CGRect, _ axis: AnnotateAlignmentAxis
  ) -> (CGFloat, CGFloat) {
    (
      max(first.lower(axis.cross), second.lower(axis.cross)),
      min(first.upper(axis.cross), second.upper(axis.cross))
    )
  }

  private func neighborBefore(
    _ position: CGFloat, axis: AnnotateAlignmentAxis, crossOf rect: CGRect, slack: CGFloat
  ) -> CGRect? {
    neighborBefore(
      position, axis: axis, cross: (rect.lower(axis.cross), rect.upper(axis.cross)), slack: slack
    )
  }

  private func neighborAfter(
    _ position: CGFloat, axis: AnnotateAlignmentAxis, crossOf rect: CGRect, slack: CGFloat
  ) -> CGRect? {
    neighborAfter(
      position, axis: axis, cross: (rect.lower(axis.cross), rect.upper(axis.cross)), slack: slack
    )
  }

  /// Closest item that ends before `position` in the same row (its cross range
  /// overlaps `cross`). `slack` tolerates a slight overlap the snap would undo.
  private func neighborBefore(
    _ position: CGFloat, axis: AnnotateAlignmentAxis, cross: (CGFloat, CGFloat), slack: CGFloat
  ) -> CGRect? {
    var best: CGRect?
    for item in neighbors
    where item.upper(axis) <= position + slack && item.lower(axis) < position
      && item.lower(axis.cross) < cross.1 && item.upper(axis.cross) > cross.0 {
      if let current = best, item.upper(axis) <= current.upper(axis) { continue }
      best = item
    }
    return best
  }

  private func neighborAfter(
    _ position: CGFloat, axis: AnnotateAlignmentAxis, cross: (CGFloat, CGFloat), slack: CGFloat
  ) -> CGRect? {
    var best: CGRect?
    for item in neighbors
    where item.lower(axis) >= position - slack && item.upper(axis) > position
      && item.lower(axis.cross) < cross.1 && item.upper(axis.cross) > cross.0 {
      if let current = best, item.lower(axis) >= current.lower(axis) { continue }
      best = item
    }
    return best
  }

  // MARK: Search

  private static func nearestDelta(to value: CGFloat, in marks: [Mark]) -> CGFloat? {
    let index = lowerBound(of: value, in: marks)
    let above = index < marks.count ? marks[index].position - value : nil
    let below = index > 0 ? marks[index - 1].position - value : nil
    guard let above else { return below }
    guard let below else { return above }
    return abs(below) < above ? below : above
  }

  /// Index of the first mark at or after `value`.
  private static func lowerBound(of value: CGFloat, in marks: [Mark]) -> Int {
    var low = 0
    var high = marks.count
    while low < high {
      let middle = (low + high) / 2
      if marks[middle].position < value { low = middle + 1 } else { high = middle }
    }
    return low
  }
}

// MARK: - Align & distribute

nonisolated enum AnnotateAlignmentAction: String, CaseIterable, Identifiable, Sendable {
  case left
  case center
  case right
  case top
  case middle
  case bottom
  case distributeHorizontally
  case distributeVertically

  var id: String { rawValue }

  var isDistribution: Bool { self == .distributeHorizontally || self == .distributeVertically }

  var minimumItemCount: Int { isDistribution ? 3 : 2 }

  /// Offsets, in the order of `rects`, or nil when there are too few items or
  /// nothing would move.
  func offsets(for rects: [CGRect]) -> [CGVector]? {
    guard rects.count >= minimumItemCount else { return nil }
    let union = rects.dropFirst().reduce(rects[0]) { $0.union($1) }
    let offsets: [CGVector] = switch self {
    case .left: rects.map { CGVector(dx: union.minX - $0.minX, dy: 0) }
    case .center: rects.map { CGVector(dx: union.midX - $0.midX, dy: 0) }
    case .right: rects.map { CGVector(dx: union.maxX - $0.maxX, dy: 0) }
    case .top: rects.map { CGVector(dx: 0, dy: union.maxY - $0.maxY) }
    case .middle: rects.map { CGVector(dx: 0, dy: union.midY - $0.midY) }
    case .bottom: rects.map { CGVector(dx: 0, dy: union.minY - $0.minY) }
    case .distributeHorizontally: Self.distribution(rects, .x).map { CGVector(dx: $0, dy: 0) }
    case .distributeVertically: Self.distribution(rects, .y).map { CGVector(dx: 0, dy: $0) }
    }
    let threshold = AnnotateSnapTargets.coincidence
    guard offsets.contains(where: { abs($0.dx) > threshold || abs($0.dy) > threshold }) else { return nil }
    return offsets
  }

  /// Keeps the first and last item where they are and evens out what is between
  /// them: equal gaps when everything fits, equally spaced centers when it does
  /// not (equal negative gaps could reorder items of different sizes).
  private static func distribution(_ rects: [CGRect], _ axis: AnnotateAlignmentAxis) -> [CGFloat] {
    let order = rects.indices.sorted {
      let first = rects[$0].middle(axis)
      let second = rects[$1].middle(axis)
      return first == second ? $0 < $1 : first < second
    }
    let first = rects[order[0]]
    let last = rects[order[order.count - 1]]
    let steps = CGFloat(order.count - 1)
    let total = order.reduce(CGFloat(0)) { $0 + rects[$1].length(axis) }
    let gap = (last.upper(axis) - first.lower(axis) - total) / steps
    var offsets = [CGFloat](repeating: 0, count: rects.count)

    if gap >= 0 {
      var cursor = first.upper(axis) + gap
      for index in order.dropFirst().dropLast() {
        offsets[index] = cursor - rects[index].lower(axis)
        cursor += rects[index].length(axis) + gap
      }
    } else {
      let step = (last.middle(axis) - first.middle(axis)) / steps
      for (position, index) in order.enumerated().dropFirst().dropLast() {
        offsets[index] = first.middle(axis) + step * CGFloat(position) - rects[index].middle(axis)
      }
    }
    return offsets
  }
}
