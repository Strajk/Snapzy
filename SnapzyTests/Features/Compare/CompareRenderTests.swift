//
//  CompareRenderTests.swift
//  SnapzyTests
//
//  Opt-in: puts the real compare window and History panel on screen with synthetic captures so
//  they can be looked at. For each state it writes the window number to
//  /tmp/snapzy-compare/<name>.window and waits until something outside saves <name>.png there.
//

import AppKit
@testable import Snapzy
import SwiftUI
import XCTest

@MainActor
final class CompareRenderTests: XCTestCase {
  private let output = URL(fileURLWithPath: "/tmp/snapzy-compare", isDirectory: true)

  private func requireOptIn(_ key: String) throws {
    let environment = ProcessInfo.processInfo.environment
    try XCTSkipUnless(environment[key] == "1", "Set \(key)=1 to run")
  }

  func testRenderWindowStates() throws {
    try requireOptIn("SNAPZY_RENDER_COMPARE")
    let files = try makeFixtures()
    let theme = ThemeManager.shared.preferredAppearance
    defer { ThemeManager.shared.preferredAppearance = theme }

    for appearance in [AppearanceMode.light, .dark] {
      ThemeManager.shared.preferredAppearance = appearance
      let suffix = appearance.rawValue.lowercased()
      let controller = open(files.before, files.after)
      let session = controller.session
      session.setDivider(0.56)
      try shoot("slider-\(suffix)", controller.window)
      session.mode = .sideBySide
      try shoot("side-\(suffix)", controller.window)
      session.mode = .difference
      spin { session.difference != nil }
      try shoot("difference-\(suffix)", controller.window)
      controller.window?.close()
    }

    ThemeManager.shared.preferredAppearance = .dark
    let zoomed = open(files.before, files.after)
    zoomed.session.viewport.zoom(toPercent: 800)
    zoomed.session.viewport.pan(by: CGSize(width: -2_600, height: 700))
    try shoot("slider-zoomed", zoomed.window)
    zoomed.window?.close()

    let sizes = open(files.before, files.taller)
    sizes.session.mode = .difference
    spin { sizes.session.difference != nil }
    try shoot("sizes", sizes.window)
    sizes.window?.setContentSize(NSSize(width: 760, height: 480))
    try shoot("smallest", sizes.window)
    sizes.window?.close()

    let long = open(files.long, files.longChanged)
    try shoot("long", long.window)
    long.session.mode = .difference
    spin { long.session.difference != nil }
    long.session.viewport.fit()
    try shoot("long-fit", long.window)
    long.window?.close()

    let broken = open(files.before, output.appendingPathComponent("gone.png"))
    try shoot("failed", broken.window)
    broken.window?.close()
  }

  func testRenderHistorySelection() throws {
    try requireOptIn("SNAPZY_RENDER_COMPARE")
    let files = try makeFixtures()
    let suite = "SnapzyTests.CompareRender.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defaults.set(true, forKey: PreferencesKeys.historyEnabled)
    let store = CaptureHistoryStore.shared
    store.userDefaults = defaults
    store.removeAll()
    let style = UserDefaults.standard.object(forKey: PreferencesKeys.historyBackgroundStyle)
    // Solid: the translucent style would show the desktop behind the panel.
    UserDefaults.standard.set(HistoryBackgroundStyle.solid.rawValue, forKey: PreferencesKeys.historyBackgroundStyle)
    defer {
      HistoryFloatingManager.shared.hide()
      store.removeAll()
      store.userDefaults = .standard
      UserDefaults.standard.removePersistentDomain(forName: suite)
      UserDefaults.standard.set(style, forKey: PreferencesKeys.historyBackgroundStyle)
    }
    for (index, url) in [files.before, files.after].enumerated() {
      store.add(CaptureHistoryRecord(
        id: UUID(), filePath: url.path, fileName: url.lastPathComponent, captureType: .screenshot,
        fileSize: 100, capturedAt: Date().addingTimeInterval(Double(index * 90 - 200)),
        width: 100, height: 100, duration: nil, thumbnailPath: nil, isDeleted: false
      ))
    }
    store.refreshRecords()
    HistoryFloatingManager.shared.showExpanded()
    spin(1.5)
    let panel = try XCTUnwrap(NSApp.windows.first { $0 is HistoryFloatingPanel && $0.isVisible })
    NotificationCenter.default.post(name: .historySelectAll, object: panel)
    try shoot("history", panel)
  }

  // MARK: - Helpers

  private func open(_ first: URL, _ second: URL) -> CompareWindowController {
    let now = Date(timeIntervalSince1970: 1_790_000_000)
    let controller = CompareWindowController(session: CompareSession(
      older: CompareSource(url: first, capturedAt: now, isScreenshot: true),
      newer: CompareSource(url: second, capturedAt: now.addingTimeInterval(260), isScreenshot: true)
    ))
    // Not `present()`: it would take focus from whoever is using this Mac.
    controller.window?.orderBack(nil)
    controller.session.load()
    spin { controller.session.phase != .loading }
    return controller
  }

