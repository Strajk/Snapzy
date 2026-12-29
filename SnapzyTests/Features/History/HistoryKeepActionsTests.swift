//
//  HistoryKeepActionsTests.swift
//  SnapzyTests
//

import AppKit
import Combine
import XCTest
@testable import Snapzy

@MainActor
final class HistoryKeepActionsTests: XCTestCase {
  private let history = CaptureHistoryStore.shared
  private let keep = HistoryKeepStore.shared
  private var alertTexts: [String] = []
  private var response = NSApplication.ModalResponse.alertSecondButtonReturn
  private var defaults: UserDefaults!
  private var suiteName: String!

  override func setUp() {
    suiteName = "SnapzyTests.HistoryKeepActions.\(UUID().uuidString)"
    defaults = UserDefaults(suiteName: suiteName)
    defaults.set(true, forKey: PreferencesKeys.historyEnabled)
    history.userDefaults = defaults
    HistoryKeepActions.runAlert = { [unowned self] alert in
      alertTexts.append(alert.informativeText)
      return response
    }
    reset()
  }

  override func tearDown() {
    reset()
    HistoryKeepActions.runAlert = { $0.runModal() }
    history.userDefaults = .standard
    UserDefaults.standard.removePersistentDomain(forName: suiteName)
  }

  func testToggleKeepsAMixedSelectionAndReleasesAFullyKeptOne() {
    let records = addRecords(3)
    HistoryKeepActions.toggle([records[0]])
    XCTAssertEqual(HistoryKeepActions.title(for: [records[0]]), L10n.HistoryKeep.stopKeeping)
    XCTAssertEqual(HistoryKeepActions.title(for: records), L10n.HistoryKeep.keep)

    HistoryKeepActions.toggle(records)
    XCTAssertEqual(keep.keptIDs, Set(records.map(\.id)))
    HistoryKeepActions.toggle(records)
    XCTAssertTrue(keep.keptIDs.isEmpty)
  }

  func testOneClickDeleteAsksOnlyForKeptCaptures() {
    let records = addRecords(2)
    XCTAssertTrue(keep.setKept(true, for: [records[0]]))

    XCTAssertEqual(HistoryWindowController.shared.deleteRecords([records[1]], asksConfirmation: false), 1)
    XCTAssertTrue(alertTexts.isEmpty)
    XCTAssertEqual(HistoryWindowController.shared.deleteRecords([records[0]], asksConfirmation: false), 0)
    XCTAssertTrue(alertTexts[0].contains(L10n.HistoryKeep.keptIncluded(1)))
    XCTAssertEqual(keep.keptIDs, [records[0].id])

    response = .alertFirstButtonReturn
    XCTAssertEqual(HistoryWindowController.shared.deleteRecords([records[0]], asksConfirmation: false), 1)
    XCTAssertTrue(keep.keptIDs.isEmpty)
    XCTAssertEqual(history.fetchRecords()?.count, 0)
  }

  func testClearHistoryAsksOnceAndCountsKeptCaptures() {
    let records = addRecords(4)
    history.refreshRecords()
    XCTAssertTrue(keep.setKept(true, for: Array(records.prefix(3))))
    response = .alertFirstButtonReturn

    XCTAssertEqual(HistoryWindowController.shared.clearAllHistory(), 4)
    XCTAssertEqual(alertTexts.count, 1)
    XCTAssertTrue(alertTexts[0].contains(L10n.HistoryKeep.keptIncluded(3)))
    XCTAssertTrue(keep.keptIDs.isEmpty)
  }

  func testConfirmationIsUnchangedWithoutKeptCaptures() {
    XCTAssertEqual(HistoryKeepActions.confirmationText("Delete?", deleting: addRecords(2)), "Delete?")
  }

