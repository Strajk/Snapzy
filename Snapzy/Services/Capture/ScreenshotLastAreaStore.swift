import AppKit

/// AppKit global coordinates in points. Keep the existing single-rectangle
/// key authoritative for instant repeat and for older builds of the fork.
@MainActor
enum ScreenshotLastAreaStore {
  private static let limit = 8

  static func save(_ rect: CGRect, defaults: UserDefaults = .standard) {
    guard isValid(rect) else { return }
    let previous = storedRects(defaults).filter { $0 != rect }
    defaults.set(previous.prefix(limit - 1).map(encode), forKey: PreferencesKeys.screenshotRecentAreaRects)
    defaults.set(encode(rect), forKey: PreferencesKeys.screenshotLastAreaRect)
  }

  static func load() -> CGRect? {
    guard let rect = decode(UserDefaults.standard.dictionary(forKey: PreferencesKeys.screenshotLastAreaRect)),
          NSScreen.screens.contains(where: { $0.frame.intersects(rect) }) else { return nil }
    return rect
  }

  static func recent(defaults: UserDefaults = .standard, screens: [CGRect] = NSScreen.screens.map(\.frame)) -> [CGRect] {
    storedRects(defaults).filter { rect in screens.contains { $0.intersects(rect) } }
  }

  private static func storedRects(_ defaults: UserDefaults) -> [CGRect] {
    let first = defaults.dictionary(forKey: PreferencesKeys.screenshotLastAreaRect) ?? [:]
    let rest = defaults.array(forKey: PreferencesKeys.screenshotRecentAreaRects) ?? []
    var rects: [CGRect] = []
    for value in [first] + rest {
      guard let rect = decode(value as? [String: Any]), !rects.contains(rect) else { continue }
      rects.append(rect)
      if rects.count == limit { break }
    }
    return rects
  }

  private static func encode(_ rect: CGRect) -> [String: CGFloat] {
    ["x": rect.origin.x, "y": rect.origin.y, "width": rect.width, "height": rect.height]
  }

  private static func decode(_ value: [String: Any]?) -> CGRect? {
    guard let value, let x = value["x"] as? CGFloat, let y = value["y"] as? CGFloat,
          let width = value["width"] as? CGFloat, let height = value["height"] as? CGFloat else { return nil }
    let rect = CGRect(x: x, y: y, width: width, height: height)
    return isValid(rect) ? rect : nil
  }

  private static func isValid(_ rect: CGRect) -> Bool {
    rect.origin.x.isFinite && rect.origin.y.isFinite && rect.size.width > 0 && rect.size.height > 0
      && rect.maxX.isFinite && rect.maxY.isFinite
  }
}
