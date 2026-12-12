// Models.swift: a notebook, a page and a page's bytes.

import CryptoKit
import Foundation

/// A plain folder at the top of the notebooks root (docs/notebook-files.md, "Notebooks").
public struct Notebook: Hashable, Identifiable, Sendable {
  public let name: String
  public let url: URL
  public var archived: Bool
  public var pages: Int
  public var modified: Date?
  public var id: String { name }
}

/// A note in a notebook's stack: a `.md` file whose `type` is memo or todo (or none).
public struct NotebookPage: Hashable, Identifiable, Sendable {
  public let notebook: String
  /// The path inside the notebook, with `/` between folders: `Meetings/Monday.md`.
  public let path: String
  public let url: URL
  public let title: String
  /// The frontmatter `id`, once the page has been saved by an app.
  public let pageID: String?
  public let created: String?
  public var id: String { notebook + "/" + path }

  /// The page's folder inside the notebook ("" at the top).
  public var folder: String {
    let parts = path.split(separator: "/")
    return parts.dropLast().joined(separator: "/")
  }
}

/// A page's bytes as read from disk, and their SHA-256 (lowercase hex).
public struct PageFile: Hashable, Sendable {
  public let content: String
  public let sha256: String

  public init(content: String) {
    self.content = content
    sha256 = PageFile.digest(content)
  }

  public static func digest(_ content: String) -> String { digest(Data(content.utf8)) }

  public static func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}

public enum NotebookError: LocalizedError, Equatable {
  case invalidName(String)
  case exists(String)
  case notFound(String)
  case unreadable(String)

  public var errorDescription: String? {
    switch self {
    case .invalidName(let name): "“\(name)” can’t be used as a name. Leave out / \\ : and a leading dot."
    case .exists(let name): "There is already something called \(name) here."
    case .notFound(let name): "\(name) is no longer there."
    case .unreadable(let name): "\(name) couldn’t be read as text."
    }
  }
}
