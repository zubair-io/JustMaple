// NotebookLibrary.swift: notebooks as plain folders of Markdown pages, read and written
// on disk with file coordination, so iCloud Drive, Files, Finder and Obsidian can
// change the same files (docs/notebook-files.md in Japanese Maple).
//
// The library is the file contract only: it knows nothing about a server or iCloud.
// Just Maple points it at its iCloud container's Documents folder.

import Foundation

public actor NotebookLibrary {
  public let root: URL
  private let files = FileManager.default

  public init(root: URL) {
    self.root = root
  }

  // MARK: Notebooks

  /// The notebooks: plain folders at the top of the root, without dot-folders.
  public func notebooks(includeArchived: Bool = false) throws -> [Notebook] {
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    let found = try coordinatedRead(root) { url in
      try files.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey])
    }
    var notebooks: [Notebook] = []
    for url in found where !url.lastPathComponent.hasPrefix(".") {
      let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
      guard values?.isDirectory == true else { continue }
      let meta = readMeta(url)
      let archived = meta["archivedAt"] is String
      if archived && !includeArchived { continue }
      let pages = (try? sheets(in: url, notebook: url.lastPathComponent)) ?? []
      let latest = pages.compactMap { try? $0.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
      notebooks.append(Notebook(name: url.lastPathComponent, url: url, archived: archived,
                                pages: pages.count, modified: latest ?? values?.contentModificationDate))
    }
    return notebooks.sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
  }

  /// Makes a notebook: its folder and one blank page.
  @discardableResult
  public func createNotebook(named raw: String) throws -> Notebook {
    let name = try Self.validName(raw)
    let existing = (try? files.contentsOfDirectory(atPath: root.path)) ?? []
    guard !existing.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else {
      throw NotebookError.exists(name)
    }
    let url = root.appendingPathComponent(name, isDirectory: true)
    try coordinatedWrite(url) { url in try files.createDirectory(at: url, withIntermediateDirectories: true) }
    let blank = try createPage(in: name)
    try updateMeta(url) { $0["blankPage"] = blank.pageID }
    return Notebook(name: name, url: url, archived: false, pages: 1, modified: Date())
  }

  /// Moves every notebook in the folder `other` into this library, for notebooks made
  /// before iCloud was on. A name already taken here gets a number, so nothing is merged
  /// or replaced. Returns the names they have now.
  @discardableResult
  public func takeNotebooks(from other: URL) throws -> [String] {
    guard files.fileExists(atPath: other.path) else { return [] }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    var taken: [String] = []
    for url in try files.contentsOfDirectory(at: other, includingPropertiesForKeys: [.isDirectoryKey]) {
      guard !url.lastPathComponent.hasPrefix("."),
            (try url.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true else { continue }
      let name = try freeName(for: url.lastPathComponent, in: root, suffix: "")
      try coordinatedMove(url, to: root.appendingPathComponent(name, isDirectory: true))
      taken.append(name)
    }
    return taken
  }

  // MARK: The stack

  /// The notebook's pages in stack order: those `pageOrder` lists, then the rest by
  /// folder (the notebook's top first) and age, and the blank page last.
  public func stack(of notebook: String) throws -> [NotebookPage] {
    let url = notebookURL(notebook)
    let pages = try sheets(in: url, notebook: notebook)
    let meta = readMeta(url)
    let listed = (meta["pageOrder"] as? [String]) ?? []
    let blank = meta["blankPage"] as? String
    let end = pages.first { $0.pageID != nil && $0.pageID == blank }
    let rest = pages.filter { $0 != end }
    var byID: [String: NotebookPage] = [:]
    for page in rest { if let id = page.pageID, byID[id] == nil { byID[id] = page } }
    var out: [NotebookPage] = []
    var seen = Set<String>()
    for id in listed { if let page = byID[id], seen.insert(id).inserted { out.append(page) } }
    let others = rest.filter { $0.pageID == nil || !seen.contains($0.pageID!) }.sorted {
      let a = ($0.folder.isEmpty ? 0 : 1, $0.folder, $0.created ?? "", $0.path)
      let b = ($1.folder.isEmpty ? 0 : 1, $1.folder, $1.created ?? "", $1.path)
      return a < b
    }
    return out + others + (end.map { [$0] } ?? [])
  }

  /// Keeps one blank page at the end of the stack: once the last page has content,
  /// a new blank page follows it (memo-pages design §6).
  public func ensureTrailingBlank(in notebook: String) throws {
    let url = notebookURL(notebook)
    let order = try stack(of: notebook)
    if let last = order.last {
      let text = try read(last).content
      guard !Self.isBlank(text) else { return }
      let meta = readMeta(url)
      let made = try createPage(in: notebook)
      try updateMeta(url) { meta2 in
        if let id = last.pageID, id == meta["blankPage"] as? String, var listed = meta2["pageOrder"] as? [String] {
          listed.removeAll { $0 == id }
          listed.append(id)
          meta2["pageOrder"] = listed
        }
        meta2["blankPage"] = made.pageID
      }
    } else {
      let made = try createPage(in: notebook)
      try updateMeta(url) { $0["blankPage"] = made.pageID }
    }
  }

  /// A page is blank when it has nothing under its frontmatter (no words, no ink).
  public static func isBlank(_ text: String) -> Bool {
    Frontmatter.split(text).body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  /// The first pages of a stack starting at `top`, drawn as the notebook's paper stack.
  public func previews(of notebook: String, top: String? = nil, count: Int = 4) throws -> [PagePreview] {
    let order = try stack(of: notebook)
    let start = top.flatMap { id in order.firstIndex { $0.pageID == id || $0.id == id } } ?? 0
    let pages = Array((order[start...] + order[..<start]).prefix(count))
    return pages.map { page in
      let head = (try? readHead(page.url)) ?? ""
      let (front, body) = Frontmatter.split(head)
      return PagePreview(page: page, paper: front.value("paper"), lines: PagePreview.lines(of: body))
    }
  }

  // MARK: Pages

  /// Makes a new memo page with its frontmatter, named `title` (a number is added on a clash).
  @discardableResult
  public func createPage(in notebook: String, folder: String = "", title: String = "Untitled") throws -> NotebookPage {
    let directory = folderURL(notebook: notebook, folder: folder)
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    let name = try freeName(for: Self.validTitle(title), in: directory, suffix: ".md")
    let url = directory.appendingPathComponent(name)
    let now = Self.timestamp()
    let id = UUID().uuidString.lowercased()
    let content = "---\nid: \(id)\ntype: memo\ncreated: \(now)\nmodified: \(now)\n---\n"
    try coordinatedWrite(url) { url in try Data(content.utf8).write(to: url, options: .withoutOverwriting) }
    return page(at: url, notebook: notebook, head: content)
  }

  /// Reads a page. A copy iCloud kept from another device's edit is saved beside it
  /// as its own page first, so no edit is ever dropped.
  public func read(_ page: NotebookPage) throws -> PageFile {
    try keepConflictingVersions(of: page)
    let data = try coordinatedRead(page.url) { url in try Data(contentsOf: url) }
    guard let text = String(data: data, encoding: .utf8) else { throw NotebookError.unreadable(page.title) }
    return PageFile(content: text)
  }

  /// The outcome of a save.
  public struct Saved: Sendable {
    /// What is on disk now.
    public let file: PageFile
    /// Where the version that changed elsewhere was kept, when the save went over one.
    public let keptCopy: NotebookPage?
  }

  /// Saves what the editor holds. `expected` is the version this writer last saw on disk;
  /// when the disk has moved on, that newer version is kept as a copy beside the page
  /// before the editor's text is written, so both survive.
  public func save(_ content: String, to page: NotebookPage, expected: String) throws -> Saved {
    let current = try? read(page)
    var keptCopy: NotebookPage?
    if let current, current.sha256 != expected, current.content != content {
      keptCopy = try keepCopy(of: current.content, beside: page)
    }
    var (frontmatter, body) = Frontmatter.split(content)
    let existing = current.map { Frontmatter.split($0.content).frontmatter }
    let id = frontmatter.value("id") ?? existing?.value("id") ?? page.pageID ?? UUID().uuidString.lowercased()
    let now = Self.timestamp()
    if frontmatter.value("id") == nil { frontmatter.set("id", id) }
    if frontmatter.value("type") == nil { frontmatter.set("type", existing?.value("type") ?? "memo") }
    if frontmatter.value("created") == nil { frontmatter.set("created", existing?.value("created") ?? now) }
    frontmatter.set("modified", now)
    let text = frontmatter.text + body
    try coordinatedWrite(page.url) { url in try Data(text.utf8).write(to: url, options: .atomic) }
    return Saved(file: PageFile(content: text), keptCopy: keptCopy)
  }

  /// Renames a page's file to its new title; `.maple.md` keeps its extension.
  public func rename(_ page: NotebookPage, to raw: String) throws -> NotebookPage {
    let title = try Self.validTitle(raw)
    guard title != page.title else { return page }
    let suffix = page.url.lastPathComponent.hasSuffix(".maple.md") ? ".maple.md" : ".md"
    let directory = page.url.deletingLastPathComponent()
    let target = directory.appendingPathComponent(title + suffix)
    let sameFile = target.path.lowercased() == page.url.path.lowercased()
    if !sameFile, files.fileExists(atPath: target.path) { throw NotebookError.exists(title) }
    try coordinatedMove(page.url, to: target)
    return self.page(at: target, notebook: page.notebook, head: (try? read(at: target)) ?? "")
  }

  /// Moves a page to the Trash (or deletes it where there is no Trash).
  public func trash(_ page: NotebookPage) throws {
    try coordinatedWrite(page.url, options: .forDeleting) { url in
      do { try files.trashItem(at: url, resultingItemURL: nil) } catch { try files.removeItem(at: url) }
    }
  }

  /// The page with this frontmatter id or path, as it is on disk now.
  public func refreshed(_ page: NotebookPage) throws -> NotebookPage? {
    let pages = try sheets(in: notebookURL(page.notebook), notebook: page.notebook)
    if let id = page.pageID, let found = pages.first(where: { $0.pageID == id }) { return found }
    return pages.first { $0.path == page.path }
  }

  // MARK: Images

  /// Saves a pasted image in `assets/` beside the page, named by its content hash
  /// (`asset-hash.ts`: six hex digits, two more on a clash). Returns its Markdown path.
  public func insertImage(_ bytes: Data, extension ext: String, beside page: NotebookPage) throws -> String {
    try insertAsset(bytes, extension: ext, in: page.url.deletingLastPathComponent())
  }

  /// Adds a file (an image, a recording's audio) to the `assets` folder of a folder in a
  /// notebook (`folder` is "" at the notebook's top); returns its path from that folder,
  /// `assets/<hash>.<ext>`. The same bytes twice are one file.
  public func insertAsset(_ bytes: Data, extension ext: String, notebook: String, folder: String) throws -> String {
    guard files.fileExists(atPath: notebookURL(notebook).path) else { throw NotebookError.notFound(notebook) }
    return try insertAsset(bytes, extension: ext, in: folderURL(notebook: notebook, folder: folder))
  }

  private func insertAsset(_ bytes: Data, extension ext: String, in directory: URL) throws -> String {
    let safeExtension = ext.lowercased().filter { $0.isLetter || $0.isNumber }
    guard !safeExtension.isEmpty else { throw NotebookError.invalidName(ext) }
    let assets = directory.appendingPathComponent("assets", isDirectory: true)
    try files.createDirectory(at: assets, withIntermediateDirectories: true)
    let digest = PageFile.digest(bytes)
    var length = 6
    while length <= digest.count {
      let name = String(digest.prefix(length)) + "." + safeExtension
      let url = assets.appendingPathComponent(name)
      if let existing = try? coordinatedRead(url, { try Data(contentsOf: $0) }) {
        if existing == bytes { return "assets/" + name }
        length += 2
        continue
      }
      try coordinatedWrite(url) { url in try bytes.write(to: url, options: .withoutOverwriting) }
      return "assets/" + name
    }
    throw NotebookError.exists("assets/" + digest)
  }

  // MARK: Search

  public struct Match: Sendable, Equatable {
    public let page: NotebookPage
    /// The words around the first place the query was found (or the page's opening).
    public let excerpt: String
  }

  /// Pages in every notebook with any of the query's words in their title, notebook name
  /// or text, best first (the most words found, then the newest). Transcripts of a
  /// page's recordings count as its text.
  public func search(_ query: String, limit: Int = 8) throws -> [Match] {
    let words = query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 1 }
    var found: [(match: Match, score: Int, date: String)] = []
    for notebook in try notebooks() {
      for page in try stack(of: notebook.name) {
        guard let text = try? read(page).content else { continue }
        let full = text + "\n" + transcripts(in: text, notebook: notebook.name)
        let lower = full.lowercased(), title = (page.title + " " + notebook.name).lowercased()
        if Self.isBlank(text) { continue }
        // Each word found counts; in the title or the notebook's name, twice.
        let score = words.reduce(0) { $0 + (title.contains($1) ? 2 : 0) + (lower.contains($1) ? 1 : 0) }
        guard words.isEmpty || score > 0 else { continue }
        let near = words.first { lower.contains($0) }
        found.append((Match(page: page, excerpt: Self.excerpt(of: full, near: near)), score, page.created ?? ""))
      }
    }
    return found.sorted { ($0.score, $0.date) > ($1.score, $1.date) }.prefix(limit).map(\.match)
  }

  /// A page's text for reading, with its recordings' transcripts after it.
  public func text(of page: NotebookPage) throws -> String {
    let content = try read(page).content
    let heard = transcripts(in: content, notebook: page.notebook)
    return heard.isEmpty ? content : content + "\n\nTranscripts:\n" + heard
  }

  private func transcripts(in text: String, notebook: String) -> String {
    let sources = text.components(separatedBy: "\"src\":\"").dropFirst().compactMap { $0.split(separator: "\"").first }
    return sources.compactMap { src -> String? in
      guard src.hasSuffix(".m4a") || src.hasSuffix(".webm"),
            let data = try? transcript(notebook: notebook, audio: String(src)),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
      return json["text"] as? String
    }.joined(separator: "\n")
  }

  static func excerpt(of text: String, near word: String?) -> String {
    let body = text.components(separatedBy: "\n---\n").count > 1 && text.hasPrefix("---")
      ? text.components(separatedBy: "\n---\n").dropFirst().joined(separator: "\n---\n") : text
    let flat = body.replacingOccurrences(of: "\n", with: " ")
    guard let word, let at = flat.lowercased().range(of: word) else { return String(flat.prefix(240)) }
    let start = flat.index(at.lowerBound, offsetBy: -80, limitedBy: flat.startIndex) ?? flat.startIndex
    let end = flat.index(at.upperBound, offsetBy: 160, limitedBy: flat.endIndex) ?? flat.endIndex
    return String(flat[start..<end])
  }

  // MARK: Transcripts

  /// A recording's transcript is kept beside its notebook, in `.maple/transcripts/<name>.json`
  /// (`<name>` = the audio's file name without its extension), as Japanese Maple's server
  /// keeps it: `{"text": …, "segments": [{"start", "end", "text"}]}`. A dot folder, so
  /// nothing lists it as a page.
  public func transcript(notebook: String, audio: String) throws -> Data? {
    let url = try transcriptURL(notebook: notebook, audio: audio)
    return try? coordinatedRead(url) { try Data(contentsOf: $0) }
  }

  public func saveTranscript(_ json: Data, notebook: String, audio: String) throws {
    let url = try transcriptURL(notebook: notebook, audio: audio)
    try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try coordinatedWrite(url) { url in try json.write(to: url, options: .atomic) }
  }

  /// The audio's file on disk, by its path from the root.
  public func url(at components: [String]) -> URL? {
    let clean = components.filter { !$0.isEmpty && $0 != "." }
    guard !clean.isEmpty, !clean.contains("..") else { return nil }
    let url = clean.reduce(root) { $0.appendingPathComponent($1) }
    return url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path) ? url : nil
  }

  private func transcriptURL(notebook: String, audio: String) throws -> URL {
    let name = (audio as NSString).lastPathComponent
    let stem = (name as NSString).deletingPathExtension
    guard !stem.isEmpty, !stem.hasPrefix("."), files.fileExists(atPath: notebookURL(notebook).path) else {
      throw NotebookError.notFound(audio)
    }
    return notebookURL(notebook).appendingPathComponent(".maple/transcripts", isDirectory: true)
      .appendingPathComponent(stem + ".json")
  }

  /// A file inside the notebook, by its path from the root (`Engineering/assets/3a7f2b.png`).
  public func file(at components: [String]) throws -> Data? {
    let clean = components.filter { !$0.isEmpty && $0 != "." }
    guard !clean.isEmpty, !clean.contains("..") else { return nil }
    let url = clean.reduce(root) { $0.appendingPathComponent($1) }
    guard url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path) else { return nil }
    return try? coordinatedRead(url) { try Data(contentsOf: $0) }
  }

  // MARK: Names

  /// A notebook name: 1 to 120 characters, no leading dot, no `/`, `\` or `:`.
  public static func validName(_ raw: String) throws -> String {
    let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard (1...120).contains(name.count), !name.hasPrefix("."),
          !name.contains(where: { "/\\:".contains($0) }) else { throw NotebookError.invalidName(raw) }
    return name
  }

  /// A page title: no `/` or `:`; empty is "Untitled".
  public static func validTitle(_ raw: String) throws -> String {
    let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if title.isEmpty { return "Untitled" }
    guard title.count <= 255, !title.hasPrefix("."), !title.contains(where: { "/:\\".contains($0) }) else {
      throw NotebookError.invalidName(raw)
    }
    return title
  }

  // MARK: Private

  private func notebookURL(_ name: String) -> URL { root.appendingPathComponent(name, isDirectory: true) }

  private func folderURL(notebook: String, folder: String) -> URL {
    folder.split(separator: "/").reduce(notebookURL(notebook)) { $0.appendingPathComponent(String($1), isDirectory: true) }
  }

  private static let otherKinds: Set<String> = ["chat", "maple", "whiteboard", "kanban", "json", "data", "table"]
  private static let audio: Set<String> = ["m4a", "mp3", "wav", "aac", "caf"]

  /// The notes in a notebook (subfolders included): not chats, boards, data or recordings.
  private func sheets(in notebook: URL, notebook name: String) throws -> [NotebookPage] {
    let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey]
    guard let walker = files.enumerator(at: notebook, includingPropertiesForKeys: keys) else { return [] }
    var pages: [NotebookPage] = []
    for case let url as URL in walker {
      let leaf = url.lastPathComponent
      let values = try? url.resourceValues(forKeys: Set(keys))
      if values?.isDirectory == true {
        if leaf.hasPrefix(".") || leaf == "assets" { walker.skipDescendants() }
        continue
      }
      // A file iCloud has not downloaded yet shows as `.Name.md.icloud`.
      var real = url
      if leaf.hasPrefix("."), leaf.hasSuffix(".icloud") {
        let name = String(leaf.dropFirst().dropLast(".icloud".count))
        real = url.deletingLastPathComponent().appendingPathComponent(name)
        try? files.startDownloadingUbiquitousItem(at: real)
      } else if leaf.hasPrefix(".") { continue }
      guard real.pathExtension.lowercased() == "md" else { continue }
      let inner = (real.deletingPathExtension().pathExtension).lowercased()
      if Self.audio.contains(inner) { continue }
      let head = (try? readHead(real)) ?? ""
      let kind = Frontmatter.split(head).frontmatter.value("type") ?? "memo"
      if Self.otherKinds.contains(kind) { continue }
      pages.append(page(at: real, notebook: name, head: head))
    }
    return pages
  }

  private func page(at url: URL, notebook: String, head: String) -> NotebookPage {
    let base = notebookURL(notebook).standardizedFileURL.path
    var path = url.standardizedFileURL.path
    if path.hasPrefix(base + "/") { path.removeFirst(base.count + 1) }
    var title = url.lastPathComponent
    for suffix in [".maple.md", ".md"] where title.hasSuffix(suffix) {
      title.removeLast(suffix.count)
      break
    }
    let front = Frontmatter.split(head).frontmatter
    return NotebookPage(notebook: notebook, path: path, url: url, title: title,
                        pageID: front.value("id"), created: front.value("created"))
  }

  /// The first 4 KB of a file: enough for its frontmatter.
  private func readHead(_ url: URL) throws -> String {
    try coordinatedRead(url) { url in
      let handle = try FileHandle(forReadingFrom: url)
      defer { try? handle.close() }
      let data = try handle.read(upToCount: 4096) ?? Data()
      return String(decoding: data, as: UTF8.self)
    }
  }

  private func read(at url: URL) throws -> String {
    try coordinatedRead(url) { String(decoding: try Data(contentsOf: $0), as: UTF8.self) }
  }

  private func freeName(for title: String, in directory: URL, suffix: String) throws -> String {
    var number = 1
    while true {
      let name = number == 1 ? title + suffix : "\(title) \(number)\(suffix)"
      if !files.fileExists(atPath: directory.appendingPathComponent(name).path) { return name }
      number += 1
    }
  }

  /// Keeps `content` as its own page beside `page`, with a new id, so two pages never share one.
  private func keepCopy(of content: String, beside page: NotebookPage) throws -> NotebookPage {
    var (frontmatter, body) = Frontmatter.split(content)
    let id = UUID().uuidString.lowercased()
    frontmatter.set("id", id)
    let text = frontmatter.text + body
    let directory = page.url.deletingLastPathComponent()
    let name = try freeName(for: page.title + " (changed elsewhere)", in: directory, suffix: ".md")
    let url = directory.appendingPathComponent(name)
    try coordinatedWrite(url) { url in try Data(text.utf8).write(to: url, options: .withoutOverwriting) }
    return self.page(at: url, notebook: page.notebook, head: text)
  }

  private func keepConflictingVersions(of page: NotebookPage) throws {
    for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: page.url) ?? [] {
      // A version that can't be read (not on this device yet) stays unresolved and is
      // tried again at the next read: resolving it would drop that edit.
      guard let data = try? Data(contentsOf: version.url), let text = String(data: data, encoding: .utf8) else { continue }
      _ = try keepCopy(of: text, beside: page)
      version.isResolved = true
      try? version.remove()
    }
  }

  private func readMeta(_ notebook: URL) -> [String: Any] {
    let url = notebook.appendingPathComponent(".maple/notebook.json")
    guard let data = try? coordinatedRead(url, { try Data(contentsOf: $0) }),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    return object
  }

  /// Changes `.maple/notebook.json`, keeping every key another app wrote.
  private func updateMeta(_ notebook: URL, _ change: (inout [String: Any]) -> Void) throws {
    let folder = notebook.appendingPathComponent(".maple", isDirectory: true)
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    var meta = readMeta(notebook)
    change(&meta)
    let data = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys])
    try coordinatedWrite(folder.appendingPathComponent("notebook.json")) { url in try data.write(to: url, options: .atomic) }
  }

  static func timestamp(_ date: Date = Date()) -> String {
    let format = ISO8601DateFormatter()
    format.formatOptions = [.withInternetDateTime]
    return format.string(from: date)
  }

  // MARK: Coordination

  private func coordinatedRead<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T {
    var failure: NSError?
    var result: Result<T, Error>?
    NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &failure) { url in
      result = Result { try body(url) }
    }
    if let failure { throw failure }
    guard let result else { throw NotebookError.notFound(url.lastPathComponent) }
    return try result.get()
  }

  private func coordinatedWrite(_ url: URL, options: NSFileCoordinator.WritingOptions = .forReplacing,
                                _ body: (URL) throws -> Void) throws {
    var failure: NSError?
    var result: Result<Void, Error> = .success(())
    NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: options, error: &failure) { url in
      result = Result { try body(url) }
    }
    if let failure { throw failure }
    try result.get()
  }

  private func coordinatedMove(_ from: URL, to: URL) throws {
    var failure: NSError?
    var result: Result<Void, Error> = .success(())
    let coordinator = NSFileCoordinator(filePresenter: nil)
    coordinator.coordinate(writingItemAt: from, options: .forMoving, writingItemAt: to, options: .forReplacing,
                           error: &failure) { source, target in
      result = Result {
        coordinator.item(at: source, willMoveTo: target)
        try files.moveItem(at: source, to: target)
        coordinator.item(at: source, didMoveTo: target)
      }
    }
    if let failure { throw failure }
    try result.get()
  }
}
