//
//  QuickAccessHoverShortcutRegistry.swift
//  Snapzy
//
//  Only an exact, currently actionable binding may shadow the foreground app.
//  This panel never becomes key. The manager owns target selection and teardown.
//

import AppKit
import Combine
import Foundation

@MainActor
final class QuickAccessHoverShortcutRegistry {
  /// The second argument is false for passive events from another app.
  var handleKey: ((NSEvent, Bool) -> Bool)?

  private let store: QuickAccessActionShortcutStore
  private var eventTap: CFMachPort?
  private var runLoopSource: CFRunLoopSource?
  private var globalKeyMonitor: Any?
  private var localKeyMonitor: Any?
  private var isPanelActive = false
  private var isRegistered = false
  private var pendingDisarm: DispatchWorkItem?
  private var storeObserver: AnyCancellable?

  /// Reuse the tap for rapid captures. The logical gate closes immediately.
  private static let disarmDelay: TimeInterval = 0.25

  init(store: QuickAccessActionShortcutStore? = nil) {
    self.store = store ?? .shared
    storeObserver = self.store.$isEnabled.dropFirst().sink { [weak self] enabled in
      guard let self, self.isPanelActive else { return }
      if enabled { self.arm() } else { self.unregisterAll() }
    }
  }

  deinit {
    // QuickAccessManager owns this registry for the app lifetime, but teardown
    // here also protects the unretained event-tap callback if that ownership
    // ever changes.
    pendingDisarm?.cancel()
    if let runLoopSource {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
      CFRunLoopSourceInvalidate(runLoopSource)
    }
    if let eventTap {
      CGEvent.tapEnable(tap: eventTap, enable: false)
      CFMachPortInvalidate(eventTap)
    }
    if let globalKeyMonitor {
      NSEvent.removeMonitor(globalKeyMonitor)
    }
    if let localKeyMonitor {
      NSEvent.removeMonitor(localKeyMonitor)
    }
  }

  // MARK: - Panel lifecycle

  func setPanelActive(_ active: Bool) {
    guard active != isPanelActive else { return }
    isPanelActive = active
    if active && store.isEnabled {
      arm()
    } else {
      scheduleDisarm()
    }
  }

  private func arm() {
    if let pendingDisarm {
      pendingDisarm.cancel()
      self.pendingDisarm = nil
    }
    guard !isRegistered, !AppLaunchPolicy().isNonInteractiveTestHost else { return }
    registerAll()
  }

  private func scheduleDisarm() {
    pendingDisarm?.cancel()
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated {
        guard let self, !self.isPanelActive else { return }
        self.pendingDisarm = nil
        self.unregisterAll()
      }
    }
    pendingDisarm = work
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.disarmDelay, execute: work)
  }

  private func registerAll() {
    if AXIsProcessTrusted(), installEventTap() {
      isRegistered = true
      return
    }

    installMonitorFallback()
    isRegistered = true
  }

  private func unregisterAll() {
    if let runLoopSource {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
      CFRunLoopSourceInvalidate(runLoopSource)
    }
    if let eventTap {
      CGEvent.tapEnable(tap: eventTap, enable: false)
      CFMachPortInvalidate(eventTap)
    }
    if let globalKeyMonitor {
      NSEvent.removeMonitor(globalKeyMonitor)
    }
    if let localKeyMonitor {
      NSEvent.removeMonitor(localKeyMonitor)
    }

    runLoopSource = nil
    eventTap = nil
    globalKeyMonitor = nil
    localKeyMonitor = nil
    isRegistered = false
  }

  private func installEventTap() -> Bool {
    let eventMask = CGEventMask(1) << CGEventMask(CGEventType.keyDown.rawValue)
    guard let eventTap = CGEvent.tapCreate(
      tap: .cgSessionEventTap,
      place: .headInsertEventTap,
      options: .defaultTap,
      eventsOfInterest: eventMask,
      callback: Self.tapCallback,
      userInfo: Unmanaged.passUnretained(self).toOpaque()
    ) else {
      DiagnosticLogger.shared.log(
        .debug,
        .action,
        "Quick access exact shortcut tap unavailable; using passive monitors"
      )
      return false
    }

    guard let runLoopSource = CFMachPortCreateRunLoopSource(nil, eventTap, 0) else {
      CFMachPortInvalidate(eventTap)
      return false
    }

    self.eventTap = eventTap
    self.runLoopSource = runLoopSource
    CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
    CGEvent.tapEnable(tap: eventTap, enable: true)
    return true
  }

  private func installMonitorFallback() {
    globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) {
      [weak self] event in
      MainActor.assumeIsolated {
        _ = self?.route(event, canConsume: false)
      }
    }

    localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
      [weak self] event in
      let handled = MainActor.assumeIsolated {
        self?.route(event, canConsume: true) ?? false
      }
      // Local monitors may consume an exact action for Snapzy's own windows;
      // the global monitor is observational and cannot consume external-app
      // events. Unregistered local events always continue to the responder.
      return handled ? nil : event
    }
  }

  private static let tapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let registry = Unmanaged<QuickAccessHoverShortcutRegistry>
      .fromOpaque(userInfo)
      .takeUnretainedValue()
    return MainActor.assumeIsolated {
      registry.handleTapEvent(type: type, event: event)
    }
  }

  /// Routes an event from the session tap. Returning the original event keeps
  /// every unregistered combination flowing to the focused application.
  private func handleTapEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      if let eventTap {
        CGEvent.tapEnable(tap: eventTap, enable: true)
      }
      return Unmanaged.passUnretained(event)
    }

    guard type == .keyDown, isPanelActive,
          let keyEvent = NSEvent(cgEvent: event), route(keyEvent, canConsume: true) else {
      return Unmanaged.passUnretained(event)
    }
    return nil
  }

  private func route(_ event: NSEvent, canConsume: Bool) -> Bool {
    guard isPanelActive, store.isEnabled, !KeyboardShortcutManager.shared.isTemporarilySuspended else {
      return false
    }
    return handleKey?(event, canConsume) ?? false
  }

  // MARK: - Exact matching

  /// Testable routing seam shared by the event tap and monitor fallback.
  /// `ShortcutConfig.matches(event:)` compares the complete supported modifier
  /// set, so a binding such as ⌘P never matches ⌘⇧P, ⌘⌥P, or ⌃⌘P.
  static func matchingAction(
    for event: NSEvent,
    bindings: [(action: QuickAccessActionKind, shortcut: ShortcutConfig)]
  ) -> QuickAccessActionKind? {
    guard event.type == .keyDown else { return nil }
    return bindings.first { $0.shortcut.matches(event: event) }?.action
  }
}
