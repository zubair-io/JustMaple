// EditorLicenses.swift: the licences of what ships inside the page editor (its
// JavaScript packages and the Lato fonts), for an app's About screen.

import Foundation

public enum EditorLicenses {
  /// One text per licence notice, in the order the bundle lists them.
  public static func all() -> [String] {
    ["licenses", "Lato-LICENSE"].flatMap { name -> [String] in
      guard let url = Bundle.module.url(forResource: name, withExtension: "txt", subdirectory: "NotebookEditor"),
            let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
      return text.components(separatedBy: String(repeating: "-", count: 80))
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    }
  }
}
