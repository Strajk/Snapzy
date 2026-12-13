import AppKit

/// Capture shortcuts often contain Option or Shift. A held launch key becomes
/// a gesture modifier only after its first release in the overlay.
struct AreaCaptureModifiers {
  private var inherited: NSEvent.ModifierFlags
  private(set) var active: NSEvent.ModifierFlags = []

  init(launchFlags: NSEvent.ModifierFlags) {
    inherited = launchFlags
  }

  mutating func update(_ flags: NSEvent.ModifierFlags) {
    inherited.formIntersection(flags)
    active = flags.subtracting(inherited)
  }

  func rect(from start: CGPoint, to pointer: CGPoint) -> CGRect {
    let dx = pointer.x - start.x
    let dy = pointer.y - start.y
    let width = abs(dx)
    let height = abs(dy)
    guard active.contains(.option) else {
      return CGRect(x: min(start.x, pointer.x), y: min(start.y, pointer.y), width: width, height: height)
    }
    let halfWidth = active.contains(.shift) ? max(width, height) : width
    let halfHeight = active.contains(.shift) ? max(width, height) : height
    return CGRect(x: start.x - halfWidth, y: start.y - halfHeight, width: 2 * halfWidth, height: 2 * halfHeight)
  }
}
