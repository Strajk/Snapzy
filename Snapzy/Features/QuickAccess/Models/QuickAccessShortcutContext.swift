import AppKit
import Carbon.HIToolbox

/// A snapshot of the stack, newest first. Resolve the ID before consuming the
/// event so a newly arriving capture can never become the target of an old key.
struct QuickAccessShortcutContext {
  enum Command: Equatable {
    case focus(UUID?)
    case action(UUID, QuickAccessActionKind)
  }

  let ids: [UUID]
  let hovered: UUID?
  let focused: UUID?

  var target: UUID? {
    guard let id = hovered ?? focused ?? ids.first, ids.contains(id) else { return nil }
    return id
  }

  func command(
    for event: NSEvent,
    store: QuickAccessActionShortcutStore,
    canConsume: Bool,
    allowAutomatic: Bool,
    available: (UUID, QuickAccessActionKind) -> Bool
  ) -> Command? {
    guard event.type == .keyDown, store.isEnabled, let target else { return nil }

    // Passive global monitors cannot swallow the original keystroke. Preserve
    // the old hover fallback, but never run a background action on that path.
    if canConsume, store.validFocusShortcut?.matches(event: event) == true {
      return .focus(focused == nil ? target : nil)
    }

    if canConsume, focused != nil,
       event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
      switch Int(event.keyCode) {
      case kVK_Escape: return .focus(nil)
      case kVK_LeftArrow, kVK_UpArrow, kVK_RightArrow, kVK_DownArrow:
        guard let index = ids.firstIndex(of: target) else { return nil }
        let previous = [kVK_LeftArrow, kVK_UpArrow].contains(Int(event.keyCode))
        return .focus(ids[(index + (previous ? -1 : 1) + ids.count) % ids.count])
      default: break
      }
    }

    let hovering = hovered == target
    let hasFocus = canConsume && focused != nil
    guard hovering || hasFocus || (canConsume && allowAutomatic),
          let action = QuickAccessHoverShortcutRegistry.matchingAction(for: event, bindings: store.activeBindings),
          store.activation(for: action).allows(action, hovering: hovering, focused: hasFocus),
          available(target, action) else { return nil }
    return .action(target, action)
  }
}

extension QuickAccessItem {
  /// Shared with the card buttons. Don't swallow a foreground shortcut if the
  /// targeted card cannot perform it (for example an already uploaded image).
  func supportsCardAction(_ action: QuickAccessActionKind) -> Bool {
    switch action {
    case .pinToScreen:
      return !isVideo
    case .uploadToCloud:
      return CloudManager.shared.isConfigured && (cloudURL == nil || isCloudStale)
    case .optimize:
      return QuickAccessOptimizeStore.shared.canOptimize(self) && (!isWindowOpen || isPinned)
    case .copyPath:
      return !isWindowOpen || !TempCaptureManager.shared.isTempFile(url)
    case .copy, .saveOrOpen, .dismiss, .delete, .edit, .collapseToEdge:
      return true
    }
  }
}
