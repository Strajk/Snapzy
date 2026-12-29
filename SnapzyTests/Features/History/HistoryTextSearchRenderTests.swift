//
//  HistoryTextSearchRenderTests.swift
//  SnapzyTests
//
//  Opt-in: puts the real expanded History panel, searching by recognized text, and the settings
//  row in windows and keeps each up while an outside script takes the screenshot. Synthetic captures, real recognition.
//
//  SNAPZY_RENDER_HISTORY_TEXT_SEARCH=<folder>: for every <name>.window written there (it holds
//  the window number), create <name>.png to let the test continue.
//

import AppKit
import Combine
import SwiftUI
import XCTest
@testable import Snapzy

@MainActor
final class HistoryTextSearchRenderTests: XCTestCase {
  func testRenderExpandedHistoryWithTextMatches() async throws {
    let environment = ProcessInfo.processInfo.environment
    guard let output = environment["SNAPZY_RENDER_HISTORY_TEXT_SEARCH"] else {
      throw XCTSkip("Set SNAPZY_RENDER_HISTORY_TEXT_SEARCH to a folder to render History text search")
    }
    let folder = URL(fileURLWithPath: output, isDirectory: true)
    let captures = folder.appendingPathComponent("captures", isDirectory: true)
    try FileManager.default.createDirectory(at: captures, withIntermediateDirectories: true)

    let history = CaptureHistoryStore.shared
    let index = HistoryTextIndexer.shared.store
    let previousTheme = ThemeManager.shared.preferredAppearance
    let previousStyle = UserDefaults.standard.object(forKey: PreferencesKeys.historyBackgroundStyle)
    // Suites running in other processes switch History off in the shared defaults domain.
    let suiteName = "SnapzyTests.HistoryTextSearchRender.\(UUID().uuidString)"
    history.userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    history.removeAll()
    index.activate()
    defer {
      history.userDefaults = .standard
      ThemeManager.shared.preferredAppearance = previousTheme
      UserDefaults.standard.set(previousStyle, forKey: PreferencesKeys.historyBackgroundStyle)
      HistoryFloatingManager.shared.searchText = ""
      history.removeAll()
      index.destroy()
    }

    for (number, fixture) in Self.fixtures.enumerated() {
      let url = captures.appendingPathComponent(fixture.name)
      try Self.render(fixture).write(to: url)
      let signature = try XCTUnwrap(HistoryFileSignature(fileAt: url.path))
      let record = CaptureHistoryRecord(
        id: UUID(), filePath: url.path, fileName: fixture.name, captureType: .screenshot,
        fileSize: signature.size, capturedAt: Date(timeIntervalSinceNow: -Double(number) * 9000 - 300),
        width: 1440, height: 900, isDeleted: false
      )
      history.add(record)
      index.save(id: record.id, signature: signature, text: try await HistoryTextRecognizer.text(in: url) {})
    }
    history.refreshRecords()

    let manager = HistoryFloatingManager.shared
    manager.showExpanded()
    manager.hide()

    for (name, style, theme, query) in [
      ("history-dark", HistoryBackgroundStyle.hud, AppearanceMode.dark, "invoice"),
      ("history-light", .solid, .light, "invoice"),
      ("history-words", .solid, .light, "undefined typeerror"),
      ("history-no-match", .solid, .light, "zebra"),
    ] {
      UserDefaults.standard.set(style.rawValue, forKey: PreferencesKeys.historyBackgroundStyle)
      ThemeManager.shared.preferredAppearance = theme
      let hosting = NSHostingView(rootView: HistoryFloatingContentView(manager: manager))
      let size = hosting.fittingSize
      try await show(hosting, size: size, theme: theme, name: name, in: folder) { manager.searchText = query }
    }

    // The settings row, stopped in the middle of the backfill.
    let backfill = HistoryTextIndexer(
      store: HistoryTextIndexStore(directory: folder.appendingPathComponent("index", isDirectory: true)),
      records: history.$records.eraseToAnyPublisher(),
      fetchRecords: { history.fetchRecords() },
      recognize: { url, _ in
        if url.lastPathComponent.hasPrefix("Invoice") { try await Task.sleep(nanoseconds: 120_000_000_000) }
        return ""
      },
      timing: .init(launchDelay: 0, settleDelay: 0, pauseBetweenItems: 0)
    )
    backfill.start { false }
    for (name, theme) in [("settings-dark", AppearanceMode.dark), ("settings-light", .light)] {
      let row = Form { HistoryTextSearchSettingsSection(indexer: backfill) }.formStyle(.grouped)
      let size = NSSize(width: 580, height: 150)
      let hosting = NSHostingView(rootView: AnyView(row.frame(width: size.width, height: size.height)
        .background(Color(nsColor: .windowBackgroundColor))))
      try await show(hosting, size: size, theme: theme, name: name, in: folder) {}
    }
  }

