// Frontmatter.swift: the YAML block at the top of a page (docs/notebook-files.md, "A page file").
//
// Only top-level `key: value` lines are read or written. Every other line is kept
// byte for byte, so keys another app wrote (Obsidian, the server) survive a save.

import Foundation

public struct Frontmatter: Equatable, Sendable {
  /// The block with its `---` fences and the line break after the closing fence,
  /// or "" when the page has none.
  public var text: String

  public init(_ text: String = "") { self.text = text }

  /// Splits a page into its frontmatter block and its body.
  public static func split(_ page: String) -> (frontmatter: Frontmatter, body: String) {
    var start = page.startIndex
    if page.hasPrefix("\u{FEFF}") { start = page.index(after: start) }
    let rest = page[start...]
    guard rest.hasPrefix("---\n") || rest.hasPrefix("---\r\n") else { return (Frontmatter(), page) }
    var index = rest.index(rest.startIndex, offsetBy: rest.hasPrefix("---\r\n") ? 5 : 4)
    while index < rest.endIndex {
      let lineEnd = rest[index...].firstIndex(of: "\n") ?? rest.endIndex
      let line = rest[index..<lineEnd].trimmingCharacters(in: .init(charactersIn: "\r"))
      let next = lineEnd < rest.endIndex ? rest.index(after: lineEnd) : rest.endIndex
      if line == "---" || line == "..." {
        return (Frontmatter(String(page[..<next])), String(page[next...]))
      }
      index = next
    }
    return (Frontmatter(), page)
  }

  /// A top-level scalar, without quotes.
  public func value(_ key: String) -> String? {
    for line in lines where line.hasPrefix(key + ":") {
      let raw = line.dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
      if raw.count >= 2, let first = raw.first, first == raw.last, first == "\"" || first == "'" {
        return String(raw.dropFirst().dropLast())
      }
      return raw.isEmpty ? nil : raw
    }
    return nil
  }

  /// Sets a top-level scalar, keeping every other line. Adds the block if there is none.
  public mutating func set(_ key: String, _ value: String) {
    let newline = text.contains("\r\n") ? "\r\n" : "\n"
    guard !text.isEmpty else {
      text = "---\(newline)\(key): \(value)\(newline)---\(newline)"
      return
    }
    var parts = text.components(separatedBy: newline)
    // parts[0] is the opening fence; the closing fence is the last non-empty part.
    guard let close = parts.lastIndex(where: { $0 == "---" || $0 == "..." }), close > 0 else { return }
    if let at = parts[1..<close].firstIndex(where: { $0.hasPrefix(key + ":") }) {
      parts[at] = "\(key): \(value)"
    } else {
      parts.insert("\(key): \(value)", at: close)
    }
    text = parts.joined(separator: newline)
  }

  private var lines: [String] {
    text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .init(charactersIn: "\r")) }
  }
}
