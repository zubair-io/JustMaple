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
  /// Notebooks made before iCloud was on that could not move into it, in words.
  public private(set) var leftBehind: String?

  public var selectedNotebook: String?
  /// Each notebook's paper stack, from the page it opens on.
  public private(set) var previews: [String: [PagePreview]] = [:]
  /// The screens open over the notebooks: the notebook whose page is shown.
  public var path: [String] = [] {
    didSet { if path.isEmpty && !oldValue.isEmpty { selectedPage = nil; chatShown = false } }
  }
  /// The Ask panel is open beside the page (Zubair 2026-12-15).
  public var chatShown = false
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
  /// own Documents when iCloud is off. Notebooks made while it was off move into iCloud
  /// the first time the app starts with it on.
  public static func iCloud(container: String) async -> NotebookStore {
    let local = URL.documentsDirectory.appendingPathComponent("Notebooks", isDirectory: true)
    let found = await Task.detached {
      FileManager.default.url(forUbiquityContainerIdentifier: container)?.appendingPathComponent("Documents", isDirectory: true)
    }.value
    guard let found else { return NotebookStore(root: local, ubiquitous: false) }
    let store = NotebookStore(root: found, ubiquitous: true)
    do { try await store.library.takeNotebooks(from: local) } catch {
      store.leftBehind = "Some notebooks are still only on this device: \(error.localizedDescription) Just Maple tries again the next time it opens."
    }
    return store
  }

  public func start() async {
    watcher?.start()
    await reloadNotebooks()
  }

  public func reloadNotebooks() async {
    do {
      let found = try await library.notebooks()
      var stacks: [String: [PagePreview]] = [:]
      for notebook in found {
        stacks[notebook.name] = (try? await library.previews(of: notebook.name, top: lastPage(in: notebook.name))) ?? []
      }
      notebooks = found
      previews = stacks
      problem = nil
    } catch { problem = error.localizedDescription }
    loaded = true
  }

  /// Opens a notebook straight onto a page: the one last open in it, or its first.
  public func open(notebook name: String) async {
    selectedNotebook = name
    UserDefaults.standard.set(name, forKey: Self.lastNotebookKey)
    await reloadPages()
    let remembered = lastPage(in: name).flatMap { id in pages.first { $0.pageID == id } }
    guard let page = remembered ?? pages.first else { return }
    selectedPage = page.id
    path = [name]
  }

  private func lastPage(in notebook: String) -> String? {
    UserDefaults.standard.string(forKey: "jm.lastPage." + notebook)
  }

  private func remember(_ page: NotebookPage) {
    guard let id = page.pageID else { return }
    UserDefaults.standard.set(id, forKey: "jm.lastPage." + page.notebook)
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
      await open(notebook: made.name)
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
      let at = pages.firstIndex { $0.id == page.id } ?? 0
      try await library.trash(page)
      await reloadPages()
      await reloadNotebooks()
      // Full screen, the page after it (or before, at the end) takes its place.
      if !path.isEmpty, selectedPage == nil, !pages.isEmpty {
        selectedPage = pages[min(at, pages.count - 1)].id
      }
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
        path = [found.notebook]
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
    remember(page)
    if let session, session.page.pageID != nil, session.page.pageID == page.pageID {
      session.follow(page)
      return
    }
    session = PageSession(page: page, store: self)
  }
}
