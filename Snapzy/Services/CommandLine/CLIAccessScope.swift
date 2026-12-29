//
//  CLIAccessScope.swift
//  Snapzy
//
//  What an approval covers. The capture prompt promises only screen capture, so
//  an app allowed there must not gain the user's past captures without being
//  asked again: reading History is a separate decision with its own prompt.
//

import Foundation
import SnapzyCLIProtocol

nonisolated enum CLIAccessScope: Hashable, Sendable {
  /// Everything the original prompt covers: capture, record, list, automations.
  case capture
  /// `history.*`: captures the user already took.
  case history

  init(method: String) {
    self = method == CLIMethod.historyList.rawValue ? .history : .capture
  }
}

/// One app's row in Settings → Command Line → Allowed apps, with both decisions.
struct CLIAllowedApp: Identifiable, Equatable {
  /// The most recently used of the app's two entries; supplies name, icon and path.
  let caller: CLIApprovedCaller
  let captureDecision: CLIApprovedCaller.Decision?
  let historyDecision: CLIApprovedCaller.Decision?

  var id: String {
    caller.key
  }

  /// One row per app, most recently used first.
  static func merge(capture: [CLIApprovedCaller], history: [CLIApprovedCaller]) -> [CLIAllowedApp] {
    var seen = Set<String>()
    return (capture + history)
      .sorted { $0.lastUsedAt > $1.lastUsedAt }
      .filter { seen.insert($0.key).inserted }
      .map { caller in
        let captureDecision = capture.first { $0.key == caller.key }?.decision
        return CLIAllowedApp(
          caller: caller,
          captureDecision: captureDecision,
          // What the app can really do: a refusal for capturing covers History too.
          historyDecision: captureDecision == .deny
            ? .deny
            : history.first { $0.key == caller.key }?.decision
        )
      }
  }
}
