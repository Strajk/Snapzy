//
//  CompareWindowController.swift
//  Snapzy
//
//  The compare window and its window-level shortcuts.
//

import AppKit
import Combine
import SwiftUI

final class CompareWindow: NSWindow {
  var onSave: (() -> Void)?
  var onCopy: (() -> Void)?
  weak var canvas: CompareCanvasNSView?
  private var themeObserver: AnyCancellable?

  init(size: NSSize) {
    super.init(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    titlebarAppearsTransparent = true
    titleVisibility = .hidden
    title = L10n.Compare.windowTitle
    minSize = NSSize(width: 760, height: 480)
    isReleasedWhenClosed = false
    collectionBehavior = [.managed, .participatesInCycle, .fullScreenPrimary]
    applyTheme()
    applyCornerRadius()
    themeObserver = ThemeManager.shared.objectWillChange
      .receive(on: RunLoop.main)
      .sink { [weak self] _ in self?.applyTheme() }
  }

  nonisolated deinit {}

  private func applyTheme() {
    appearance = ThemeManager.shared.nsAppearance
    backgroundColor = WindowSurfacePalette.backgroundColor(for: ThemeManager.shared.preferredAppearance)
  }

  override var canBecomeKey: Bool {
    true
  }

  override var canBecomeMain: Bool {
    true
  }

  override func resignKey() {
    super.resignKey()
    canvas?.releaseSpace()
  }

  override func layoutIfNeeded() {
    super.layoutIfNeeded()
    layoutTrafficLights()
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    guard event.type == .keyDown, flags == .command else { return super.performKeyEquivalent(with: event) }

    switch event.charactersIgnoringModifiers?.lowercased() {
    // The app has no File menu in accessory mode, so nothing else would handle ⌘W.
    case "w": performClose(nil)
    case "c": onCopy?()
    case "s": onSave?()
    default:
      if canvas?.handleZoomKey(event.keyCode) == true {
        return true
      }
      return super.performKeyEquivalent(with: event)
    }
    return true
  }

  override func sendEvent(_ event: NSEvent) {
    // Before the focused control: Esc closes and the canvas keys work wherever focus is.
    if event.type == .keyDown || event.type == .keyUp {
      if event.type == .keyDown, event.keyCode == 53 {
        performClose(nil)
        return
      }
      if let canvas, canvas.handleKey(event, isFocusedElsewhere: isFocusOnOtherControl) {
        return
      }
    }
    super.sendEvent(event)
  }

  /// With keyboard navigation on, arrows and Space belong to the focused control.
  private var isFocusOnOtherControl: Bool {
    guard let firstResponder, firstResponder !== self else { return false }
    return firstResponder !== canvas
  }
}

@MainActor
final class CompareWindowController: NSWindowController, NSWindowDelegate {
  let session: CompareSession
  var onClose: ((CompareWindowController) -> Void)?

  init(session: CompareSession) {
    self.session = session
    let visible = ScreenUtility.activeScreen().visibleFrame
    let size = NSSize(width: min(1_200, visible.width * 0.92), height: min(768, visible.height * 0.92))
    let window = CompareWindow(size: size)
    super.init(window: window)

    window.delegate = self
    window.onCopy = { [weak self] in self?.copy() }
    window.onSave = { [weak self] in self?.save() }
    window.contentView = NSHostingView(rootView: CompareMainView(
      session: session,
      onCanvasReady: { [weak window] canvas in window?.canvas = canvas },
      onCopy: { [weak self] in self?.copy() },
      onSave: { [weak self] in self?.save() }
    ))
    // On the display the user is working on, not wherever the main one is.
    window.setFrame(
      NSRect(
        x: visible.midX - size.width / 2,
        y: visible.midY - size.height / 2,
        width: size.width,
        height: size.height
      ),
      display: false
    )
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  nonisolated deinit {}

  func shows(_ first: CompareSource, _ second: CompareSource) -> Bool {
    Set([session.olderSource.url, session.newerSource.url]) == Set([first.url, second.url])
  }

  func present() {
    session.load()
    window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func windowWillClose(_: Notification) {
    session.close()
    onClose?(self)
  }

  // MARK: - Export

  private var isDark: Bool {
    window.map { LiquidGlassTokens.isDark($0.effectiveAppearance) } ?? false
  }

  private func copy() {
    session.export(to: .clipboard, isDark: isDark)
  }

  private func save() {
    guard session.canExport, let window, window.attachedSheet == nil else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = ImageFormatOption.savePanelContentTypes
    panel.nameFieldStringValue = session.suggestedFileName()
    panel.canCreateDirectories = true
    panel.beginSheetModal(for: window) { [weak self] response in
      guard let self, response == .OK, let url = panel.url else { return }
      session.export(to: .file(url), isDark: isDark)
    }
  }
}
