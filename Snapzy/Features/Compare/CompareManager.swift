//
//  CompareManager.swift
//  Snapzy
//
//  Opens and tracks compare windows.
//

import AppKit

@MainActor
final class CompareManager {
  static let shared = CompareManager()

  private var controllers: [CompareWindowController] = []

  private init() {}

  var hasOpenWindows: Bool {
    !controllers.isEmpty
  }

  /// Opens the pair, or says in a toast why it cannot be compared. `willOpen` runs only in the
  /// first case.
  func open(_ sources: [CompareSource], willOpen: () -> Void = {}) {
    let selection = CompareSelection.resolve(sources)
    guard case .ready(let before, let after) = selection else {
      DiagnosticLogger.shared.log(.warning, .ui, "Compare refused", context: ["count": "\(sources.count)"])
      if let explanation = selection.explanation {
        AppToastManager.shared.show(message: explanation, style: .warning)
      }
      return
    }
    willOpen()

    if let existing = controllers.first(where: { $0.shows(before, after) }) {
      existing.present()
      return
    }

    // Visible in the Dock and ⌘Tab while a window is open, like the editors.
    if NSApp.activationPolicy() != .regular {
      NSApp.setActivationPolicy(.regular)
    }
    let controller = CompareWindowController(session: CompareSession(older: before, newer: after))
    controller.onClose = { [weak self] closed in self?.didClose(closed) }
    controllers.append(controller)
    controller.present()
    DiagnosticLogger.shared.log(.info, .ui, "Compare window opened")
  }

  private func didClose(_ controller: CompareWindowController) {
    controllers.removeAll { $0 === controller }
    // After the window is really gone, and only when no other editor needs the Dock icon.
    DispatchQueue.main.async { [weak self] in
      guard let self, !hasOpenWindows,
            !AnnotateManager.shared.hasOpenWindows, !VideoEditorManager.shared.hasOpenWindows
      else { return }
      NSApp.revertActivationPolicyToAccessoryIfNeeded()
    }
  }
}

extension HistoryWindowController {
  /// The panel closes only when the comparison opens, so a refused selection can be corrected.
  func compare(_ records: [CaptureHistoryRecord]) {
    CompareManager.shared.open(records.map(CompareSource.init(record:))) {
      HistoryFloatingManager.shared.hide()
    }
  }
}