  private func shoot(_ name: String, _ window: NSWindow?) throws {
    let window = try XCTUnwrap(window)
    spin(0.5)
    let image = output.appendingPathComponent("\(name).png")
    try? FileManager.default.removeItem(at: image)
    try "\(window.windowNumber)".write(
      to: output.appendingPathComponent("\(name).window"), atomically: true, encoding: .utf8
    )
    spin { FileManager.default.fileExists(atPath: image.path) }
    spin(0.2)
  }

  private func spin(_ seconds: TimeInterval) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
  }

  private func spin(until condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(15)
    while !condition(), Date() < deadline {
      spin(0.05)
    }
  }

  // MARK: - Fixtures

  private struct Fixtures {
    let before, after, taller, long, longChanged: URL
  }

  private func makeFixtures() throws -> Fixtures {
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    func write(_ name: String, _ view: some View) throws -> URL {
      let renderer = ImageRenderer(content: view)
      renderer.scale = 2
      let url = output.appendingPathComponent(name)
      try CompareTestImages.write(XCTUnwrap(renderer.cgImage), to: url, dpi: 144)
      return url
    }
    let long = VStack(spacing: 0) { ForEach(0 ..< 14, id: \.self) { _ in CompareFixtureView(isAfter: false) } }
    let changed = VStack(spacing: 0) { ForEach(0 ..< 14, id: \.self) { CompareFixtureView(isAfter: $0 == 9) } }
    return try Fixtures(
      before: write("Checkout before.png", CompareFixtureView(isAfter: false)),
      after: write("Checkout after.png", CompareFixtureView(isAfter: true)),
      taller: write("Checkout taller.png", CompareFixtureView(isAfter: true, extraHeight: 90)),
      long: write("Long before.png", long),
      longChanged: write("Long after.png", changed)
    )
  }
}

/// A made-up web page. The "after" version moves the button by 1 pt (2 px), changes a price,
/// a badge color and a corner radius.
private struct CompareFixtureView: View {
  let isAfter: Bool
  var extraHeight: CGFloat = 0

  private let ink = Color(red: 0.11, green: 0.13, blue: 0.2)
  private let muted = Color(red: 0.42, green: 0.46, blue: 0.55)
  private let accent = Color(red: 0.2, green: 0.36, blue: 0.93)

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 22) {
        Text("Fernhill").font(.system(size: 18, weight: .bold)).foregroundColor(accent)
        ForEach(["Shop", "Journal", "Stores"], id: \.self) { Text($0).foregroundColor(muted) }
        Spacer()
        Text("Bag (2)").foregroundColor(ink)
      }
      .font(.system(size: 13, weight: .medium))
      .padding(.horizontal, 32).frame(height: 56).background(Color.white)
      Divider()
      HStack(alignment: .top, spacing: 28) {
        VStack(alignment: .leading, spacing: 16) {
          Text("Your bag").font(.system(size: 26, weight: .bold)).foregroundColor(ink)
          row(
            "Linen Throw",
            "Sage, 130 × 170 cm",
            isAfter ? "$78.00" : "$84.00",
            Color(red: 0.62, green: 0.73, blue: 0.62)
          )
          row("Stoneware Mug", "Set of two", "$32.00", Color(red: 0.86, green: 0.72, blue: 0.58))
          Text("Free returns within 30 days").font(.system(size: 12)).foregroundColor(muted)
        }
        VStack(alignment: .leading, spacing: 12) {
          Text("Summary").font(.system(size: 16, weight: .semibold)).foregroundColor(ink)
          line("Subtotal", isAfter ? "$110.00" : "$116.00")
          line("Shipping", "Free")
          Divider()
          line("Total", isAfter ? "$110.00" : "$116.00").fontWeight(.semibold)
          Text("Checkout")
            .font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
            .frame(maxWidth: .infinity).frame(height: 40)
            .background(accent, in: Radius.rect(isAfter ? Radius.panel : Radius.tile))
            .offset(y: isAfter ? 1 : 0)
        }
        .padding(20).frame(width: 260)
        .background(Color.white, in: Radius.rect(Radius.card))
      }
      .padding(32)
      Spacer(minLength: 0)
    }
    .frame(width: 860, height: 440 + extraHeight)
    .background(Color(red: 0.96, green: 0.965, blue: 0.98))
    .environment(\.colorScheme, .light)
  }

  private func row(_ title: String, _ detail: String, _ price: String, _ color: Color) -> some View {
    HStack(spacing: 14) {
      Radius.rect(Radius.tile).fill(color).frame(width: 64, height: 64)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.system(size: 14, weight: .semibold)).foregroundColor(ink)
        Text(detail).font(.system(size: 12)).foregroundColor(muted)
        Text("In stock").font(.system(size: 10, weight: .semibold)).foregroundColor(.white)
          .padding(.horizontal, 7).padding(.vertical, 2)
          .background(
            isAfter ? Color(red: 0.1, green: 0.55, blue: 0.5) : Color(red: 0.13, green: 0.6, blue: 0.3),
            in: Capsule()
          )
      }
      Spacer()
      Text(price).font(.system(size: 14, weight: .medium)).foregroundColor(ink)
    }
    .padding(14).background(Color.white, in: Radius.rect(Radius.card))
  }

  private func line(_ title: String, _ value: String) -> Text {
    Text("\(title)   ").foregroundColor(muted) + Text(value).foregroundColor(ink)
  }
}
