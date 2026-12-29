//
//  AnnotateAlignmentRenderTests.swift
//  SnapzyTests
//
//  Puts the real editor, the inline overlay and the settings page in windows and writes
//  PNGs of the alignment guides for visual inspection.
//  Opt-in via SNAPZY_RENDER_ALIGNMENT=1 — this writes files to /tmp/snapzy-alignment.
//

import AppKit
import SwiftUI
import XCTest
@testable import Snapzy

@MainActor
final class AnnotateAlignmentRenderTests: XCTestCase {
  private static var retained: [AnyObject] = []
  private let output = URL(fileURLWithPath: "/tmp/snapzy-alignment", isDirectory: true)
  private let imageSize = CGSize(width: 1200, height: 700)

  override func setUp() async throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["SNAPZY_RENDER_ALIGNMENT"] == "1",
      "Set SNAPZY_RENDER_ALIGNMENT=1 to write alignment snapshots"
    )
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
  }

  func testRenderEditor() async throws {
    for appearance in [AppearanceMode.light, .dark] {
      let suffix = appearance == .light ? "light" : "dark"
      let previous = ThemeManager.shared.preferredAppearance
      ThemeManager.shared.preferredAppearance = appearance
      defer { ThemeManager.shared.preferredAppearance = previous }

      let (window, state) = try await makeEditor()
      let canvas = try XCTUnwrap(find(DrawingCanvasNSView.self, in: window.contentView))

      state.annotations = labels(at: [CGPoint(x: 90, y: 520), CGPoint(x: 800, y: 300)])
      try await dragAndShoot(
        canvas, window, item: 1, to: CGPoint(x: 803, y: 523), name: "guides-\(suffix)"
      )

      state.annotations = labels(at: [
        CGPoint(x: 90, y: 520), CGPoint(x: 460, y: 520), CGPoint(x: 700, y: 260),
      ])
      try await dragAndShoot(
        canvas, window, item: 2, to: CGPoint(x: 884, y: 516), name: "spacing-\(suffix)"
      )

      state.annotations = labels(at: [
        CGPoint(x: 60, y: 540), CGPoint(x: 330, y: 505), CGPoint(x: 880, y: 560),
      ])
      state.setSelectedAnnotationIds(Set(state.annotations.map(\.id)))
      try await shoot(window, "distribute-before-\(suffix)")
      state.alignSelectedAnnotations(.top)
      state.alignSelectedAnnotations(.distributeHorizontally)
      try await shoot(window, "distribute-after-\(suffix)")

      state.annotations = [(100, 520, 200), (420, 480, 160), (900, 540, 180)].map { x, y, width in
        AnnotationItem(
          type: .rectangle, bounds: CGRect(x: x, y: y, width: width, height: 60),
          properties: AnnotationProperties()
        )
      }
      state.setSelectedAnnotationIds(Set(state.annotations.map(\.id)))
      try await shoot(window, "controls-\(suffix)")
      window.setContentSize(NSSize(width: 1600, height: 760))
      try await shoot(window, "wide-\(suffix)")

      state.annotations = labels(at: [
        CGPoint(x: 60, y: 540), CGPoint(x: 330, y: 505), CGPoint(x: 880, y: 560),
      ])
      state.setSelectedAnnotationIds(Set(state.annotations.map(\.id)))
      window.setContentSize(NSSize(width: 860, height: 640))
      try await shoot(window, "narrow-\(suffix)")
      window.orderOut(nil)
    }
  }

  func testRenderInlineOverlay() async throws {
    let displayID: CGDirectDisplayID = 999_999_998
    let frame = CGRect(x: 0, y: 0, width: 1300, height: 800)
    let backdrop = try fixture(size: frame.size)
    let backdropCG = try XCTUnwrap(backdrop.cgImage(forProposedRect: nil, context: nil, hints: nil))
    let display = InlineAreaAnnotateDisplay(
      displayID: displayID, screenFrame: frame, localFrame: frame, controlInsets: .zero,
      backdropImage: backdrop, backdropCGImage: backdropCG
    )
    let session = InlineAreaAnnotateSession(
      primaryDisplayID: displayID, desktopFrame: frame, displays: [display],
      frozenSession: .fromSnapshot(FrozenDisplaySnapshot(
        displayID: displayID, screenFrame: frame, scaleFactor: 2, colorSpaceName: nil, image: backdropCG
      )),
      saveDirectory: FileManager.default.temporaryDirectory, outputFormat: .png,
      defaults: UserDefaultsFactory.make(), onComplete: { _ in }
    )
    Self.retained.append(session)
    session.beginAnnotating(with: CGRect(x: 120, y: 130, width: 1060, height: 480))
    let panel = InlineAreaAnnotatePanel(display: display, session: session)
    Self.retained.append(panel)
    // Never above the user's own windows, unlike the real overlay.
    panel.level = .normal
    panel.orderBack(nil)
    try await settle()
    let canvas = try XCTUnwrap(find(DrawingCanvasNSView.self, in: panel.contentView))

    session.state.selectedTool = .selection
    session.state.annotations = labels(at: [
      CGPoint(x: 60, y: 330), CGPoint(x: 390, y: 330), CGPoint(x: 700, y: 120),
    ])
    try await dragAndShoot(canvas, panel, item: 2, to: CGPoint(x: 774, y: 334), name: "inline-guides")
    session.state.setSelectedAnnotationIds(Set(session.state.annotations.map(\.id)))
    XCTAssertEqual(session.state.availableAlignmentActions, [.left, .center, .right])
    try await shoot(panel, "inline-controls")
    panel.orderOut(nil)
    session.cancel()
  }

  func testRenderSettings() async throws {
    for (scheme, suffix) in [(ColorScheme.light, "light"), (.dark, "dark")] {
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 640, height: 620),
        styleMask: [.titled], backing: .buffered, defer: false
      )
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
      window.contentView = NSHostingView(rootView: AnnotateSettingsView().preferredColorScheme(scheme))
      Self.retained.append(window)
      window.orderBack(nil)
      try await shoot(window, "settings-\(suffix)")
      window.orderOut(nil)
    }
  }

  // MARK: - Scenes

  private func makeEditor() async throws -> (NSWindow, AnnotateState) {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("alignment-fixture.png")
    let tiff = try XCTUnwrap(try fixture(size: imageSize).tiffRepresentation)
    let bitmap = try XCTUnwrap(NSBitmapImageRep(data: tiff))
    bitmap.size = imageSize
    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
    let controller = AnnotateWindowController(url: url)
    Self.retained.append(controller)
    let window = try XCTUnwrap(controller.window)
    window.orderBack(nil)
    try await settle()
    let canvas = try XCTUnwrap(find(DrawingCanvasNSView.self, in: window.contentView))
    canvas.state.selectedTool = .selection
    return (window, canvas.state)
  }

  private func labels(at origins: [CGPoint]) -> [AnnotationItem] {
    let texts = ["1. Pick a plan", "2. Invite the team", "3. Go live"]
    let colors: [Color] = [.blue, .orange, .green]
    return origins.enumerated().map { index, origin in
      var properties = AnnotationProperties(fontSize: 26)
      properties.strokeColor = .white
      properties.fillColor = colors[index]
      properties.textPresentation = .label
      let width: CGFloat = [210, 260, 170][index]
      return AnnotationItem(
        type: .text(texts[index]),
        bounds: CGRect(origin: origin, size: CGSize(width: width, height: 46)),
        properties: properties
      )
    }
  }

  /// Holds a drag at `target` (the item's new origin), shoots, then drops it.
  private func dragAndShoot(
    _ canvas: DrawingCanvasNSView, _ window: NSWindow, item index: Int, to target: CGPoint, name: String
  ) async throws {
    canvas.state.deselectAnnotation()
    try await settle()
    let origin = canvas.state.annotations[index].bounds.origin
    let grab = CGPoint(x: origin.x + 40, y: origin.y + 20)
    let drop = CGPoint(x: target.x + 40, y: target.y + 20)
    canvas.mouseDown(with: event(.leftMouseDown, at: grab, canvas))
    canvas.mouseDragged(with: event(.leftMouseDragged, at: drop, canvas))
    try await shoot(window, name)
    canvas.mouseUp(with: event(.leftMouseUp, at: drop, canvas))
  }

  private func event(
    _ type: NSEvent.EventType, at point: CGPoint, _ canvas: DrawingCanvasNSView
  ) -> NSEvent {
    let local = CGPoint(
      x: (point.x - canvas.canvasBounds.minX) * canvas.displayScale,
      y: (point.y - canvas.canvasBounds.minY) * canvas.displayScale
    )
    return NSEvent.mouseEvent(
      with: type, location: canvas.convert(local, to: nil), modifierFlags: [], timestamp: 0,
      windowNumber: canvas.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
    )!
  }

  /// A made-up app screen: nothing here comes from a real capture.
  private func fixture(size: CGSize) throws -> NSImage {
    let context = try XCTUnwrap(CGContext(
      data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0,
      space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.scaleBy(x: 2, y: 2)
    func fill(_ rect: CGRect, _ white: CGFloat, radius: CGFloat = 0) {
      context.setFillColor(CGColor(gray: white, alpha: 1))
      context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
      context.fillPath()
    }
    fill(CGRect(origin: .zero, size: size), 0.96)
    fill(CGRect(x: 0, y: size.height - 56, width: size.width, height: 56), 1)
    fill(CGRect(x: 24, y: size.height - 36, width: 120, height: 16), 0.75, radius: 8)
    let column = (size.width - 120) / 3
    for index in 0 ..< 3 {
      let card = CGRect(x: 30 + CGFloat(index) * (column + 30), y: 60, width: column, height: size.height - 260)
      fill(card, 1, radius: 14)
      fill(CGRect(x: card.minX + 24, y: card.maxY - 48, width: column * 0.5, height: 18), 0.7, radius: 9)
      for row in 0 ..< 5 {
        fill(
          CGRect(x: card.minX + 24, y: card.maxY - 96 - CGFloat(row) * 34, width: column - 48 - CGFloat(row * 22), height: 12),
          0.88, radius: 6
        )
      }
    }
    return NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: size)
  }

  // MARK: - Output

  private func settle() async throws { try await Task.sleep(nanoseconds: 700_000_000) }

  private func shoot(_ window: NSWindow, _ name: String) async throws {
    try await settle()
    let image = try XCTUnwrap(OwnWindowSnapshot.image(of: window), "no snapshot of \(name)")
    let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    try png.write(to: output.appendingPathComponent("\(name).png"))
  }

  private func find<View: NSView>(_ type: View.Type, in view: NSView?) -> View? {
    guard let view else { return nil }
    if let match = view as? View { return match }
    for subview in view.subviews {
      if let match = find(type, in: subview) { return match }
    }
    return nil
  }
}
