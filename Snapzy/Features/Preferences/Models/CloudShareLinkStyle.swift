//
//  CloudShareLinkStyle.swift
//  Snapzy
//
//  How new S3 and R2 uploads are named, which is what a share link shows
//

import Foundation

nonisolated enum CloudShareLinkStyle: String, CaseIterable, Identifiable {
  case descriptive
  case short

  static let defaultStyle: CloudShareLinkStyle = .descriptive

  var id: String { rawValue }

  static func stored(userDefaults: UserDefaults = .standard) -> CloudShareLinkStyle {
    CloudShareLinkStyle(
      rawValue: userDefaults.string(forKey: PreferencesKeys.cloudShareLinkStyle) ?? ""
    ) ?? .defaultStyle
  }

  var displayName: String {
    switch self {
    case .descriptive: return L10n.CloudSettings.shareLinkStyleDescriptive
    case .short: return L10n.CloudSettings.shareLinkStyleShort
    }
  }
}

nonisolated struct CloudObjectNaming: Equatable {
  enum ShortFormat: String, CaseIterable {
    case base62, hex8
  }

  let prefix: String
  let shortFormat: ShortFormat
  var directory: String { prefix + "/" }

  init(prefix: String = "snapzy", shortFormat: ShortFormat = .base62) {
    // The same path goes into a signed URL, a listing query and lifecycle XML.
    // Only use unreserved components and leave room for the generated filename.
    let path = prefix.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "/")))
    let valid = path.utf8.count <= 960 && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
      !$0.isEmpty && $0 != "." && $0 != ".." && $0.range(of: "[^a-zA-Z0-9._~-]", options: .regularExpression) == nil
    }
    self.prefix = valid && !path.isEmpty ? path : "snapzy"
    self.shortFormat = shortFormat
  }

  static func stored(userDefaults: UserDefaults = .standard) -> Self {
    Self(
      prefix: userDefaults.string(forKey: PreferencesKeys.cloudObjectPrefix) ?? "",
      shortFormat: ShortFormat(rawValue: userDefaults.string(forKey: PreferencesKeys.cloudShortKeyFormat) ?? "") ?? .base62
    )
  }
}
