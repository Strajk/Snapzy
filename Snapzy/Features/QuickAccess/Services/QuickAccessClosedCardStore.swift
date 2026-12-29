//
//  QuickAccessClosedCardStore.swift
//  Snapzy
//
//  Recently closed Quick Access cards, so the last one can be reopened.
//

import Foundation

/// Remembers closed cards for this app session, newest first.
///
/// File lifetime: dismissing a card may delete its temp file (History off, nothing
/// else uses it). Reopening needs that file, so instead of deleting it right away
/// the store can *hold* it. A hold ends when the card is reopened, after
/// `holdDuration`, when the entry falls off the list, or at quit. Files that survive
/// a dismiss anyway (saved, in History, on the clipboard) are never held: whoever
/// keeps them decides when they go, and a missing file is skipped on reopen.
@MainActor
final class QuickAccessClosedCardStore {
  struct Entry {
    var item: QuickAccessItem
    var annotationSession: AnnotationSessionData?
    var videoSession: VideoEditorSessionData?
    /// The file was handed to another app (copy, drag), so closing the reopened
    /// card must not delete it either.
    var isFileShared = false
    var closedAt = Date()
    fileprivate(set) var holdExpiry: Date?

    var isHeld: Bool { holdExpiry != nil }
  }

  static let limit = 10
  /// Long enough to notice a lost card, short enough that a dismissed capture
  /// does not linger on disk for people who turned History off.
  static let holdDuration: TimeInterval = 10 * 60
  static let heldPathsKey = "quickAccess.closedCards.heldPaths"

  private(set) var entries: [Entry] = []

  /// Called when a hold ends without a reopen. The receiver re-checks History and
  /// clipboard references, which may have appeared since the card was closed.
  var onHoldEnded: (URL) -> Void = { _ in }

  private let lifetime: CaptureFileLifetime
  private let defaults: UserDefaults
  private let now: () -> Date
  private var expiryTimer: Timer?

  init(
    lifetime: CaptureFileLifetime? = nil,
    defaults: UserDefaults = .standard,
    now: @escaping () -> Date = Date.init
  ) {
    self.lifetime = lifetime ?? .shared
    self.defaults = defaults
    self.now = now
  }

  /// See `TempCaptureManager.deinit` (#668).
  nonisolated deinit {}

  func contains(_ url: URL) -> Bool {
    index(of: url) != nil
  }

  /// - Parameter asOldest: put the card at the end of the walk-back order. Used when
  ///   reopening into a full stack evicts a card: at the front, it would be the next
  ///   one reopened and the walk would never get past it.
  func record(_ entry: Entry, asOldest: Bool = false) {
    // One entry per file. The new close decides about the file again.
    removeWithoutReclaiming { $0.item.id == entry.item.id || Self.isSameFile($0.item.url, entry.item.url) }
    var entry = entry
    entry.closedAt = now()
    entries.insert(entry, at: asOldest ? entries.count : 0)
    while entries.count > Self.limit {
      endHold(entries.removeLast(), reclaim: true)
    }
    holdsChanged()
  }

  /// Keeps a file that is about to be deleted. Returns false when the file is not
  /// ours to keep, and the caller should delete it as usual.
  func hold(_ url: URL) -> Bool {
    guard let index = index(of: url) else { return false }
    if entries[index].isHeld { return true }
    guard lifetime.retain(url) else { return false }
    entries[index].holdExpiry = now().addingTimeInterval(Self.holdDuration)
    holdsChanged()
    return true
  }

  /// Removes and returns the newest entry. Its hold is released: the caller owns the file.
  func popNewest() -> Entry? {
    endExpiredHolds()
    guard !entries.isEmpty else { return nil }
    let entry = entries.removeFirst()
    endHold(entry, reclaim: false)
    holdsChanged()
    return entry
  }

