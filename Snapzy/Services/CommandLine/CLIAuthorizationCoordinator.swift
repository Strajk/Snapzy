//
//  CLIAuthorizationCoordinator.swift
//  Snapzy
//
//  Decides whether a CLI caller may run a command: a stored decision, or a
//  prompt the first time an app asks. Prompts are shown one at a time, and
//  concurrent requests from the same app share one prompt.
//

import Foundation
import SnapzyCLIProtocol

nonisolated enum CLIAuthorizationOutcome: Equatable, Sendable {
  case allowed
  /// "Allow Once": allowed for the rest of this connection only.
  case allowedForConnection
  case denied(CLIError)
}

nonisolated protocol CLIAuthorizing: Sendable {
  func authorize(_ context: CLIRequestContext, method: String) async -> CLIAuthorizationOutcome
}

enum CLIAuthorizationPromptResult: Equatable {
  case alwaysAllow
  case allowOnce
  case deny
  case timedOut
}

@MainActor
protocol CLIAuthorizationPrompting {
  func ask(_ caller: CLICallerIdentity, scope: CLIAccessScope, command: String) -> CLIAuthorizationPromptResult
}

@MainActor
final class CLIAuthorizationCoordinator {
  static let shared = CLIAuthorizationCoordinator(
    store: .shared,
    historyStore: .history,
    prompter: CLIAuthorizationPromptController()
  )

  /// Answered before authorization so `snapzy doctor` can explain what is missing.
  /// Agent methods carry their own one-run session token (AgentBridge) instead.
  nonisolated static let exemptMethods: Set<String> = [
    CLIMethod.hello.rawValue,
    CLIMethod.systemStatus.rawValue,
    CLIMethod.agentTools.rawValue,
    CLIMethod.agentCall.rawValue,
  ]

  private let store: CLIAuthorizationStore
  private let historyStore: CLIAuthorizationStore
  private let prompter: CLIAuthorizationPrompting
  /// Keyed by caller and scope: a prompt about capturing never answers one about History.
  private var promptsByCaller: [PromptKey: Task<CLIAuthorizationPromptResult, Never>] = [:]
  private var lastPrompt: Task<CLIAuthorizationPromptResult, Never>?
  private struct PromptKey: Hashable {
    let caller: String
    let scope: CLIAccessScope
  }

  /// Requests still waiting on each caller's prompt. A queued prompt whose
  /// requests all went away (CLI killed, timed out) is never shown.
  private var waiters: [PromptKey: [Waiter]] = [:]

  /// Prompts (one per app and scope) that may wait at once; more are refused so a
  /// script cannot queue prompts until the user gives in.
  static let maxPendingPrompts = 3

  /// Freed after every prompt, so it needs the explicit deinit too.
  private final class Waiter {
    var isCancelled = false

    /// Explicit and nonisolated: the synthesized main-actor deinit hops through the
    /// back-deployed swift_task_deinitOnExecutor, which aborts on macOS 13-15 (#668).
    deinit {}
  }

  init(store: CLIAuthorizationStore, historyStore: CLIAuthorizationStore, prompter: CLIAuthorizationPrompting) {
    self.store = store
    self.historyStore = historyStore
    self.prompter = prompter
  }

  /// Explicit and nonisolated: the synthesized main-actor deinit hops through the
  /// back-deployed swift_task_deinitOnExecutor, which aborts on macOS 13-15 (#668).
  deinit {}

  func authorize(caller: CLICallerIdentity?, method: String,
                 allowedForConnection: Bool) async -> CLIAuthorizationOutcome {
    guard !Self.exemptMethods.contains(method) else { return .allowed }
    guard let caller else {
      return .denied(CLIError(.notAuthorized, "Snapzy could not tell which app is running snapzy"))
    }
    if allowedForConnection { return .allowed }

    let scope = CLIAccessScope(method: method)
    switch decision(for: caller, scope: scope) {
    case .allow:
      store(for: scope).touch(caller.key)
      return .allowed
    case .deny:
      return .denied(Self.deniedError(caller, scope: scope))
    case nil:
      break
    }

    guard promptsByCaller[PromptKey(caller: caller.key, scope: scope)] != nil
      || promptsByCaller.count < Self.maxPendingPrompts
    else {
      return .denied(CLIError(
        .notAuthorized,
        "Too many apps are waiting for approval in Snapzy",
        hint: "Answer the open Snapzy prompts, then retry"
      ))
    }

    switch await prompt(caller, scope: scope, command: Self.commandName(for: method)) {
    case .alwaysAllow:
      return .allowed
    case .allowOnce:
      return .allowedForConnection
    case .deny:
      return .denied(Self.deniedError(caller, scope: scope))
    case .timedOut:
      return .denied(CLIError(
        .notAuthorized,
        "Nobody approved \(caller.displayName) in Snapzy in time",
        hint: "Approve the request in Snapzy, or run `snapzy doctor`"
      ))
    }
  }

