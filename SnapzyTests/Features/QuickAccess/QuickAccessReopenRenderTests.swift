import AppKit
@testable import Snapzy
import SwiftUI
import XCTest

/// Opt-in: SNAPZY_RENDER_REOPEN=1 writes the real card stack before a close, after it,
/// and after reopening to /tmp/snapzy-reopen/. Uses drawn captures only.
@MainActor
final class QuickAccessReopenRenderTests: XCTestCase {
  func testRenderReopenedCard() async throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["SNAPZY_RENDER_REOPEN"] == "1", "Opt-in render")
    let output = URL(fileURLWithPath: "/tmp/snapzy-reopen", isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let manager = QuickAccessManager.shared
    let wasAutoDismissing = manager.autoDismissEnabled
    manager.dismissAll()
    manager.autoDismissEnabled = false
    // The manager saves this; parallel test hosts share the defaults and need auto-close on.
    UserDefaults.standard.set(wasAutoDismissing, forKey: "floatingScreenshot.autoDismissEnabled")
    defer {
      manager.dismissAll()
      manager.autoDismissEnabled = wasAutoDismissing
    }

    var urls: [URL] = []
    defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }
    for color in [NSColor.systemTeal, .systemOrange] {
      let url = TempCaptureManager.shared.tempCaptureDirectory.appendingPathComponent("render_\(UUID().uuidString).png")
      try drawCapture(color).write(to: url)
      urls.append(url)
      _ = await manager.addScreenshot(url: url)
    }
    let newest = try XCTUnwrap(manager.items.first)

    for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
      try await render("1-before-\(name)", appearance, to: output)
      manager.removeItem(id: newest.id)
      try await render("2-closed-\(name)", appearance, to: output)
      XCTAssertNotNil(manager.reopenLastClosedCard())
      try await render("3-reopened-\(name)", appearance, to: output)
    }
  }

  /// The real Settings pages in windows tall enough to show the new row: Shortcuts, whose
  /// Quick Access card starts collapsed, and Menu Bar down to the Tools section.
  func testRenderSettings() async throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["SNAPZY_RENDER_REOPEN"] == "1", "Opt-in render")
    let output = URL(fileURLWithPath: "/tmp/snapzy-reopen", isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let navigation = PreferencesNavigationState.shared
    let tab = navigation.selectedTab
    let theme = ThemeManager.shared.preferredAppearance
    let shortcuts = KeyboardShortcutManager.shared
    let wereShortcutsEnabled = shortcuts.isEnabled
    // Rows look disabled while shortcuts are off; the suppression keeps the test host
    // from registering real hotkeys.
    shortcuts.beginTemporaryShortcutSuppression()
    shortcuts.enable()
    defer {
      if !wereShortcutsEnabled { shortcuts.disable() }
      shortcuts.endTemporaryShortcutSuppression()
      ThemeManager.shared.preferredAppearance = theme
      navigation.select(tab)
    }

    for (name, appearance) in [("light", AppearanceMode.light), ("dark", .dark)] {
      ThemeManager.shared.preferredAppearance = appearance
      for (page, height) in [(PreferencesTab.shortcuts, 1000.0), (.menuBar, 1960.0)] {
        navigation.select(page)
        let window = NSWindow(
          contentRect: CGRect(x: 0, y: 0, width: 800, height: height),
          styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: PreferencesView())
        host.sizingOptions = []
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(nanoseconds: 700_000_000)
        try write(host, size: CGSize(width: 800, height: height), to: output, name: "settings-\(page.rawValue)-\(name)")
      }
    }
  }

  private func render(_ name: String, _ appearance: NSAppearance.Name, to folder: URL) async throws {
    let isDark = appearance == .darkAqua
    let size = CGSize(width: 260, height: 290)
    let view = ZStack(alignment: .bottom) {
      LinearGradient(
        colors: isDark ? [.indigo.opacity(0.5), .black] : [.white, .blue.opacity(0.25)],
        startPoint: .top, endPoint: .bottom
      )
      QuickAccessStackView(manager: .shared).frame(height: size.height)
    }
    .frame(width: size.width, height: size.height)
    let window = NSWindow(
      contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: appearance)
    let host = NSHostingView(rootView: view)
    window.contentView = host
    window.orderBack(nil)
    defer { window.close() }
    try await Task.sleep(nanoseconds: 900_000_000)

    try write(host, size: size, to: folder, name: name)
  }

  private func write(_ view: NSView, size: CGSize, to folder: URL, name: String) throws {
    let rep = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ))
    rep.size = size
    view.cacheDisplay(in: view.bounds, to: rep)
    try XCTUnwrap(rep.representation(using: .png, properties: [:]))
      .write(to: folder.appendingPathComponent("\(name).png"))
  }

  private func drawCapture(_ color: NSColor) throws -> Data {
    let image = NSImage(size: NSSize(width: 720, height: 450), flipped: false) { rect in
      NSColor.white.setFill()
      rect.fill()
      color.setFill()
      NSRect(x: 0, y: 390, width: 720, height: 60).fill()
      for (index, height) in [120, 210, 160, 280, 240].enumerated() {
        color.withAlphaComponent(0.35 + Double(index) * 0.12).setFill()
        NSBezierPath(
          roundedRect: NSRect(x: 70 + index * 120, y: 50, width: 80, height: height), xRadius: 8, yRadius: 8
        ).fill()
      }
      return true
    }
    return try XCTUnwrap(AnnotateExporter.imageData(from: image, for: "png"))
  }
}
