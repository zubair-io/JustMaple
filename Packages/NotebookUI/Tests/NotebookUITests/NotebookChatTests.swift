import Foundation
import NotebookKit
import Testing
@testable import NotebookUI

/// Chat over notes with Apple's on-device model. Needs Apple Intelligence on the Mac
/// running the tests, so it runs only when asked: JM_TEST_CHAT=1.
@MainActor
struct NotebookChatTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["JM_TEST_CHAT"] != nil))
  func answersFromTheNotes() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = NotebookLibrary(root: root)
    _ = try await library.createNotebook(named: "Paris")
    let page = try await library.createPage(in: "Paris", title: "Hotel")
    _ = try await library.save("---\ntitle: Hotel\n---\nWe stay at Hôtel des Grands Boulevards, check-in 3 pm on 12 March, room 41.\n",
                               to: page, expected: try await library.read(page).sha256)
    let chat = NotebookChat(library: library)
    if let why = NotebookChat.unavailable { Issue.record("model unavailable: \(why)"); return }
    await chat.ask("What room is our Paris hotel room?")
    let answer = chat.messages.last?.text ?? ""
    #expect(answer.contains("41"), "answered: \(answer)")
  }
}
