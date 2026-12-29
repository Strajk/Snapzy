//
//  CLIHistoryHandlers.swift
//  Snapzy
//
//  `history.list`: captures the user already took, newest first. Selects only
//  the columns a caller may see, so nothing else about a capture (thumbnail,
//  linked project, record id) can leak through this method.
//

import Darwin
import Foundation
import GRDB
import SnapzyCLIProtocol

nonisolated struct CLIHistoryListHandler: CLIRequestHandling {
  func handle(_ params: HistoryListParams, context: CLIRequestContext) async throws -> CLIHistoryList {
    guard (1 ... HistoryListParams.maxLimit).contains(params.limit) else {
      throw CLIError(.invalidArguments, "limit must be between 1 and \(HistoryListParams.maxLimit)")
    }

    let source = await MainActor.run {
      (
        isEnabled: CaptureHistoryStore.shared.userDefaults.snapzyHistoryEnabled,
        pool: try? DatabaseManager.shared().dbPool
      )
    }
    let list = try await CLIHistorySource.list(params, isEnabled: source.isEnabled, database: source.pool)

    // Counts only: file names can be private and this log is shared in bug reports.
    DiagnosticLogger.shared.log(
      .info,
      .cli,
      "CLI read capture history",
      context: ["caller": context.caller?.displayName ?? "unknown", "count": "\(list.captures.count)"]
    )
    return list
  }
}

nonisolated enum CLIHistorySource {
  struct Entry: Equatable, Sendable {
    let path: String
    let type: String
    let capturedAt: Date
    var width: Int?
    var height: Int?
    var duration: Double?
    var recordedBytes: Int64 = 0
  }

  /// Runs off the main actor: thousands of rows or files on a slow disk must not stall the app.
  static func list(
    _ params: HistoryListParams,
    isEnabled: Bool,
    database: (any DatabaseReader)?
  ) async throws -> CLIHistoryList {
    // Rows can outlive the switch. Someone who turned History off does not expect it to be read.
    guard isEnabled else {
      throw CLIError(.disabled, "History is turned off in Snapzy", hint: "Turn it on in Settings → History")
    }

    let unavailable = CLIError(
      .appUnavailable,
      "Snapzy could not read its History",
      hint: "Quit and reopen Snapzy, then retry"
    )
    guard let database else { throw unavailable }
    let entries: [Entry]
    do {
      entries = try await database.read { try fetch($0, params) }
    } catch {
      DiagnosticLogger.shared.logError(.cli, error, "CLI capture history read failed")
      throw unavailable
    }
    return select(entries, params, fileSize: regularFileSize)
  }

  static func fetch(_ db: Database, _ params: HistoryListParams) throws -> [Entry] {
    var conditions = ["isDeleted = 0"]
    var arguments: [any DatabaseValueConvertible] = []
    if let type = params.type {
      conditions.append("captureType = ?")
      arguments.append(type.rawValue)
    }
    if let since = params.since {
      // Dates are stored as "yyyy-…" text and compared as text, so stay within four-digit years.
      conditions.append("capturedAt >= ?")
      arguments.append(Date(timeIntervalSince1970: min(max(since, 0), 253_402_300_799)))
    }
    let rows = try Row.fetchAll(
      db,
      sql: """
      SELECT filePath, captureType, capturedAt, width, height, duration, fileSize
      FROM captureHistoryRecord WHERE \(conditions.joined(separator: " AND "))
      ORDER BY capturedAt DESC, rowid DESC
      """,
      arguments: StatementArguments(arguments)
    )
    return rows.compactMap(entry)
  }

  /// `fromDatabaseValue` instead of typed subscripts, which trap on a damaged value.
  private static func entry(_ row: Row) -> Entry? {
    guard
      let path = String.fromDatabaseValue(row["filePath"]), !path.isEmpty,
      let type = String.fromDatabaseValue(row["captureType"]),
      let capturedAt = Date.fromDatabaseValue(row["capturedAt"])
    else { return nil }
    return Entry(
      path: path,
      type: type,
      capturedAt: capturedAt,
      width: Int.fromDatabaseValue(row["width"]),
      height: Int.fromDatabaseValue(row["height"]),
      duration: Double.fromDatabaseValue(row["duration"]),
      recordedBytes: Int64.fromDatabaseValue(row["fileSize"]) ?? 0
    )
  }

  /// `entries` newest first. Checks files lazily, so a short list never touches the whole history.
  static func select(
    _ entries: [Entry],
    _ params: HistoryListParams,
    fileSize: (String) -> Int64?
  ) -> CLIHistoryList {
    let dates = ISO8601DateFormatter()
    var captures: [CLIHistoryItem] = []
    // Running an automation on a file adds a second row for it; the caller wants the file once.
    var seenPaths = Set<String>()

    for entry in entries {
      if captures.count >= params.limit { break }
      if let match = params.match, !match.isEmpty,
         !(entry.path as NSString).lastPathComponent.localizedStandardContains(match) {
        continue
      }
      guard seenPaths.insert(entry.path).inserted else { continue }
      let bytes = fileSize(entry.path)
      if bytes == nil, !params.includeMissing { continue }

      captures.append(CLIHistoryItem(
        path: entry.path,
        type: entry.type,
        capturedAt: dates.string(from: entry.capturedAt),
        width: entry.width,
        height: entry.height,
        durationSeconds: entry.duration.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil },
        bytes: bytes ?? entry.recordedBytes,
        missing: bytes == nil
      ))
    }
    return CLIHistoryList(captures: captures)
  }

  /// `nil` unless a regular file (or a link to one) is there.
  static func regularFileSize(_ path: String) -> Int64? {
    var info = stat()
    guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
    return Int64(info.st_size)
  }
}
