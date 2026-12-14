import AVFoundation
import Foundation
import NotebookRecording
import Testing
@testable import NotebookUI

/// The on-device transcript. Needs Apple's speech model, so it runs only when asked:
/// JM_TEST_SPEECH=<path to a spoken .m4a>, with JM_TEST_SPEECH_WORDS a word it says.
struct PageTranscriberTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["JM_TEST_SPEECH"] != nil))
  func aSpokenRecordingBecomesText() async throws {
    let env = ProcessInfo.processInfo.environment
    let file = URL(fileURLWithPath: try #require(env["JM_TEST_SPEECH"]))
    let found = try #require(try await PageTranscriber.transcribe(file))
    #expect(found.text.lowercased().contains(env["JM_TEST_SPEECH_WORDS"]?.lowercased() ?? ""), "heard: \(found.text)")
    #expect(!found.segments.isEmpty)
    #expect(found.segments.allSatisfy { $0.end >= $0.start })
  }

  /// The recorder's own file (AAC in fragmented MP4, joined from 2 s pieces) reads too.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["JM_TEST_SPEECH"] != nil))
  func theRecordersOwnFileBecomesText() async throws {
    let env = ProcessInfo.processInfo.environment
    let spoken = try AVAudioFile(forReading: URL(fileURLWithPath: try #require(env["JM_TEST_SPEECH"])))
    let format = spoken.processingFormat
    let pieces = Pieces()
    let writer = try PageAudioWriter(format: format) { pieces.add($0) }
    while spoken.framePosition < spoken.length {
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
      try spoken.read(into: buffer)
      if buffer.frameLength == 0 { break }
      try writer.append(buffer)
    }
    try await writer.finish()
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
    defer { try? FileManager.default.removeItem(at: file) }
    try pieces.joined.write(to: file)
    let found = try #require(try await PageTranscriber.transcribe(file))
    #expect(found.text.lowercased().contains(env["JM_TEST_SPEECH_WORDS"]?.lowercased() ?? ""), "heard: \(found.text)")
  }
}

private final class Pieces: @unchecked Sendable {
  private let lock = NSLock()
  private var data = Data()
  func add(_ piece: Data) { lock.withLock { data.append(piece) } }
  var joined: Data { lock.withLock { data } }
}
