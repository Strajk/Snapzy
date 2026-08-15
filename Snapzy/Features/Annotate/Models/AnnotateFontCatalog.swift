//
//  AnnotateFontCatalog.swift
//  Snapzy
//
//  Useful annotation typefaces, shown only when they are installed on this Mac.
//  The allowlist is the same for everyone; the visible list is "what you have."
//

import AppKit

/// Screenshot faces plus Graphik/Hack when installed. Stored `fontName`
/// values are catalog ids for the system faces (`SF Pro`, `SF Mono`,
/// `New York`) or the PostScript name AppKit resolved on this Mac.
nonisolated enum AnnotateFontCatalog {
  enum Category: String, CaseIterable, Identifiable {
    case sans
    case serif
    case mono
    case hand
    case display

    var id: String { rawValue }

    var title: String {
      switch self {
      case .sans: L10n.AnnotateUI.fontCategorySans
      case .serif: L10n.AnnotateUI.fontCategorySerif
      case .mono: L10n.AnnotateUI.fontCategoryMono
      case .hand: L10n.AnnotateUI.fontCategoryHand
      case .display: L10n.AnnotateUI.fontCategoryDisplay
      }
    }
  }

  enum Resolver: Equatable {
    case named(String)
    case system(NSFont.Weight)
    case systemSerif(NSFont.Weight)
    case systemMono(NSFont.Weight)
  }

  struct Face: Equatable {
    let storedName: String
    let resolver: Resolver
    let aliases: [String]

    func matches(_ fontName: String) -> Bool {
      if storedName.compare(fontName, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
        return true
      }
      return aliases.contains {
        $0.compare(fontName, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
      }
    }

    var isAvailable: Bool {
      switch resolver {
      case .named(let name):
        NSFont(name: name, size: 16) != nil
      case .system, .systemSerif, .systemMono:
        true
      }
    }
  }

  struct Family: Identifiable, Equatable {
    let id: String
    let displayName: String
    let category: Category
    let regular: Face
    let bold: Face?
    let sourceFamilyName: String?

    var supportsBold: Bool {
      guard let bold else { return false }
      return bold.storedName != regular.storedName
    }

    var isAvailable: Bool {
      regular.isAvailable
    }
  }

  static let defaultStoredName = "SF Pro"

  /// Allowlist only — never dump every installed family. Order is the
  /// picker order. A candidate is omitted when this Mac does not have it.
  private static let candidates: [Candidate] = [
    .system(id: "sf-pro", displayName: "SF Pro", category: .sans),
    .installed(id: "graphik", displayName: "Graphik", category: .sans, familyName: "Graphik"),
    .installed(id: "helvetica-neue", displayName: "Helvetica Neue", category: .sans, familyName: "Helvetica Neue"),
    .installed(id: "arial", displayName: "Arial", category: .sans, familyName: "Arial"),
    .installed(id: "avenir-next", displayName: "Avenir Next", category: .sans, familyName: "Avenir Next"),
    .installed(id: "sf-pro-rounded", displayName: "SF Rounded", category: .sans, familyName: "SF Pro Rounded"),
    .systemSerif(id: "new-york", displayName: "New York", category: .serif),
    .installed(id: "georgia", displayName: "Georgia", category: .serif, familyName: "Georgia"),
    .systemMono(id: "sf-mono", displayName: "SF Mono", category: .mono),
    .installed(id: "menlo", displayName: "Menlo", category: .mono, familyName: "Menlo"),
    .installed(id: "hack", displayName: "Hack", category: .mono, familyName: "Hack"),
    .installed(id: "marker-felt", displayName: "Marker Felt", category: .hand, familyName: "Marker Felt"),
    .installed(id: "impact", displayName: "Impact", category: .display, familyName: "Impact"),
    .installed(id: "typewriter", displayName: "Typewriter", category: .display, familyName: "American Typewriter"),
  ]

  static let families: [Family] = candidates.compactMap(resolve)

  static var availableFamilies: [Family] {
    families.filter(\.isAvailable)
  }

  static func groupedAvailableFamilies() -> [(category: Category, families: [Family])] {
    Category.allCases.compactMap { category in
      let items = availableFamilies.filter { $0.category == category }
      return items.isEmpty ? nil : (category, items)
    }
  }

  static func font(named fontName: String?, size: CGFloat) -> NSFont {
    let clampedSize = AnnotateTextSize.clamped(size)

    if let fontName {
      if let catalogFont = resolvedCatalogFont(named: fontName, size: clampedSize) {
        return catalogFont
      }
      if let namedFont = NSFont(name: fontName, size: clampedSize) {
        return namedFont
      }
    }

    return NSFont.systemFont(ofSize: clampedSize)
  }

  static func match(_ fontName: String) -> (family: Family, isBold: Bool)? {
    for family in families {
      if family.regular.matches(fontName) {
        return (family, false)
      }
      if let bold = family.bold, bold.matches(fontName) {
        return (family, true)
      }
    }

    // Saved PostScript names that are in the same installed family still
    // belong to that row even when they were not the regular/bold pick.
    if let installed = NSFont(name: fontName, size: 16),
       let familyName = installed.familyName,
       let family = families.first(where: { $0.sourceFamilyName == familyName }) {
      return (family, isHeavierThanRegular(fontName, in: family))
    }

    return nil
  }

  static func displayName(for fontName: String) -> String {
    if let match = match(fontName) {
      return match.family.displayName
    }
    if let font = NSFont(name: fontName, size: 16) {
      return font.familyName ?? fontName
    }
    return fontName
  }

  static func storedName(for family: Family, bold: Bool) -> String {
    if bold, let boldFace = family.bold {
      return boldFace.storedName
    }
    return family.regular.storedName
  }

  static func isBold(_ fontName: String) -> Bool {
    if let match = match(fontName) {
      return match.isBold
    }
    let font = font(named: fontName, size: 16)
    return NSFontManager.shared.traits(of: font).contains(.boldFontMask)
  }

  static func supportsBold(_ fontName: String) -> Bool {
    if let match = match(fontName) {
      return match.family.supportsBold
    }
    return togglingBold(of: fontName) != nil
  }

  static func togglingBold(of fontName: String) -> String? {
    if let match = match(fontName) {
      guard match.family.supportsBold else { return nil }
      return storedName(for: match.family, bold: !match.isBold)
    }

    let font = font(named: fontName, size: 16)
    let manager = NSFontManager.shared
    let converted: NSFont?
    if manager.traits(of: font).contains(.boldFontMask) {
      converted = manager.convert(font, toNotHaveTrait: .boldFontMask)
    } else {
      converted = manager.convert(font, toHaveTrait: .boldFontMask)
    }
    guard let converted, converted.fontName != font.fontName else { return nil }
    return converted.fontName
  }

  static func selecting(_ family: Family, preservingWeightOf fontName: String) -> String {
    storedName(for: family, bold: family.supportsBold && isBold(fontName))
  }

  private static func resolvedCatalogFont(named fontName: String, size: CGFloat) -> NSFont? {
    guard let match = match(fontName) else { return nil }
    let face = match.isBold ? (match.family.bold ?? match.family.regular) : match.family.regular
    return font(from: face.resolver, size: size)
  }

  private static func font(from resolver: Resolver, size: CGFloat) -> NSFont? {
    switch resolver {
    case .named(let name):
      return NSFont(name: name, size: size)
    case .system(let weight):
      return NSFont.systemFont(ofSize: size, weight: weight)
    case .systemSerif(let weight):
      let base = NSFont.systemFont(ofSize: size, weight: weight)
      guard let descriptor = base.fontDescriptor.withDesign(.serif) else { return nil }
      return NSFont(descriptor: descriptor, size: size)
    case .systemMono(let weight):
      return NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    }
  }

  private static func isHeavierThanRegular(_ fontName: String, in family: Family) -> Bool {
    guard family.supportsBold else { return false }
    if family.bold?.matches(fontName) == true { return true }
    guard let installed = NSFont(name: fontName, size: 16),
          let regular = NSFont(name: family.regular.storedName, size: 16) else {
      return false
    }
    return NSFontManager.shared.weight(of: installed) > NSFontManager.shared.weight(of: regular)
  }
}

// MARK: - Installed-family resolution

private extension AnnotateFontCatalog {
  struct Candidate {
    let id: String
    let displayName: String
    let category: Category
    let kind: Kind

    enum Kind {
      case system
      case systemSerif
      case systemMono
      case installedFamily(String)
    }

    static func system(id: String, displayName: String, category: Category) -> Candidate {
      Candidate(id: id, displayName: displayName, category: category, kind: .system)
    }

    static func systemSerif(id: String, displayName: String, category: Category) -> Candidate {
      Candidate(id: id, displayName: displayName, category: category, kind: .systemSerif)
    }

    static func systemMono(id: String, displayName: String, category: Category) -> Candidate {
      Candidate(id: id, displayName: displayName, category: category, kind: .systemMono)
    }

    static func installed(id: String, displayName: String, category: Category, familyName: String) -> Candidate {
      Candidate(id: id, displayName: displayName, category: category, kind: .installedFamily(familyName))
    }
  }

  struct InstalledMember {
    let postScriptName: String
    let weight: Int

    var isItalic: Bool {
      let name = postScriptName.lowercased()
      return name.contains("italic") || name.contains("oblique") || name.contains("inclined")
    }

    var isWidthVariant: Bool {
      let name = postScriptName.lowercased()
      return name.contains("condensed")
        || name.contains("compressed")
        || name.contains("expanded")
        || name.contains("narrow")
        || name.contains("extended")
    }
  }

  static func resolve(_ candidate: Candidate) -> Family? {
    switch candidate.kind {
    case .system:
      return Family(
        id: candidate.id,
        displayName: candidate.displayName,
        category: candidate.category,
        regular: Face(
          storedName: defaultStoredName,
          resolver: .system(.regular),
          aliases: ["SFPro-Regular", ".AppleSystemUIFont"]
        ),
        bold: Face(
          storedName: "SFPro-Bold",
          resolver: .system(.bold),
          aliases: ["SF Pro Bold", ".AppleSystemUIFontBold"]
        ),
        sourceFamilyName: "SF Pro"
      )
    case .systemSerif:
      return Family(
        id: candidate.id,
        displayName: candidate.displayName,
        category: candidate.category,
        regular: Face(
          storedName: "New York",
          resolver: .systemSerif(.regular),
          aliases: [".NewYork-Regular", "NewYork-Regular"]
        ),
        bold: Face(
          storedName: "New York Bold",
          resolver: .systemSerif(.bold),
          aliases: [".NewYork-Bold", "NewYork-Bold"]
        ),
        sourceFamilyName: nil
      )
    case .systemMono:
      return Family(
        id: candidate.id,
        displayName: candidate.displayName,
        category: candidate.category,
        regular: Face(
          storedName: "SF Mono",
          resolver: .systemMono(.regular),
          aliases: [".AppleSystemUIFontMonospaced-Regular"]
        ),
        bold: Face(
          storedName: "SF Mono Bold",
          resolver: .systemMono(.bold),
          aliases: [".AppleSystemUIFontMonospaced-Bold"]
        ),
        sourceFamilyName: nil
      )
    case .installedFamily(let familyName):
      return resolveInstalledFamily(candidate, familyName: familyName)
    }
  }

  static func resolveInstalledFamily(_ candidate: Candidate, familyName: String) -> Family? {
    let members = installedMembers(in: familyName).filter { !$0.isItalic && !$0.isWidthVariant }
    guard let regular = pickRegular(from: members),
          NSFont(name: regular.postScriptName, size: 16) != nil else {
      return nil
    }

    let bold = pickBold(from: members, regular: regular).flatMap { member -> Face? in
      guard NSFont(name: member.postScriptName, size: 16) != nil else { return nil }
      return Face(storedName: member.postScriptName, resolver: .named(member.postScriptName), aliases: [])
    }

    return Family(
      id: candidate.id,
      displayName: candidate.displayName,
      category: candidate.category,
      regular: Face(
        storedName: regular.postScriptName,
        resolver: .named(regular.postScriptName),
        aliases: [familyName]
      ),
      bold: bold,
      sourceFamilyName: familyName
    )
  }

  static func installedMembers(in familyName: String) -> [InstalledMember] {
    guard let rows = NSFontManager.shared.availableMembers(ofFontFamily: familyName) else {
      return []
    }

    return rows.compactMap { row in
      // AppKit's italic/condensed trait bits are often unset; names are reliable.
      let parts = row as [Any]
      guard let name = parts.first as? String else { return nil }
      let weight = (parts.count > 2 ? (parts[2] as? NSNumber)?.intValue : nil) ?? 5
      return InstalledMember(postScriptName: name, weight: weight)
    }
  }

  static func pickRegular(from members: [InstalledMember]) -> InstalledMember? {
    members.min { lhs, rhs in
      let left = abs(lhs.weight - 5)
      let right = abs(rhs.weight - 5)
      if left != right { return left < right }
      return lhs.weight < rhs.weight
    }
  }

  static func pickBold(from members: [InstalledMember], regular: InstalledMember) -> InstalledMember? {
    let heavier = members.filter {
      $0.weight > regular.weight && $0.postScriptName != regular.postScriptName
    }
    return heavier.min { lhs, rhs in
      let left = abs(lhs.weight - 9)
      let right = abs(rhs.weight - 9)
      if left != right { return left < right }
      return lhs.weight > rhs.weight
    }
  }
}
