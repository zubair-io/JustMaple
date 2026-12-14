// NotebookActions.swift: what Siri, Shortcuts and Spotlight can ask of Just Maple. The
// app's intents (apple/Just Maple/Intents.swift) call these; each does what the same
// taps on the screen do.

import Foundation
import NotebookKit

extension NotebookStore {
  /// The store the app is showing, once it has made it. Intents wait for it.
  public private(set) static var current: NotebookStore?

  public func becomeCurrent() { Self.current = self }

  /// The store, once the app has started (an intent can run before the first screen).
  public static func ready() async throws -> NotebookStore {
    for _ in 0..<100 {
      if let current { return current }
      try await Task.sleep(for: .milliseconds(100))
    }
    throw NotebookError.notFound("Just Maple's notebooks")
  }

  /// The notebook an action goes to when none is named: the one open, else the one last
  /// opened, else the first; with none at all, a new "Notes".
  public func defaultNotebook() async throws -> String {
    if !loaded { await start() }
    if let open = selectedNotebook, notebooks.contains(where: { $0.name == open }) { return open }
    if let last = UserDefaults.standard.string(forKey: Self.lastNotebookKey),
       notebooks.contains(where: { $0.name == last }) { return last }
    if let first = notebooks.first { return first.name }
    let made = try await library.createNotebook(named: "Notes")
    await reloadNotebooks()
    return made.name
  }

  static let lastNotebookKey = "jm.lastNotebook"

  /// Opens a notebook at its blank page, ready to write (Siri: "New note").
  public func newNote(in notebook: String? = nil) async throws {
    let name = try await resolve(notebook)
    await open(notebook: name)
    await newPage()
    path = [name]
  }

  /// Opens a new page and starts recording on it, as tapping Record there does.
  public func recordNote(in notebook: String? = nil) async throws {
    guard !PageRecorder.shared.busy else { throw PageRecorder.RecorderError.busy }
    try await newNote(in: notebook)
    guard let session else { throw NotebookError.notFound("the new page") }
    session.recordNow()
  }

  /// The Ask conversation: one for the app, so it is still there when Ask opens again.
  public var chat: NotebookChat {
    if let made = Self.chats[ObjectIdentifier(self)] { return made }
    let made = NotebookChat(library: library) { [weak self] in self?.session?.page }
    Self.chats[ObjectIdentifier(self)] = made
    return made
  }
  private static var chats: [ObjectIdentifier: NotebookChat] = [:]

  /// Opens a page found by search or Spotlight.
  public func show(notebook: String, page relative: String) async {
    await open(notebook: notebook)
    if let page = pages.first(where: { $0.id == relative || $0.path == relative || $0.pageID == relative }) {
      selectedPage = page.id
    }
    path = [notebook]
  }

  private func resolve(_ notebook: String?) async throws -> String {
    if !loaded { await start() }
    guard let notebook else { return try await defaultNotebook() }
    guard notebooks.contains(where: { $0.name == notebook }) else { throw NotebookError.notFound(notebook) }
    return notebook
  }
}