  func testUnreadableListIsReplacedOnlyAfterConfirmation() throws {
    let record = addRecords(1)[0]
    try Data("broken".utf8).write(to: keep.fileURL)
    keep.reload()

    HistoryKeepActions.toggle([record])
    XCTAssertFalse(keep.isListReadable)
    XCTAssertEqual(try String(contentsOf: keep.fileURL, encoding: .utf8), "broken")

    response = .alertFirstButtonReturn
    HistoryKeepActions.toggle([record])
    XCTAssertEqual(alertTexts.count, 2)
    XCTAssertEqual(keep.keptIDs, [record.id])
  }

  func testKeptFilterCombinesWithTypeTimeAndSearch() async {
    let match = add("/tmp/invoice-new.png")
    let others = [
      add("/tmp/invoice-old.png", daysOld: 20), add("/tmp/invoice.mov", type: .video), add("/tmp/cat.png"),
    ]
    _ = add("/tmp/invoice-unkept.png")
    history.refreshRecords()
    XCTAssertTrue(keep.setKept(true, for: [match] + others))

    // Not `Just`: it completes at once, and the search debounce then drops its value.
    let search = CurrentValueSubject<String, Never>("invoice")
    let keptOnly = CurrentValueSubject<Bool, Never>(true)
    let model = HistorySearchViewModel(
      searchTextPublisher: search.eraseToAnyPublisher(),
      selectedFilterPublisher: Just(.screenshot).eraseToAnyPublisher(),
      selectedTimeFilterPublisher: Just(.last7Days).eraseToAnyPublisher(),
      keptOnlyPublisher: keptOnly.eraseToAnyPublisher()
    )
    await wait(for: model) { $0.map(\.id) == [match.id] }

    XCTAssertTrue(keep.setKept(false, for: [match]))
    await wait(for: model) { $0.isEmpty }

    keptOnly.send(false)
    await wait(for: model) { $0.count == 2 }
  }

  func testCommandKTogglesKeepButOnlyOutsideTextInput() throws {
    let panel = HistoryFloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200))
    defer { panel.close() }
    var posts = 0
    let token = NotificationCenter.default.addObserver(forName: .historyToggleKeep, object: panel, queue: nil) { _ in
      posts += 1
    }
    defer { NotificationCenter.default.removeObserver(token) }

    XCTAssertTrue(panel.performKeyEquivalent(with: try commandK(in: panel)))
    XCTAssertEqual(posts, 1)
    XCTAssertFalse(panel.performKeyEquivalent(with: try commandK(in: panel, extra: .shift)))

    let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 40))
    panel.contentView?.addSubview(textView)
    XCTAssertTrue(panel.makeFirstResponder(textView))
    _ = panel.performKeyEquivalent(with: try commandK(in: panel))
    XCTAssertEqual(posts, 1)
  }

  // MARK: - Helpers

  private func reset() {
    try? FileManager.default.removeItem(at: keep.fileURL)
    keep.reload()
    history.removeAll()
    history.refreshRecords()
  }

  private func add(
    _ path: String, type: CaptureHistoryType = .screenshot, daysOld: Double = 0
  ) -> CaptureHistoryRecord {
    let record = makeKeptRecord(path, type: type, daysOld: daysOld)
    history.add(record)
    return record
  }

  private func addRecords(_ count: Int) -> [CaptureHistoryRecord] {
    (0..<count).map { _ in add("/tmp/SnapzyKeepMissing_\(UUID().uuidString).png") }
  }

  private func wait(
    for model: HistorySearchViewModel, line: UInt = #line, until condition: ([CaptureHistoryRecord]) -> Bool
  ) async {
    for _ in 0..<100 where !condition(model.filteredRecords) { try? await Task.sleep(nanoseconds: 20_000_000) }
    XCTAssertTrue(condition(model.filteredRecords), "\(model.filteredRecords.map(\.fileName))", line: line)
  }

  private func commandK(in panel: NSPanel, extra: NSEvent.ModifierFlags = []) throws -> NSEvent {
    try XCTUnwrap(NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [.command, extra], timestamp: 0,
      windowNumber: panel.windowNumber, context: nil, characters: "k", charactersIgnoringModifiers: "k",
      isARepeat: false, keyCode: 40
    ))
  }
}
