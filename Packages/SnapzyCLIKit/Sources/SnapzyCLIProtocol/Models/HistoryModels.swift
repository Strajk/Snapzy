//
//  HistoryModels.swift
//  SnapzyCLIProtocol
//
//  Params and result for `history.list` (protocol 1.2), which serves both
//  `snapzy history latest` and `snapzy history list`. History can reveal private
//  captures, so an item carries only what a caller needs to pick and open a file:
//  never record ids, thumbnails, linked projects or anything about the source app.
//

import Foundation

public enum CLIHistoryType: String, Codable, Sendable, CaseIterable {
  case screenshot
  case video
  case gif
}

public struct HistoryListParams: Codable, Sendable, Equatable {
  /// Keeps the response far below the 1 MiB frame limit even with very long paths.
  public static let maxLimit = 500

  /// `nil` returns every type.
  public let type: CLIHistoryType?
  /// Most items to return, 1...`maxLimit`.
  public let limit: Int
  /// Only captures taken at or after this moment, in seconds since 1970.
  public let since: Double?
  /// Case- and accent-insensitive text the file name must contain.
  public let match: String?
  /// Also return captures whose file no longer exists.
  public let includeMissing: Bool

  public init(
    type: CLIHistoryType? = nil,
    limit: Int,
    since: Double? = nil,
    match: String? = nil,
    includeMissing: Bool = false
  ) {
    self.type = type
    self.limit = limit
    self.since = since
    self.match = match
    self.includeMissing = includeMissing
  }
}

public struct CLIHistoryItem: Codable, Sendable, Equatable {
  public let path: String
  /// `screenshot`, `video` or `gif`. Text, so a type added by a newer Snapzy still decodes.
  public let type: String
  /// ISO 8601 in UTC, such as `2026-11-23T09:15:00Z`.
  public let capturedAt: String
  /// Pixel size; absent when Snapzy did not record it.
  public let width: Int?
  public let height: Int?
  /// Videos and GIFs only.
  public let durationSeconds: Double?
  /// Current file size, or the last known one when the file is missing.
  public let bytes: Int64
  /// The file was deleted, moved outside Snapzy, or is on a disk that is not connected.
  public let missing: Bool

  public init(
    path: String,
    type: String,
    capturedAt: String,
    width: Int? = nil,
    height: Int? = nil,
    durationSeconds: Double? = nil,
    bytes: Int64,
    missing: Bool
  ) {
    self.path = path
    self.type = type
    self.capturedAt = capturedAt
    self.width = width
    self.height = height
    self.durationSeconds = durationSeconds
    self.bytes = bytes
    self.missing = missing
  }
}

public struct CLIHistoryList: Codable, Sendable, Equatable {
  /// Newest first.
  public let captures: [CLIHistoryItem]

  public init(captures: [CLIHistoryItem]) {
    self.captures = captures
  }
}
