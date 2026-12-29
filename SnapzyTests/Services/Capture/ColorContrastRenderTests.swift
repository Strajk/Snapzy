//
//  ColorContrastRenderTests.swift
//  SnapzyTests
//
//  Puts the real contrast window and loupe on screen with fixture colors, one after another, so
//  they can be captured by window ID. Live picking needs Screen Recording; this does not.
//
//  Opt-in: SNAPZY_RENDER_COLOR_CONTRAST=1. For each state it writes the window ID to
//  /tmp/snapzy-color-contrast/<state>.window and waits for that file to be deleted.
//  SNAPZY_RENDER_LANGUAGE=fr shows the window in that language instead, to check that it fits.
//

import AppKit
import XCTest
@testable import Snapzy

@MainActor
final class ColorContrastRenderTests: XCTestCase {
  private let directory = URL(fileURLWithPath: "/tmp/snapzy-color-contrast", isDirectory: true)

  func testRenderContrastStates() async throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["SNAPZY_RENDER_COLOR_CONTRAST"] == "1",
      "Set SNAPZY_RENDER_COLOR_CONTRAST=1 to show the contrast window and loupe for capture"
    )
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    if let language = ProcessInfo.processInfo.environment["SNAPZY_RENDER_LANGUAGE"] {
      RenderLanguageBundle.localized = try XCTUnwrap(
        Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))
      )
      object_setClass(Bundle.main, RenderLanguageBundle.self)
      try await showResult("\(language)-single", text: "#1F3A5F", background: nil, appearance: .aqua)
      try await showResult("\(language)-fail", text: "#3B9CF6", background: "#FFFFFF", appearance: .aqua)
      try await showResult("\(language)-no-hue", text: "#E36520", background: "#8D6F55", appearance: .aqua)
      try await showLoupe("\(language)-loupe", pointer: CGPoint(x: 330, y: 250))
      return
    }

    for (scheme, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
      try await showResult("single-\(scheme)", text: "#1F3A5F", background: nil, appearance: appearance)
      try await showResult("pass-\(scheme)", text: "#1F3A5F", background: "#F4EFE6", appearance: appearance)
      try await showResult("fail-\(scheme)", text: "#3B9CF6", background: "#FFFFFF", appearance: appearance)
      try await showResult("no-hue-\(scheme)", text: "#E36520", background: "#8D6F55", appearance: appearance)
    }
    try await showLoupe("loupe-pass", pointer: CGPoint(x: 330, y: 250))
    try await showLoupe("loupe-fail", pointer: CGPoint(x: 110, y: 212))
  }

  private func showResult(_ name: String, text: String, background: String?, appearance: NSAppearance.Name) async throws {
    let controller = ColorPickerResultWindowController(
      copyToPasteboard: { _ in },
      onPickAgain: {},
      preferences: ColorPickerPreferences(defaults: UserDefaultsFactory.make())
    )
    let foreground = try XCTUnwrap(ColorPickerColor(hex: text))
    let visibleFrame = try XCTUnwrap(NSScreen.main?.visibleFrame)
    controller.show(color: foreground, copiedFormat: .hex, near: CGPoint(x: visibleFrame.midX, y: visibleFrame.maxY - 40))
    let window = try XCTUnwrap(controller.testWindow)
    window.appearance = NSAppearance(named: appearance)
    if let background {
      controller.testShowContrast(ColorContrastPair(
        foreground: foreground,
        background: try XCTUnwrap(ColorPickerColor(hex: background))
      ))
    }

    // A window captured alone has nothing behind its glass and comes out gray. Give it the plain
    // window background to sample, which also keeps the desktop out of the capture.
    window.isOpaque = true
    window.backgroundColor = .windowBackgroundColor
    try await waitForCapture(of: window, name: name)
    controller.close()
  }

  private func showLoupe(_ name: String, pointer: CGPoint) async throws {
    let size = CGSize(width: 520, height: 400)
    let image = try XCTUnwrap(fixture(size: size))
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let picture = NSImageView(frame: CGRect(origin: .zero, size: size))
    picture.image = NSImage(cgImage: image, size: size)
    let overlay = ColorPickerOverlayView(frame: picture.frame)
    picture.addSubview(overlay)
    window.contentView = picture
    window.center()
    window.orderFrontRegardless()

    let source = ColorPickerImagePixelSource(image: image)
    try await source.start()
    overlay.contrastPick = ColorPickerContrastPick(role: .background, otherColor: ColorPickerColor(red: 0x1F, green: 0x3A, blue: 0x5F))
    overlay.pixelSource = source
    overlay.testPointerMoved(to: pointer)
    try await waitForCapture(of: window, name: name)
    window.close()
  }

  /// A small made-up card: dark blue text on cream, and a mid-blue button.
  private func fixture(size: CGSize) -> CGImage? {
    guard let context = CGContext(
      data: nil, width: Int(size.width) * 2, height: Int(size.height) * 2, bitsPerComponent: 8, bytesPerRow: 0,
      space: ColorPickerTestImages.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    context.scaleBy(x: 2, y: 2)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    NSColor(srgbRed: 0xF4 / 255, green: 0xEF / 255, blue: 0xE6 / 255, alpha: 1).setFill()
    CGRect(origin: .zero, size: size).fill()
    let ink = NSColor(srgbRed: 0x1F / 255, green: 0x3A / 255, blue: 0x5F / 255, alpha: 1)
    NSAttributedString(string: "Weekend in the hills", attributes: [.font: NSFont.systemFont(ofSize: 34, weight: .bold), .foregroundColor: ink])
      .draw(at: CGPoint(x: 40, y: 320))
    NSAttributedString(string: "Two nights, three trails, one very good bakery.", attributes: [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: ink])
      .draw(at: CGPoint(x: 40, y: 286))
    NSColor(srgbRed: 0x3F / 255, green: 0x6F / 255, blue: 0xA8 / 255, alpha: 1).setFill()
    NSBezierPath(roundedRect: CGRect(x: 40, y: 190, width: 150, height: 44), xRadius: 22, yRadius: 22).fill()
    return context.makeImage()
  }

  private func waitForCapture(of window: NSWindow, name: String) async throws {
    try await Task.sleep(nanoseconds: 500_000_000)
    let marker = directory.appendingPathComponent("\(name).window")
    try "\(window.windowNumber)".write(to: marker, atomically: true, encoding: .utf8)
    let deadline = Date().addingTimeInterval(20)
    while FileManager.default.fileExists(atPath: marker.path) {
      guard Date() < deadline else {
        try? FileManager.default.removeItem(at: marker)
        return
      }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
  }
}

/// `xcodebuild -testLanguage` does not reach the app's string lookups, so an opted-in render run
/// answers them from one language itself. The process shows nothing else.
private nonisolated final class RenderLanguageBundle: Bundle, @unchecked Sendable {
  nonisolated(unsafe) static var localized: Bundle?

  override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
    Self.localized?.localizedString(forKey: key, value: value, table: tableName) ?? value ?? key
  }
}