  /// Applies late results (upload finished, GIF converted) to a card that closed meanwhile.
  @discardableResult
  func update(id: UUID, _ change: (inout QuickAccessItem) -> Void) -> Bool {
    guard let index = entries.firstIndex(where: { $0.item.id == id }) else { return false }
    let oldURL = entries[index].item.url
    change(&entries[index].item)
    if !Self.isSameFile(oldURL, entries[index].item.url) {
      // Whoever moved the file dealt with the old path; the hold follows the capture.
      if entries[index].isHeld {
        lifetime.release(oldURL)
        if !lifetime.retain(entries[index].item.url) { entries[index].holdExpiry = nil }
      }
      // The cached recipe points at a snapshot stored for the old path; the editor reloads it from disk.
      entries[index].videoSession = nil
      holdsChanged()
    }
    return true
  }

  func id(for url: URL) -> UUID? {
    index(of: url).map { entries[$0].item.id }
  }

  /// The user deleted these captures. The caller deletes the files.
  func forget(_ urls: [URL]) {
    let files = Set(urls.map(\.standardizedFileURL))
    guard entries.contains(where: { files.contains($0.item.url.standardizedFileURL) }) else { return }
    removeWithoutReclaiming { files.contains($0.item.url.standardizedFileURL) }
    holdsChanged()
  }

  /// Ends every hold now: app quit, Quick Access turned off, cache cleared.
  func removeAll() {
    // Also keeps a crashed session's held paths intact until launch cleanup has read them.
    guard !entries.isEmpty else { return }
    let removed = entries
    entries.removeAll()
    for entry in removed { endHold(entry, reclaim: true) }
    holdsChanged()
  }

  func endExpiredHolds() {
    let current = now()
    let expired = entries.filter { $0.holdExpiry.map { $0 <= current } ?? false }
    guard !expired.isEmpty else { return }
    entries.removeAll { entry in expired.contains { $0.item.id == entry.item.id } }
    for entry in expired { endHold(entry, reclaim: true) }
    holdsChanged()
  }

  /// Files a crashed session was still holding. With History on, launch cleanup keeps
  /// recent temp files, so without this list they would stay until retention, or forever.
  func takePathsHeldByLastSession() -> [URL] {
    let paths = defaults.stringArray(forKey: Self.heldPathsKey) ?? []
    defaults.removeObject(forKey: Self.heldPathsKey)
    return paths.map { URL(fileURLWithPath: $0) }
  }

  // MARK: - Private

  private static func isSameFile(_ lhs: URL, _ rhs: URL) -> Bool {
    lhs.standardizedFileURL == rhs.standardizedFileURL
  }

  private func index(of url: URL) -> Int? {
    entries.firstIndex { Self.isSameFile($0.item.url, url) }
  }

  private func removeWithoutReclaiming(where matches: (Entry) -> Bool) {
    let removed = entries.filter(matches)
    entries.removeAll(where: matches)
    for entry in removed { endHold(entry, reclaim: false) }
  }

  private func endHold(_ entry: Entry, reclaim: Bool) {
    guard entry.isHeld else { return }
    lifetime.release(entry.item.url)
    if reclaim { onHoldEnded(entry.item.url) }
  }

  private func holdsChanged() {
    let held = entries.filter(\.isHeld)
    let paths = held.map(\.item.url.path)
    if paths.isEmpty {
      defaults.removeObject(forKey: Self.heldPathsKey)
    } else {
      defaults.set(paths, forKey: Self.heldPathsKey)
    }

    expiryTimer?.invalidate()
    expiryTimer = nil
    guard let next = held.compactMap(\.holdExpiry).min() else { return }
    let timer = Timer(timeInterval: max(next.timeIntervalSince(now()), 0.1), repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.expiryTimer = nil
        self?.endExpiredHolds()
        self?.holdsChanged()
      }
    }
    timer.tolerance = 5
    RunLoop.main.add(timer, forMode: .common)
    expiryTimer = timer
  }
}
