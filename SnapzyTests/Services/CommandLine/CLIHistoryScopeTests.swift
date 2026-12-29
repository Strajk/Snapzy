//
//  CLIHistoryScopeTests.swift
//  SnapzyTests
//
//  Reading History is approved separately from capturing: neither approval
//  grants the other, and a refusal for capturing covers History too.
//

import AppKit
@testable import Snapzy
import SnapzyCLIProtocol
import XCTest

private let terminal = CLICallerIdentity(
  key: "team:APPLE:com.apple.Terminal",
  displayName: "Terminal",
  bundleID: "com.apple.Terminal",
  teamID: "APPLE",
  path: "/System/Applications/Utilities/Terminal.app"
)

@MainActor
private final class ScopePrompter: CLIAuthorizationPrompting {
  var results: [CLIAuthorizationPromptResult]
  private(set) var asked: [CLIAccessScope] = []

  init(_ results: [CLIAuthorizationPromptResult]) {
    self.results = results
  }

  /// Explicit and nonisolated: see #668 (main-actor deinit back-deploy abort on macOS 13-15).
  deinit {}

  func ask(_: CLICallerIdentity, scope: CLIAccessScope, command _: String) -> CLIAuthorizationPromptResult {
    asked.append(scope)
    return results.isEmpty ? .timedOut : results.removeFirst()
  }
}

@MainActor
final class CLIHistoryScopeTests: XCTestCase {
  private var defaults: UserDefaults!
  private var captureStore: CLIAuthorizationStore!
  private var historyStore: CLIAuthorizationStore!

  override func setUp() {
    super.setUp()
    // One suite for both, as in the app: the keys alone keep the decisions apart.
    defaults = UserDefaultsFactory.make()
    captureStore = CLIAuthorizationStore(defaults: defaults)
    historyStore = CLIAuthorizationStore(defaults: defaults, key: PreferencesKeys.cliHistoryApprovedCallers)
  }

  private func make(_ results: [CLIAuthorizationPromptResult]) -> (CLIAuthorizationCoordinator, ScopePrompter) {
    let prompter = ScopePrompter(results)
    return (
      CLIAuthorizationCoordinator(store: captureStore, historyStore: historyStore, prompter: prompter),
      prompter
    )
  }

  private func ask(_ coordinator: CLIAuthorizationCoordinator, _ method: CLIMethod) async -> CLIAuthorizationOutcome {
    await coordinator.authorize(caller: terminal, method: method.rawValue, allowedForConnection: false)
  }

  func testOnlyHistoryMethodsUseTheHistoryScope() {
    let history = CLIMethod.allCases.filter { CLIAccessScope(method: $0.rawValue) == .history }
    XCTAssertEqual(history, [.historyList])
  }

  func testAppApprovedForCapturingIsStillAskedForHistory() async {
    captureStore.record(terminal, decision: .allow)
    let (coordinator, prompter) = make([.timedOut])

    guard case .denied(let error) = await ask(coordinator, .historyList) else { return XCTFail("history was readable") }

    XCTAssertEqual(error.code, .notAuthorized)
    XCTAssertEqual(prompter.asked, [.history])
    XCTAssertEqual(coordinator.authorizationStatus(for: terminal, scope: .history, allowedForConnection: false),
                   .undetermined)
    XCTAssertEqual(coordinator.authorizationStatus(for: terminal, allowedForConnection: false), .allowed)
  }

  func testAllowingHistoryDoesNotAllowCapturing() async {
    let (coordinator, prompter) = make([.alwaysAllow, .timedOut])

    let first = await ask(coordinator, .historyList)
    let second = await ask(coordinator, .historyList)
    guard case .denied = await ask(coordinator, .captureScreen) else { return XCTFail("capture was allowed") }

    XCTAssertEqual([first, second], [.allowed, .allowed])
    XCTAssertEqual(prompter.asked, [.history, .capture])
    XCTAssertTrue(captureStore.callers.isEmpty)
    XCTAssertEqual(CLIAuthorizationStore(defaults: defaults, key: PreferencesKeys.cliHistoryApprovedCallers)
      .decision(for: terminal.key), .allow, "remembered after a relaunch")
  }

