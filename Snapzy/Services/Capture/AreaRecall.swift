import CoreGraphics

/// A snapshot for one overlay session. Browsing and moving never update the
/// saved rectangles until the user actually takes the shot.
struct AreaRecall {
  private let areas: [CGRect]
  private var index: Int
  var position: String { "\(index + 1)/\(areas.count)" }
  private(set) var rect: CGRect
  private var anchor: (pointer: CGPoint, rect: CGRect)?

  init?(areas: [CGRect], older: Bool) {
    guard !areas.isEmpty else { return nil }
    self.areas = areas
    index = older ? 0 : areas.count - 1
    rect = areas[index]
  }

  mutating func cycle(older: Bool) {
    index = (index + (older ? 1 : -1) + areas.count) % areas.count
    rect = areas[index]
    anchor = nil
  }

  mutating func beginMove(at pointer: CGPoint) {
    if anchor == nil { anchor = (pointer, rect) }
  }

  mutating func move(to pointer: CGPoint, screens: [CGRect]) {
    guard let anchor else { return }
    let candidate = anchor.rect.offsetBy(
      dx: (pointer.x - anchor.pointer.x).rounded(),
      dy: (pointer.y - anchor.pointer.y).rounded()
    )
    if screens.contains(where: { $0.intersects(candidate) }) { rect = candidate }
  }

  mutating func endMove() {
    anchor = nil
  }
}
