//
//  CompareCanvasView.swift
//  Snapzy
//
//  Draws the pair and handles pointer, trackpad and keyboard input.
//

import AppKit
import Combine
import SwiftUI

struct CompareCanvasView: NSViewRepresentable {
  let session: CompareSession
  let onReady: (CompareCanvasNSView) -> Void

  func makeNSView(context _: Context) -> CompareCanvasNSView {
    let view = CompareCanvasNSView(session: session)
    onReady(view)
    return view
  }

  func updateNSView(_: CompareCanvasNSView, context _: Context) {}
}

final class CompareCanvasNSView: NSView {
  private enum Drag {
    case divider(grabOffset: CGFloat)
    case pan
  }

  /// How far from the divider a press still grabs it.
  private static let dividerGrabDistance: CGFloat = 14
  private static let gripRadius: CGFloat = 15
  private static let paneGap: CGFloat = 1
  /// Points per arrow key press; ×10 with Shift, like the divider.
  private static let panStep: CGFloat = 20

  private let session: CompareSession
  private var cancellables = Set<AnyCancellable>()
  private var drag: Drag?
  private(set) var isSpaceHeld = false

  init(session: CompareSession) {
    self.session = session
    super.init(frame: .zero)
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    // `@Published` reports the value before it is stored; drawing happens later in the same
    // run loop pass, when the session already has it.
    session.$divider.dropFirst().sink { [weak self] value in self?.dividerWillMove(to: value) }
      .store(in: &cancellables)
    let redraws: [AnyPublisher<Void, Never>] = [
      session.$viewport.removeDuplicates().map { _ in }.eraseToAnyPublisher(),
      session.$phase.removeDuplicates().map { _ in }.eraseToAnyPublisher(),
      session.$isSwapped.removeDuplicates().map { _ in }.eraseToAnyPublisher(),
      session.$tolerancePercent.removeDuplicates().map { _ in }.eraseToAnyPublisher(),
      session.$differenceState.map { _ in }.eraseToAnyPublisher(),
    ]
    Publishers.MergeMany(redraws).sink { [weak self] in self?.redraw() }.store(in: &cancellables)
    session.$mode.removeDuplicates().sink { [weak self] mode in
      self?.updateViewport(for: mode)
      self?.redraw()
    }.store(in: &cancellables)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  nonisolated deinit {}

  override var isFlipped: Bool {
    true
  }

  override var isOpaque: Bool {
    true
  }

  override var acceptsFirstResponder: Bool {
    true
  }

  /// The window is movable by its background elsewhere; here a drag pans.
  override var mouseDownCanMoveWindow: Bool {
    false
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    updateViewport(for: session.mode)
    // Once SwiftUI has finished installing its views, or it takes the focus back and the arrow
    // keys do nothing until the first click.
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      window?.makeFirstResponder(self)
    }
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    updateViewport(for: session.mode)
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    updateViewport(for: session.mode)
    redraw()
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    redraw()
  }

  private func redraw() {
    needsDisplay = true
    window?.invalidateCursorRects(for: self)
  }

  /// The session's viewport for the current pane size. The session itself catches up one run
  /// loop later (see `updateViewport`), and drawing must not lag behind a live resize.
  private func currentViewport(for mode: CompareMode) -> CompareViewport {
    var viewport = session.viewport
    viewport.setPane(size: panes(for: mode)[0].size, backingScale: backingScale)
    return viewport
  }