  func testRefusingHistoryKeepsCapturing() async {
    captureStore.record(terminal, decision: .allow)
    let (coordinator, prompter) = make([.deny])

    guard case .denied(let error) = await ask(coordinator, .historyList) else { return XCTFail() }
    guard case .denied = await ask(coordinator, .historyList) else { return XCTFail() }
    let capture = await ask(coordinator, .captureScreen)

    XCTAssertEqual(error.message, "Terminal is not allowed to read Snapzy's History")
    XCTAssertEqual(capture, .allowed)
    XCTAssertEqual(prompter.asked, [.history], "a refusal is remembered")
  }

  func testAppRefusedForCapturingIsRefusedForHistoryWithoutAPrompt() async {
    captureStore.record(terminal, decision: .deny)
    historyStore.record(terminal, decision: .allow)
    let (coordinator, prompter) = make([.alwaysAllow])

    guard case .denied = await ask(coordinator, .historyList) else { return XCTFail() }

    XCTAssertTrue(prompter.asked.isEmpty)
    XCTAssertEqual(coordinator.authorizationStatus(for: terminal, scope: .history, allowedForConnection: false), .denied)
  }

  func testConcurrentRequestsForBothScopesGetTheirOwnPrompt() async {
    let (coordinator, prompter) = make([.allowOnce, .allowOnce])

    async let capture = ask(coordinator, .captureScreen)
    async let history = ask(coordinator, .historyList)
    let outcomes = await [capture, history]

    XCTAssertEqual(outcomes, [.allowedForConnection, .allowedForConnection])
    XCTAssertEqual(Set(prompter.asked), [.capture, .history])
  }

  func testSettingsRowsMergeBothDecisions() {
    let other = CLICallerIdentity(key: "path:/x", displayName: "x", bundleID: nil, teamID: nil, path: "/x")
    captureStore.record(terminal, decision: .allow, now: Date(timeIntervalSince1970: 100))
    historyStore.record(terminal, decision: .deny, now: Date(timeIntervalSince1970: 300))
    historyStore.record(other, decision: .allow, now: Date(timeIntervalSince1970: 200))

    let rows = CLIAllowedApp.merge(capture: captureStore.callers, history: historyStore.callers)

    XCTAssertEqual(rows.map(\.id), [terminal.key, "path:/x"])
    XCTAssertEqual(rows.map(\.captureDecision), [.allow, nil])
    XCTAssertEqual(rows.map(\.historyDecision), [.deny, .allow])

    captureStore.record(other, decision: .deny, now: Date(timeIntervalSince1970: 400))
    let refused = CLIAllowedApp.merge(capture: captureStore.callers, history: historyStore.callers).first
    XCTAssertEqual(refused?.id, "path:/x")
    XCTAssertEqual(refused?.historyDecision, .deny, "shows what the app can do, not the stale approval")
  }

  // MARK: - Rendering (opt-in)

  /// Shows the real alert without running it modally, so it can be looked at without
  /// interrupting anyone. Writes window numbers to SNAPZY_RENDER_CLI_PROMPT and keeps the
  /// windows up until that file is deleted (30 s at most).
  func testRenderHistoryPrompt() throws {
    guard let output = ProcessInfo.processInfo.environment["SNAPZY_RENDER_CLI_PROMPT"] else {
      throw XCTSkip("Set SNAPZY_RENDER_CLI_PROMPT to a file path to show the approval alert")
    }
    var alerts: [NSAlert] = []
    for (index, name) in [NSAppearance.Name.aqua, .darkAqua].enumerated() {
      let alert = CLIAuthorizationPromptController.makeAlert(terminal, scope: .history, command: "history list")
      alert.window.appearance = NSAppearance(named: name)
      alert.layout()
      alert.window.setFrameOrigin(NSPoint(x: 80 + index * 320, y: 120))
      alert.window.orderFrontRegardless()
      alerts.append(alert)
    }
    let numbers = alerts.map { String($0.window.windowNumber) }.joined(separator: "\n")
    try numbers.write(toFile: output, atomically: true, encoding: .utf8)

    let deadline = Date().addingTimeInterval(30)
    while Date() < deadline, FileManager.default.fileExists(atPath: output) {
      RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }
    alerts.forEach { $0.window.orderOut(nil) }
  }
}
