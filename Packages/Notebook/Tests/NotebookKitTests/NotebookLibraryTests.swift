import Foundation
import Testing
@testable import NotebookKit

@Suite struct NotebookLibraryTests {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent("NotebookTests-" + UUID().uuidString)

  @Test func frontmatterKeepsOtherKeys() {
    let page = "---\nid: abc\ntags: [a, b]\ncssclass: wide\n---\n# Body\n"
    var (front, body) = Frontmatter.split(page)
    #expect(front.value("id") == "abc")
    #expect(body == "# Body\n")
    front.set("modified", "2026-12-12T00:00:00Z")
    front.set("id", "def")
    #expect(front.text == "---\nid: def\ntags: [a, b]\ncssclass: wide\nmodified: 2026-12-12T00:00:00Z\n---\n")
  }

  @Test func plainMarkdownHasNoFrontmatter() {
    let (front, body) = Frontmatter.split("Just words\n---\n")
    #expect(front.text.isEmpty)
    #expect(body == "Just words\n---\n")
  }

  @Test func newNotebookHasOneBlankPage() async throws {
    let library = NotebookLibrary(root: root)
    try await library.createNotebook(named: "Paris")
    let pages = try await library.stack(of: "Paris")
    #expect(pages.map(\.title) == ["Untitled"])
    #expect(pages[0].pageID != nil)
    let notebooks = try await library.notebooks()
    #expect(notebooks.map(\.name) == ["Paris"])
  }

  @Test func writingOnTheBlankPageAddsAnother() async throws {
    let library = NotebookLibrary(root: root)
    try await library.createNotebook(named: "Paris")
    let blank = try await library.stack(of: "Paris")[0]
    let file = try await library.read(blank)
    _ = try await library.save(file.content + "Louvre\n", to: blank, expected: file.sha256)
    try await library.ensureTrailingBlank(in: "Paris")
    let pages = try await library.stack(of: "Paris")
    #expect(pages.map(\.title) == ["Untitled", "Untitled 2"])
    // Saving again does not add a third.
    try await library.ensureTrailingBlank(in: "Paris")
    #expect(try await library.stack(of: "Paris").count == 2)
  }

  @Test func aChangeElsewhereIsKeptAsACopy() async throws {
    let library = NotebookLibrary(root: root)
    try await library.createNotebook(named: "Paris")
    let page = try await library.stack(of: "Paris")[0]
    let opened = try await library.read(page)
    // Obsidian writes the page.
    try (opened.content + "From Obsidian\n").write(to: page.url, atomically: true, encoding: .utf8)
    let saved = try await library.save(opened.content + "From the app\n", to: page, expected: opened.sha256)
    #expect(saved.keptCopy?.title == "Untitled (changed elsewhere)")
    #expect(saved.file.content.hasSuffix("From the app\n"))
    let copy = try await library.read(saved.keptCopy!)
    #expect(copy.content.hasSuffix("From Obsidian\n"))
    #expect(saved.keptCopy?.pageID != page.pageID)
  }

  @Test func renameMovesTheFileAndKeepsTheID() async throws {
    let library = NotebookLibrary(root: root)
    try await library.createNotebook(named: "Paris")
    let page = try await library.stack(of: "Paris")[0]
    let renamed = try await library.rename(page, to: "Itinerary")
    #expect(renamed.title == "Itinerary")
    #expect(renamed.pageID == page.pageID)
    #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Paris/Itinerary.md").path))
  }

  @Test func pagesFromOtherAppsAreListed() async throws {
    let library = NotebookLibrary(root: root)
    let folder = root.appendingPathComponent("Obsidian vault/Sub")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try "Plain note".write(to: root.appendingPathComponent("Obsidian vault/Note.md"), atomically: true, encoding: .utf8)
    try "Nested".write(to: folder.appendingPathComponent("Deep.md"), atomically: true, encoding: .utf8)
    try "---\ntype: chat\n---\n".write(to: root.appendingPathComponent("Obsidian vault/General.md"), atomically: true, encoding: .utf8)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("Obsidian vault/.obsidian"), withIntermediateDirectories: true)
    try "{}".write(to: root.appendingPathComponent("Obsidian vault/.obsidian/x.md"), atomically: true, encoding: .utf8)
    let pages = try await library.stack(of: "Obsidian vault")
    #expect(pages.map(\.path) == ["Note.md", "Sub/Deep.md"])
  }

  @Test func imagesAreNamedByTheirHash() async throws {
    let library = NotebookLibrary(root: root)
    try await library.createNotebook(named: "Paris")
    let page = try await library.stack(of: "Paris")[0]
    let path = try await library.insertImage(Data([1, 2, 3]), extension: "PNG", beside: page)
    #expect(path.hasPrefix("assets/") && path.hasSuffix(".png"))
    #expect(try await library.insertImage(Data([1, 2, 3]), extension: "png", beside: page) == path)
    let bytes = try await library.file(at: ["Paris"] + path.split(separator: "/").map(String.init))
    #expect(bytes == Data([1, 2, 3]))
    #expect(try await library.file(at: ["..", "etc"]) == nil)
  }

  @Test func notebooksMadeBeforeICloudMoveInAndNothingIsReplaced() async throws {
    let local = root.appendingPathComponent("local"), cloud = root.appendingPathComponent("cloud")
    let before = NotebookLibrary(root: local), after = NotebookLibrary(root: cloud)
    try await before.createNotebook(named: "Paris")
    try await before.createNotebook(named: "Notes")
    try await after.createNotebook(named: "Notes")
    let mine = try await before.stack(of: "Notes")[0]
    let file = try await before.read(mine)
    _ = try await before.save(file.content + "Written offline\n", to: mine, expected: file.sha256)

    #expect(try await after.takeNotebooks(from: local).sorted() == ["Notes 2", "Paris"])
    #expect(try await after.notebooks().map(\.name).sorted() == ["Notes", "Notes 2", "Paris"])
    #expect(try await before.notebooks().isEmpty)
    let moved = try await after.stack(of: "Notes 2")[0]
    #expect(try await after.read(moved).content.hasSuffix("Written offline\n"))
    #expect(try await after.takeNotebooks(from: local).isEmpty)
    #expect(try await after.takeNotebooks(from: root.appendingPathComponent("nowhere")).isEmpty)
  }
}
