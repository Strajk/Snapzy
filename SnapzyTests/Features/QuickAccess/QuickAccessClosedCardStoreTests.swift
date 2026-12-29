import AppKit
@testable import Snapzy
import XCTest

@MainActor
final class QuickAccessClosedCardStoreTests: XCTestCase {
  private var clock = Date(timeIntervalSince1970: 1_000)
  private var lifetime: CaptureFileLifetime!
  private var defaults: UserDefaults!
  private var suiteName = ""
  private var reclaimed: [String] = []

  override func setUp() {
    super.setUp()
    suiteName = "QuickAccessClosedCardStoreTests.\(UUID().uuidString)"
    defaults = UserDefaults(suiteName: suiteName)
    lifetime = CaptureFileLifetime()
    reclaimed = []
  }

  override func tearDown() {
    defaults.removePersistentDomain(forName: suiteName)
    super.tearDown()
  }

  private func makeStore() -> QuickAccessClosedCardStore {
    let store = QuickAccessClosedCardStore(lifetime: lifetime, defaults: defaults, now: { self.clock })
    store.onHoldEnded = { self.reclaimed.append($0.lastPathComponent) }
    return store
  }

  private func url(_ name: String) -> URL {
    URL(fileURLWithPath: "/tmp/closed-cards/\(name)")
  }

  private func record(_ name: String, in store: QuickAccessClosedCardStore, asOldest: Bool = false) {
    store.record(.init(item: QuickAccessItem(url: url(name), thumbnail: NSImage())), asOldest: asOldest)
  }

  func testNewestFirstAndOldestFallsOffWithItsFile() {
    let store = makeStore()
    record("0", in: store)
    XCTAssertTrue(store.hold(url("0")))
    for index in 1 ... QuickAccessClosedCardStore.limit { record("\(index)", in: store) }

    XCTAssertEqual(store.entries.count, QuickAccessClosedCardStore.limit)
    XCTAssertEqual(reclaimed, ["0"], "The count limit also bounds held files")
    XCTAssertFalse(lifetime.isProtected(url("0")))
    XCTAssertEqual(store.popNewest()?.item.url, url("10"))
    XCTAssertEqual(store.popNewest()?.item.url, url("9"))
  }

  func testHoldExpiresAndTakesTheCardWithIt() {
    let store = makeStore()
    record("kept", in: store)
    record("held", in: store)
    XCTAssertTrue(store.hold(url("held")))
    XCTAssertTrue(lifetime.isProtected(url("held")))

    clock += QuickAccessClosedCardStore.holdDuration - 1
    store.endExpiredHolds()
    XCTAssertEqual(reclaimed, [])

    clock += 1
    store.endExpiredHolds()
    XCTAssertEqual(reclaimed, ["held"])
    XCTAssertFalse(lifetime.isProtected(url("held")))
    XCTAssertEqual(store.entries.map(\.item.url), [url("kept")], "Files that need no hold stay reopenable")
  }

  func testHoldNeedsAnEntryAndRespectsCacheCleanup() {
    let store = makeStore()
    XCTAssertFalse(store.hold(url("unknown")))
    record("a", in: store)
    XCTAssertNotNil(lifetime.beginCacheCleanup())
    XCTAssertFalse(store.hold(url("a")))
    lifetime.endCacheCleanup()
  }

  func testClosingTheSameFileAgainKeepsOneEntryAndDoesNotReclaim() {
    let store = makeStore()
    record("a", in: store)
    XCTAssertTrue(store.hold(url("a")))
    record("b", in: store)
    record("a", in: store)

    XCTAssertEqual(store.entries.map(\.item.url), [url("a"), url("b")])
    XCTAssertEqual(reclaimed, [])
    XCTAssertFalse(lifetime.isProtected(url("a")), "The new close decides about the file again")
  }

  func testPopAndForgetReleaseWithoutReclaiming() {
    let store = makeStore()
    for name in ["a", "b"] {
      record(name, in: store)
      XCTAssertTrue(store.hold(url(name)))
    }
    XCTAssertEqual(store.popNewest()?.item.url, url("b"))
    store.forget([url("a")])
    XCTAssertTrue(store.entries.isEmpty)
    XCTAssertEqual(reclaimed, [])
    XCTAssertFalse(lifetime.isProtected(url("a")) || lifetime.isProtected(url("b")))
    XCTAssertNil(defaults.object(forKey: QuickAccessClosedCardStore.heldPathsKey))
  }

  func testCardEvictedByReopeningGoesToTheEnd() {
    let store = makeStore()
    record("a", in: store)
    record("evicted", in: store, asOldest: true)
    XCTAssertEqual(store.entries.map(\.item.url), [url("a"), url("evicted")])
  }

  func testLateResultsReachAClosedCardAndTheHoldFollowsAMovedFile() {
    let store = makeStore()
    record("movie.mov", in: store)
    XCTAssertTrue(store.hold(url("movie.mov")))
    let id = store.entries[0].item.id

    XCTAssertTrue(store.update(id: id) { $0 = $0.replacingURL(self.url("movie.gif")) })
    XCTAssertFalse(lifetime.isProtected(url("movie.mov")))
    XCTAssertTrue(lifetime.isProtected(url("movie.gif")))
    XCTAssertTrue(store.contains(url("movie.gif")))
    XCTAssertFalse(store.update(id: UUID()) { _ in })
  }

  func testNextLaunchLearnsWhatACrashedSessionHeld() {
    let crashed = makeStore()
    record("a", in: crashed)
    XCTAssertTrue(crashed.hold(url("a")))

    let next = makeStore()
    next.removeAll()  // Quick Access turned off calls this during init, before launch cleanup.
    XCTAssertEqual(next.takePathsHeldByLastSession().map(\.path), [url("a").path])
    XCTAssertEqual(next.takePathsHeldByLastSession(), [])
  }

  func testQuitReclaimsEveryHeldFileOnly() {
    let store = makeStore()
    record("saved", in: store)
    record("held", in: store)
    XCTAssertTrue(store.hold(url("held")))
    store.removeAll()
    XCTAssertEqual(reclaimed, ["held"])
    XCTAssertTrue(store.entries.isEmpty)
  }
}