  private func updateViewport(for mode: CompareMode) {
    guard currentViewport(for: mode) != session.viewport else { return }
    // SwiftUI may be laying this view out right now, and publishing then is not allowed.
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      let viewport = currentViewport(for: session.mode)
      if viewport != session.viewport {
        session.viewport = viewport
      }
    }
  }

  private var backingScale: CGFloat {
    window?.backingScaleFactor ?? 2
  }

  // MARK: - Geometry

  private func panes(for mode: CompareMode) -> [CGRect] {
    guard mode == .sideBySide else { return [bounds] }
    let width = max((bounds.width - Self.paneGap) / 2, 0)
    return [
      CGRect(x: 0, y: 0, width: width, height: bounds.height),
      CGRect(x: width + Self.paneGap, y: 0, width: width, height: bounds.height),
    ]
  }

  /// Horizontal span the divider travels: the visible part of the captures.
  private var dividerSpan: ClosedRange<CGFloat> {
    let frame = currentViewport(for: .slider).contentFrame
    let lower = max(frame.minX, bounds.minX)
    let upper = min(frame.maxX, bounds.maxX)
    return lower < upper ? lower ... upper : bounds.minX ... max(bounds.maxX, bounds.minX)
  }

  private func dividerX(for value: CGFloat) -> CGFloat {
    let span = dividerSpan
    let position = span.lowerBound + (span.upperBound - span.lowerBound) * value
    return (position * backingScale).rounded() / backingScale
  }

  private func dividerValue(at x: CGFloat) -> CGFloat {
    let span = dividerSpan
    let length = span.upperBound - span.lowerBound
    return length > 0 ? (x - span.lowerBound) / length : 0.5
  }

  /// Repaints only what the divider passes over, so dragging stays smooth over large captures.
  private func dividerWillMove(to value: CGFloat) {
    guard session.mode == .slider else { return }
    let old = dividerX(for: session.divider)
    let new = dividerX(for: value)
    let reach = Self.gripRadius + 4
    setNeedsDisplay(CGRect(
      x: min(old, new) - reach, y: 0, width: abs(old - new) + reach * 2, height: bounds.height
    ))
    window?.invalidateCursorRects(for: self)
  }

  // MARK: - Drawing

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let style = CompareStyle(isDark: LiquidGlassTokens.isDark(effectiveAppearance))
    context.setFillColor(style.background)
    context.fill(dirtyRect)
    guard let pair = session.pair, let before = session.beforeImage, let after = session.afterImage else { return }

    let panes = panes(for: session.mode)
    let viewport = currentViewport(for: session.mode)
    func placement(in pane: CGRect) -> CompareRenderer.Placement {
      let frame = viewport.contentFrame
      // On whole screen pixels, or 1:1 would be resampled into a blur.
      func snapped(_ value: CGFloat) -> CGFloat {
        (value * backingScale).rounded() / backingScale
      }
      return .init(
        origin: CGPoint(x: snapped(pane.minX + frame.minX), y: snapped(pane.minY + frame.minY)),
        scale: viewport.scale,
        deviceScale: backingScale
      )
    }

    switch session.mode {
    case .slider:
      let x = dividerX(for: session.divider)
      let left = CGRect(x: 0, y: 0, width: x, height: bounds.height).intersection(dirtyRect)
      let right = CGRect(x: x, y: 0, width: bounds.width - x, height: bounds.height).intersection(dirtyRect)
      CompareRenderer.draw(before, at: placement(in: bounds), clip: left, in: context)
      CompareRenderer.draw(after, at: placement(in: bounds), clip: right, in: context)
      drawDivider(at: x, in: context)

    case .sideBySide:
      for (pane, image) in zip(panes, [before, after]) {
        CompareRenderer.draw(image, at: placement(in: pane), clip: pane.intersection(dirtyRect), in: context)
      }
      context.setFillColor(NSColor.separatorColor.cgColor)
      context.fill(CGRect(x: panes[0].maxX, y: 0, width: Self.paneGap, height: bounds.height))

    case .difference:
      CompareRenderer.drawDifference(
        of: pair, difference: session.difference, top: after, threshold: session.threshold,
        at: placement(in: bounds), clip: dirtyRect, style: style, in: context
      )
    }
  }

  private func drawDivider(at x: CGFloat, in context: CGContext) {
    context.saveGState()
    // White with a dark halo stays visible on any capture.
    context.setShadow(offset: .zero, blur: 3, color: CGColor(gray: 0, alpha: 0.55))
    context.setFillColor(.white)
    context.fill(CGRect(x: x - 1, y: 0, width: 2, height: bounds.height))
    let grip = CGRect(x: x, y: bounds.midY, width: 0, height: 0)
      .insetBy(dx: -Self.gripRadius, dy: -Self.gripRadius)
    context.fillEllipse(in: grip)
    context.restoreGState()

    context.setStrokeColor(CGColor(gray: 0.2, alpha: 1))
    context.setLineWidth(1.75)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    for side in [-1.0, 1.0] as [CGFloat] {
      context.move(to: CGPoint(x: x + side * 4, y: bounds.midY - 4))
      context.addLine(to: CGPoint(x: x + side * 8, y: bounds.midY))
      context.addLine(to: CGPoint(x: x + side * 4, y: bounds.midY + 4))
    }
    context.strokePath()
  }

  // MARK: - Pointer

  override func resetCursorRects() {
    guard session.phase == .ready else { return }
    let canPan = session.viewport.canPan
    if isSpaceHeld {
      addCursorRect(bounds, cursor: canPan ? .openHand : .arrow)
      return
    }
    if session.mode == .slider {
      let grab = CGRect(x: dividerX(for: session.divider), y: 0, width: 0, height: bounds.height)
        .insetBy(dx: -Self.dividerGrabDistance, dy: 0)
        .intersection(bounds)
      addCursorRect(grab, cursor: .resizeLeftRight)
      if canPan {
        addCursorRect(CGRect(x: 0, y: 0, width: grab.minX, height: bounds.height), cursor: .openHand)
        addCursorRect(
          CGRect(x: grab.maxX, y: 0, width: bounds.width - grab.maxX, height: bounds.height), cursor: .openHand
        )
      }
    } else if canPan {
      addCursorRect(bounds, cursor: .openHand)
    }
  }

  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(self)
    guard session.phase == .ready else { return }
    let x = convert(event.locationInWindow, from: nil).x
    let divider = dividerX(for: session.divider)
    let isOnDivider = session.mode == .slider && abs(x - divider) <= Self.dividerGrabDistance

    if isOnDivider, !isSpaceHeld {
      drag = .divider(grabOffset: x - divider)
    } else if session.viewport.canPan {
      drag = .pan
      NSCursor.closedHand.push()
    } else if session.mode == .slider {
      // Nothing to pan, so a press anywhere brings the divider there.
      drag = .divider(grabOffset: 0)
      session.setDivider(dividerValue(at: x))
    }
  }

  override func mouseDragged(with event: NSEvent) {
    switch drag {
    case .divider(let grabOffset):
      session.setDivider(dividerValue(at: convert(event.locationInWindow, from: nil).x - grabOffset))
    case .pan:
      session.viewport.pan(by: CGSize(width: event.deltaX, height: event.deltaY))
    case nil:
      break
    }
  }

  override func mouseUp(with _: NSEvent) {
    if case .pan = drag {
      NSCursor.pop()
    }
    drag = nil
  }

  override func scrollWheel(with event: NSEvent) {
    guard session.phase == .ready else { return }
    if event.modifierFlags.contains(.command) {
      guard event.scrollingDeltaY != 0 else { return }
      // A mouse notch reports about 1, a trackpad many points per event.
      let step = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)
      session.viewport.zoom(by: exp(min(max(step, -0.5), 0.5)), anchor: anchor(for: event))
    } else if session.viewport.canPan {
      session.viewport.pan(by: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
    }
  }

  override func magnify(with event: NSEvent) {
    guard session.phase == .ready else { return }
    session.viewport.zoom(by: max(1 + event.magnification, 0.1), anchor: anchor(for: event))
  }

  private func anchor(for event: NSEvent) -> CGPoint {
    let point = convert(event.locationInWindow, from: nil)
    let pane = panes(for: session.mode).last { $0.minX <= point.x } ?? bounds
    return CGPoint(x: point.x - pane.minX, y: point.y - pane.minY)
  }

  // MARK: - Keyboard

  /// ⌘= ⌘− ⌘0, by key position like the Annotate window.
  func handleZoomKey(_ keyCode: UInt16) -> Bool {
    guard session.phase == .ready else { return false }
    switch keyCode {
    case 24, 69: session.viewport.zoom(by: 1.25)
    case 27, 78: session.viewport.zoom(by: 0.8)
    case 29, 82: session.viewport.fit()
    default: return false
    }
    return true
  }

  func handleKey(_ event: NSEvent, isFocusedElsewhere: Bool) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .option, .control])
    guard flags.isEmpty else { return false }

    if event.keyCode == 49 {
      guard !isFocusedElsewhere else { return false }
      if isSpaceHeld != (event.type == .keyDown) {
        isSpaceHeld = event.type == .keyDown
        window?.invalidateCursorRects(for: self)
      }
      return true
    }
    guard event.type == .keyDown, session.phase == .ready else { return false }

    let multiplier: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
    switch event.keyCode {
    // Key positions, not characters: the digit row needs Shift on several layouts.
    case 18, 83: session.mode = .slider
    case 19, 84: session.mode = .sideBySide
    case 20, 85: session.mode = .difference
    case 1: session.swap()
    case 33 where session.mode == .difference: session.setTolerance(session.tolerancePercent - 1)
    case 30 where session.mode == .difference: session.setTolerance(session.tolerancePercent + 1)
    case 123 ... 126:
      guard !isFocusedElsewhere else { return false }
      handleArrow(event.keyCode, multiplier: multiplier)
    default: return false
    }
    return true
  }

  private func handleArrow(_ keyCode: UInt16, multiplier: CGFloat) {
    let pan = Self.panStep * multiplier
    switch (keyCode, session.mode) {
    case (123, .slider): session.setDivider(session.divider - 0.01 * multiplier)
    case (124, .slider): session.setDivider(session.divider + 0.01 * multiplier)
    case (123, _): session.viewport.pan(by: CGSize(width: pan, height: 0))
    case (124, _): session.viewport.pan(by: CGSize(width: -pan, height: 0))
    case (125, _): session.viewport.pan(by: CGSize(width: 0, height: -pan))
    default: session.viewport.pan(by: CGSize(width: 0, height: pan))
    }
  }

  override func resignFirstResponder() -> Bool {
    releaseSpace()
    return super.resignFirstResponder()
  }

  /// When focus moves on, the key-up goes elsewhere and Space would seem held forever.
  func releaseSpace() {
    guard isSpaceHeld else { return }
    isSpaceHeld = false
    window?.invalidateCursorRects(for: self)
  }

  // MARK: - Accessibility

  override func isAccessibilityElement() -> Bool {
    session.phase == .ready
  }

  override func accessibilityRole() -> NSAccessibility.Role? {
    session.mode == .slider ? .slider : .image
  }

  override func accessibilityLabel() -> String? {
    session.mode == .slider ? L10n.Compare.dividerAccessibility : session.mode.title
  }

  override func accessibilityValue() -> Any? {
    switch session.mode {
    case .slider: "\(Int((session.divider * 100).rounded()))%"
    case .sideBySide: nil
    case .difference: session.differenceSummary
    }
  }

  override func accessibilityPerformIncrement() -> Bool {
    stepDivider(by: 0.05)
  }

  override func accessibilityPerformDecrement() -> Bool {
    stepDivider(by: -0.05)
  }

  private func stepDivider(by step: CGFloat) -> Bool {
    guard session.mode == .slider else { return false }
    session.setDivider(session.divider + step)
    NSAccessibility.post(element: self, notification: .valueChanged)
    return true
  }
}