  func authorizationStatus(
    for caller: CLICallerIdentity?,
    scope: CLIAccessScope = .capture,
    allowedForConnection: Bool
  ) -> CLIStatus.Authorization {
    if allowedForConnection { return .allowed }
    switch caller.flatMap({ decision(for: $0, scope: scope) }) {
    case .allow: return .allowed
    case .deny: return .denied
    case nil: return .undetermined
    }
  }

  private func store(for scope: CLIAccessScope) -> CLIAuthorizationStore {
    scope == .history ? historyStore : store
  }

  /// Allowing one scope never allows the other, but an app refused for capturing is refused
  /// for History too: "Don't Allow" said it may not use Snapzy, so it gets no second prompt.
  private func decision(for caller: CLICallerIdentity, scope: CLIAccessScope) -> CLIApprovedCaller.Decision? {
    let capture = store.decision(for: caller.key)
    guard scope == .history, capture != .deny else { return capture }
    return historyStore.decision(for: caller.key)
  }

  private func prompt(_ caller: CLICallerIdentity, scope: CLIAccessScope,
                      command: String) async -> CLIAuthorizationPromptResult {
    let key = PromptKey(caller: caller.key, scope: scope)
    let waiter = Waiter()
    waiters[key, default: []].append(waiter)
    defer {
      waiters[key]?.removeAll { $0 === waiter }
      if waiters[key]?.isEmpty == true { waiters[key] = nil }
    }

    let task: Task<CLIAuthorizationPromptResult, Never>
    if let pending = promptsByCaller[key] {
      task = pending
    } else {
      let previous = lastPrompt
      task = Task { @MainActor [weak self, prompter] in
        _ = await previous?.value
        defer { self?.promptsByCaller[key] = nil }
        guard let self, waiters[key]?.contains(where: { !$0.isCancelled }) == true else {
          return .timedOut
        }
        // Refused for capturing while this prompt was queued behind that one.
        if decision(for: caller, scope: scope) == .deny { return .deny }
        let store = self.store(for: scope)
        let result = prompter.ask(caller, scope: scope, command: command)
        // Recorded before the pending prompt is cleared, so a request arriving
        // in between finds the decision instead of opening a second prompt.
        switch result {
        case .alwaysAllow: store.record(caller, decision: .allow)
        case .deny: store.record(caller, decision: .deny)
        case .allowOnce, .timedOut: break
        }
        return result
      }
      promptsByCaller[key] = task
      lastPrompt = task
    }

    return await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      Task { @MainActor in waiter.isCancelled = true }
    }
  }

  /// `capture.window` → `capture window`, as the user typed it. Only known
  /// methods are named: the prompt never shows text a client chose.
  nonisolated static func commandName(for method: String) -> String {
    guard let known = CLIMethod(rawValue: method) else { return "?" }
    return known.rawValue.replacingOccurrences(of: ".", with: " ")
  }

  private static func deniedError(_ caller: CLICallerIdentity, scope: CLIAccessScope) -> CLIError {
    CLIError(
      .notAuthorized,
      scope == .history
        ? "\(caller.displayName) is not allowed to read Snapzy's History"
        : "\(caller.displayName) is not allowed to use Snapzy from the command line",
      hint: "Remove it from Snapzy → Settings → Command Line → Allowed apps, then retry"
    )
  }
}

/// Bridges the connection queue to the main-actor coordinator.
nonisolated struct CLIAuthorizer: CLIAuthorizing {
  func authorize(_ context: CLIRequestContext, method: String) async -> CLIAuthorizationOutcome {
    await CLIAuthorizationCoordinator.shared.authorize(
      caller: context.caller,
      method: method,
      allowedForConnection: context.scopesAllowedForConnection.contains(CLIAccessScope(method: method))
    )
  }
}
