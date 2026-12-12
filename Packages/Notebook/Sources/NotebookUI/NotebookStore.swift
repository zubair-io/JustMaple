// NotebookStore.swift: what the notebook screens show, read from a NotebookLibrary,
// kept up to date as files change outside the app.

import Foundation
import NotebookKit
import Observation

@MainActor @Observable
public final class NotebookStore {
  public let library: NotebookLibrary
  /// Where the notebooks are, in words: "iCloud Drive" or "On this device".
  public let placeName: String
  public private(set) var notebooks: [Notebook] = []
  public private(set) var pages: [NotebookPage] = []
  public private(set) var loaded = false
  /// The last thing that went wrong, in words; cleared by the next success.
  public var problem: String?

  public var selectedNotebook: String? {
    didSet {
      guard selectedNotebook != oldValue else { return }
      pages = []
      selectedPage = nil
      Task { await reloadPages() }
    }
  }
  public var selectedPage: NotebookPage.ID? {
    didSet { if selectedPage != oldValue { openSelected() } }
  }
  /// The page open in the editor. It survives a rename, so the editor is not rebuilt.
  public private(set) var session: PageSession?

  @ObservationIgnored private var watcher: NotebookWatcher?
  /// Bumped when files change outside the app; open pages compare and reload.
  public private(set) var generation = 0

  public init(root: URL, ubiquitous: Bool) {
    library = NotebookLibrary(root: root)
    placeName = ubiquitous ? "iCloud Drive" : "On this device"
    watcher = NotebookWatcher(root: root, ubiquitous: ubiquitous) { [weak self] in
      Task { await self?.filesChanged() }
    }
  }

  /// Just Maple's notebooks root: Documents in the app's iCloud container, or the app's
  /// own Documents when iCloud is off (they stay on the device until it is on).
  public static func iCloud(container: String) async -> NotebookStore {
    let found = await Task.detached {
      FileManager.default.url(forUbiquityContainerIdentifier: container)?.appendingPathComponent("Documents", isDirectory: true)
    }.value
    if let found { return NotebookStore(root: found, ubiquitous: true) }
    let local = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Notebooks", isDirectory: true)
    return NotebookStore(root: local, ubiquitous: false)
  }

  public func start() async {
    watcher?.start()
    await reloadNotebooks()
    if selectedNotebook == nil { selectedNotebook = notebooks.first?.name }
  }

  public func reloadNotebooks() async {
    do {
      notebooks = try await library.notebooks()
      problem = nil
    } catch { problem = error.localizedDescription }
    loaded = true
  }

  public func reloadPages() async {
    guard let name = selectedNotebook else { pages = []; return }
    do {
      try await library.ensureTrailingBlank(in: name)
      let found = try await library.stack(of: name)
      guard name == selectedNotebook else { return }
      pages = found
      problem = nil
    } catch { problem = error.localizedDescription }
  }

  private func filesChanged() async {
    generation += 1
    await reloadNotebooks()
    await reloadPages()
    if let session {
      // The open page may have been renamed or deleted elsewhere.
      if let now = try? await library.refreshed(session.page) {
        session.follow(now)
        if selectedPage != now.id { selectedPage = now.id }
      }
      await session.externalChange()
    }
  }

  // MARK: Actions

  public func createNotebook(named name: String) async {
    do {
      let made = try await library.createNotebook(named: name)
      await reloadNotebooks()
      selectedNotebook = made.name
    } catch { problem = error.localizedDescription }
  }

  /// Opens the notebook's blank page, the place to start writing.
  public func newPage() async {
    guard let name = selectedNotebook else { return }
    await reloadPages()
    if let last = pages.last, (try? await library.read(last)).map({ NotebookLibrary.isBlank($0.content) }) == true {
      selectedPage = last.id
      return
    }
    do {
      let made = try await library.createPage(in: name)
      await reloadPages()
      selectedPage = made.id
    } catch { problem = error.localizedDescription }
  }

  public func trash(_ page: NotebookPage) async {
    do {
      if selectedPage == page.id { selectedPage = nil }
      try await library.trash(page)
      await reloadPages()
      await reloadNotebooks()
    } catch { problem = error.localizedDescription }
  }

  /// Turns to the next (+1) or previous (−1) page of the stack.
  func turn(from page: NotebookPage, by direction: Int) async {
    await reloadPages()
    guard let at = pages.firstIndex(where: { $0.id == page.id || ($0.pageID != nil && $0.pageID == page.pageID) }),
          pages.indices.contains(at + direction) else { return }
    selectedPage = pages[at + direction].id
  }

  /// After a save: the page list follows, and the blank page is kept at the end.
  func saved(_ page: NotebookPage) async {
    await reloadPages()
    await reloadNotebooks()
  }

  func renamed(_ page: NotebookPage) async {
    await reloadPages()
    selectedPage = page.id
  }

  /// Opens the page whose id starts with `prefix` (a `[[a1b2c3|Title]]` link).
  func openLink(_ prefix: String) async -> Bool {
    for notebook in notebooks {
      guard let stack = try? await library.stack(of: notebook.name),
            let found = stack.first(where: { $0.pageID?.hasPrefix(prefix.lowercased()) == true }) else { continue }
      if selectedNotebook != found.notebook {
        selectedNotebook = found.notebook
        await reloadPages()
      }
      selectedPage = found.id
      return true
    }
    return false
  }

  private func openSelected() {
    guard let id = selectedPage, let page = pages.first(where: { $0.id == id }) else {
      session = nil
      return
    }
    // A rename keeps the same page (same id in its frontmatter): keep its editor.
    if let session, session.page.pageID != nil, session.page.pageID == page.pageID {
      session.follow(page)
      return
    }
    session = PageSession(page: page, store: self)
  }
}
