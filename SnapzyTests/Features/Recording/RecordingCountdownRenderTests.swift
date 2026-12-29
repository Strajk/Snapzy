//
//  RecordingCountdownRenderTests.swift
//  SnapzyTests
//
//  Shows the real countdown panels, Options popover content and Settings row over synthetic
//  windows long enough to photograph them. Opt-in; asserts nothing about pixels.
//  SNAPZY_RENDER_RECORDING_COUNTDOWN=<folder>: writes <scene>.txt with "x y w h id…"
//  (top-left display coordinates) and waits for <scene>.done, at most 10 s per scene.
//

import AppKit
@testable import Snapzy
import SwiftUI
import XCTest

@MainActor
final class RecordingCountdownRenderTests: XCTestCase {
  private var folder: URL!

  override func setUp() async throws {
    let path = ProcessInfo.processInfo.environment["SNAPZY_RENDER_RECORDING_COUNTDOWN"]
    folder = URL(fileURLWithPath: try XCTUnwrap(
      path, "unset"
    ))
  }

  override class var defaultTestSuite: XCTestSuite {
    ProcessInfo.processInfo.environment["SNAPZY_RENDER_RECORDING_COUNTDOWN"] == nil
      ? XCTestSuite(name: "RecordingCountdownRenderTests (opt-in)") : super.defaultTestSuite
  }

  func testRenderScenes() async throws {
    let defaults = UserDefaults.standard
    let keys = [PreferencesKeys.recordingCountdownSeconds, PreferencesKeys.playSounds]
    let saved = keys.map { defaults.object(forKey: $0) }
    defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
    defaults.set(5, forKey: PreferencesKeys.recordingCountdownSeconds)
    defaults.set(false, forKey: PreferencesKeys.playSounds)

    for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
      try await renderCountdown(scene: "countdown-\(name)", appearance: appearance)
      try await render(
        scene: "options-\(name)", appearance: appearance,
        view: ToolbarOptionsPopoverContent(state: RecordingToolbarState())
          .background(Color(nsColor: .windowBackgroundColor))
      )
    }
    PreferencesNavigationState.shared.reveal(
      PreferencesSearchEntry.catalog().first { $0.title == L10n.RecordingCountdown.settingTitle }!
    )
    try await render(
      scene: "settings-light", appearance: .aqua, view: CaptureSettingsView().frame(width: 720, height: 1000)
    )
  }

  private func renderCountdown(scene: String, appearance: NSAppearance.Name) async throws {
    let screen = try XCTUnwrap(NSScreen.main)
    let canvas = CGRect(x: screen.frame.midX - 480, y: screen.frame.midY - 320, width: 960, height: 640)
    let region = canvas.insetBy(dx: 90, dy: 60)
    let fixture = window(frame: canvas, appearance: appearance, view: SyntheticDesktop(regionInset: CGSize(width: 90, height: 60)))
    let presenter = RecordingCountdownPresenter()
    let run = Task {
      await presenter.run(seconds: 10, target: .init(rect: region, windowID: nil), onCancel: {})
    }
    while presenter.numberPanel?.isVisible != true { try await Task.sleep(nanoseconds: 20_000_000) }
    let panels = [presenter.numberPanel, presenter.controlsPanel].compactMap { $0 }
    for panel in panels { panel.appearance = NSAppearance(named: appearance) }
    while presenter.remainingSeconds > 8 { try await Task.sleep(nanoseconds: 20_000_000) }
    try await Task.sleep(nanoseconds: 400_000_000)
    try await photograph(scene: scene, windows: [fixture] + panels, frame: canvas, limit: 6)
    presenter.cancel()
    _ = await run.value
    fixture.close()
  }

  private func render(scene: String, appearance: NSAppearance.Name, view: some View) async throws {
    let screen = try XCTUnwrap(NSScreen.main)
    let hosting = NSHostingView(rootView: view.fixedSize())
    let size = hosting.fittingSize
    let frame = CGRect(
      x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.maxY - size.height - 20,
      width: size.width, height: size.height
    )
    let fixture = window(frame: frame, appearance: appearance, view: view)
    try await Task.sleep(nanoseconds: 900_000_000)
    try await photograph(scene: scene, windows: [fixture], frame: frame, limit: 10)
    fixture.close()
  }

  private func window(frame: CGRect, appearance: NSAppearance.Name, view: some View) -> NSWindow {
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: appearance)
    window.contentView = NSHostingView(rootView: view)
    window.setFrame(frame, display: true)
    window.orderFrontRegardless()
    return window
  }

  private func photograph(scene: String, windows: [NSWindow], frame: CGRect, limit: TimeInterval) async throws {
    let top = NSScreen.screens[0].frame.maxY - frame.maxY
    let ids = windows.map { "\($0.windowNumber)" }.joined(separator: " ")
    try "\(frame.minX) \(top) \(frame.width) \(frame.height) \(ids)"
      .write(to: folder.appendingPathComponent("\(scene).txt"), atomically: true, encoding: .utf8)
    let done = folder.appendingPathComponent("\(scene).done").path
    let deadline = Date().addingTimeInterval(limit)
    while !FileManager.default.fileExists(atPath: done), Date() < deadline {
      try await Task.sleep(nanoseconds: 50_000_000)
    }
  }
}

/// Made-up document inside the region, dimmed outside like the real overlay.
private struct SyntheticDesktop: View {
  let regionInset: CGSize
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    ZStack {
      LinearGradient(
        colors: scheme == .dark
          ? [Color(red: 0.10, green: 0.14, blue: 0.24), Color(red: 0.22, green: 0.12, blue: 0.28)]
          : [Color(red: 0.62, green: 0.78, blue: 0.95), Color(red: 0.96, green: 0.80, blue: 0.72)],
        startPoint: .topLeading, endPoint: .bottomTrailing
      )
      VStack(alignment: .leading, spacing: 14) {
        Text(verbatim: "Quarterly garden report").font(.system(size: 26, weight: .bold))
        ForEach(0 ..< 9, id: \.self) { row in
          Capsule().fill(Color.primary.opacity(0.16)).frame(width: [620, 560, 640, 480, 600, 660, 520, 630, 410][row], height: 12)
        }
        HStack(spacing: 14) {
          ForEach([Color.teal, .orange, .pink, .indigo], id: \.self) { color in
            RoundedRectangle(cornerRadius: 12).fill(color.opacity(0.75)).frame(height: 110)
          }
        }
      }
      .padding(36)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(Color(nsColor: .textBackgroundColor))
      .padding(EdgeInsets(
        top: regionInset.height, leading: regionInset.width, bottom: regionInset.height, trailing: regionInset.width
      ))
      .background(Color.black.opacity(0.4))
    }
  }
}