  private func show(
    _ view: NSView, size: NSSize, theme: AppearanceMode, name: String, in folder: URL, then change: () -> Void
  ) async throws {
    let window = NSPanel(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    window.isOpaque = false
    window.backgroundColor = .clear
    window.appearance = NSAppearance(named: theme == .dark ? .darkAqua : .aqua)
    window.contentView = view
    window.orderBack(nil)
    defer { window.close() }
    change()
    try await Task.sleep(nanoseconds: 2_000_000_000)

    try "\(window.windowNumber)".write(
      to: folder.appendingPathComponent("\(name).window"), atomically: true, encoding: .utf8
    )
    let image = folder.appendingPathComponent("\(name).png")
    for _ in 0..<100 where !FileManager.default.fileExists(atPath: image.path) {
      try await Task.sleep(nanoseconds: 200_000_000)
    }
    XCTAssertTrue(FileManager.default.fileExists(atPath: image.path), name)
  }

  // MARK: - Synthetic captures

  private struct Fixture {
    let name: String
    let title: String
    let tint: NSColor
    let lines: [String]
  }

  private static let fixtures: [Fixture] = [
    Fixture(name: "Snapzy_2026-12-29_10-42-07.png", title: "Billing", tint: .systemBlue, lines: [
      "Invoice INV-2048", "Northwind Traders", "Design work, December", "Total due: $1,280.00", "Payable within 14 days",
    ]),
    Fixture(name: "Snapzy_2026-12-29_08-15-31.png", title: "Console", tint: .systemRed, lines: [
      "Uncaught TypeError: Cannot read", "properties of undefined (reading 'map')", "at renderList (app.js:42)", "at main (app.js:7)",
    ]),
    Fixture(name: "Snapzy_2026-12-28_17-03-55.png", title: "Mail", tint: .systemTeal, lines: [
      "From: Accounts", "Subject: Your invoice is ready", "Hello, the December statement", "is attached to this message.",
    ]),
    Fixture(name: "Snapzy_2026-12-28_11-20-12.png", title: "Calendar", tint: .systemOrange, lines: [
      "Tuesday", "09:30 Design review", "13:00 Lunch", "15:00 Release planning",
    ]),
    Fixture(name: "Invoice template.png", title: "Editor", tint: .systemPurple, lines: [
      "Company name", "Address line", "Item, quantity, price", "Thank you for your business",
    ]),
    Fixture(name: "Snapzy_2026-12-27_14-48-40.png", title: "Settings", tint: .systemGreen, lines: [
      "Notifications", "Send unpaid INVOICE reminders", "Weekly summary", "Sounds",
    ]),
  ]

  private static func render(_ fixture: Fixture) throws -> Data {
    let size = NSSize(width: 1440, height: 900)
    let bitmap = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ))
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    fixture.tint.blended(withFraction: 0.75, of: .white)?.setFill()
    NSRect(origin: .zero, size: size).fill()
    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: 100, y: 80, width: 1240, height: 740), xRadius: 24, yRadius: 24).fill()
    fixture.tint.setFill()
    NSBezierPath(roundedRect: NSRect(x: 150, y: 690, width: 60, height: 60), xRadius: 14, yRadius: 14).fill()
    func draw(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat, weight: NSFont.Weight) {
      (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor.black,
      ])
    }
    draw(fixture.title, x: 235, y: 688, size: 48, weight: .bold)
    for (index, line) in fixture.lines.enumerated() {
      draw(line, x: 150, y: 570 - CGFloat(index) * 95, size: 46, weight: index == 0 ? .semibold : .regular)
    }
    return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
  }
}
