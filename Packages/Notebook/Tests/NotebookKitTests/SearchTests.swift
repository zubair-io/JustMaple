import Foundation
import Testing
@testable import NotebookKit

/// Chat finds notes by searching every notebook, transcripts included.
struct SearchTests {
  @Test func findsPagesByTheirWordsAndTheirRecordingsTranscripts() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = NotebookLibrary(root: root)
    _ = try await library.createNotebook(named: "Paris")
    _ = try await library.createNotebook(named: "Work")
    let hotel = try await library.createPage(in: "Paris", title: "Hotel")
    _ = try await library.save("---\ntitle: Hotel\n---\nBooked three nights near the river.\n", to: hotel, expected: try await library.read(hotel).sha256)
    let standup = try await library.createPage(in: "Work", title: "Standup")
    let audio = try await library.insertAsset(Data("x".utf8), extension: "m4a", notebook: "Work", folder: "")
    _ = try await library.save("```maple:recording\n{\"src\":\"\(audio)\",\"duration\":3}\n```\n", to: standup,
                               expected: try await library.read(standup).sha256)
    try await library.saveTranscript(Data(#"{"text":"The umbrella order ships Friday","segments":[]}"#.utf8), notebook: "Work", audio: audio)

    #expect(try await library.search("river nights").map(\.page.title) == ["Hotel"])
    let heard = try await library.search("umbrella")
    #expect(heard.map(\.page.title) == ["Standup"])
    #expect(heard.first?.excerpt.contains("umbrella") == true)
    #expect(try await library.text(of: standup).contains("ships Friday"))
    #expect(try await library.search("nothing-like-this").isEmpty)
  }
}
