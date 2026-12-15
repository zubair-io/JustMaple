// PageSession.swift: one open page: what the editor was given, what is on disk, and the
// saves between them. Saves run one at a time, in order.

import Foundation
import NotebookKit
import Observation

@MainActor @Observable
public final class PageSession: Identifiable {
  public let id = UUID()
  public private(set) var page: NotebookPage
  /// Shown under the title: "Saved a copy: …", or a failure in words.
  public private(set) var status: String?
  @ObservationIgnored weak var store: NotebookStore?
  /// The version this session last read or wrote. A disk version that differs came
  /// from elsewhere.
  @ObservationIgnored private(set) var expected: String?
  @ObservationIgnored private var queue: Task<Void, Never>?
  /// Tells the editor about a new version from elsewhere: content and its SHA-256.
  @ObservationIgnored var onReload: ((PageFile) -> Void)?
  /// Tells the editor its place in the stack changed.
  @ObservationIgnored var onPlace: (() -> Void)?
  /// Asks the page to start recording at its cursor, as tapping Record does (Siri's
  /// "Record a note"). Set once the editor has loaded the page.
  @ObservationIgnored var onRecordNow: (() -> Void)? {
    didSet { if onRecordNow != nil, recordWhenReady { recordWhenReady = false; onRecordNow?() } }
  }
  @ObservationIgnored private var recordWhenReady = false

  /// The page's zoom in whole percent, and whether it is at Home: the side bar's Home.
  public internal(set) var zoomPercent = 100
  public internal(set) var atHome = true
  /// Takes the page back to Home. Set by the editor.
  @ObservationIgnored var onHome: (() -> Void)?
  /// Back to Home: the page fits the screen again.
  public func goHome() { onHome?() }

  /// Starts a recording on this page: now if its editor is ready, else once it is.
  func recordNow() {
    if let onRecordNow { onRecordNow() } else { recordWhenReady = true }
  }

  init(page: NotebookPage, store: NotebookStore) {
    self.page = page
    self.store = store
  }

  var library: NotebookLibrary? { store?.library }

  /// The page's folder as the editor addresses images: `jm:<notebook>/<folder>`.
  var folderAddress: String {
    page.folder.isEmpty ? "jm:" + page.notebook : "jm:" + page.notebook + "/" + page.folder
  }

  func open() async throws -> PageFile {
    guard let library else { throw CancellationError() }
    let file = try await library.read(page)
    expected = file.sha256
    return file
  }

  /// Queues a save of what the editor holds.
  func save(_ content: String) {
    let previous = queue
    queue = Task { @MainActor [weak self] in
      await previous?.value
      await self?.write(content)
    }
  }

  /// Waits for saves on their way.
  func settle() async { await queue?.value }

  private func write(_ content: String) async {
    guard let library, let expected else { return }
    do {
      let saved = try await library.save(content, to: page, expected: expected)
      self.expected = saved.file.sha256
      status = saved.keptCopy.map { "Changed elsewhere too: that version is kept as “\($0.title)”." }
        ?? (status?.hasPrefix("Changed elsewhere") == true ? status : nil)
      let wasLast = store?.pages.last?.id == page.id
      await store?.saved(page)
      if wasLast { onPlace?() }
    } catch {
      status = "Not saved: \(error.localizedDescription)"
    }
  }

  func rename(to title: String) async throws -> NotebookPage {
    await settle()
    guard let library else { throw CancellationError() }
    let renamed = try await library.rename(page, to: title)
    page = renamed
    await store?.renamed(renamed)
    return renamed
  }

  /// The page moved or was renamed (here or elsewhere): follow it.
  func follow(_ page: NotebookPage) {
    self.page = page
  }

  /// A file changed outside the app: when it is this page, the editor shows the new version.
  func externalChange() async {
    await settle()
    guard let library, let file = try? await library.read(page), file.sha256 != expected else { return }
    expected = file.sha256
    onReload?(file)
    onPlace?()
  }

  /// Where the page is in its stack, and its neighbours' titles and text (for the footer
  /// "2 of 5" and the page under an edge drag).
  func place() async -> (at: Int, of: Int, previous: (title: String, content: String)?, next: (title: String, content: String)?) {
    guard let store, let library else { return (1, 1, nil, nil) }
    let stack = store.pages
    guard let at = stack.firstIndex(where: { $0.id == page.id }) else { return (1, 1, nil, nil) }
    func neighbour(_ index: Int) async -> (title: String, content: String)? {
      guard stack.indices.contains(index) else { return nil }
      let other = stack[index]
      return (other.title, (try? await library.read(other).content) ?? "")
    }
    return (at + 1, stack.count, await neighbour(at - 1), await neighbour(at + 1))
  }
}
