import AVFoundation
import Foundation
import Testing
@testable import NotebookRecording

/// The page recorder's audio: AAC in fragmented MP4, handed over a segment at a time
/// (memo-pages design §3.4: 2 s chunks, so a crash loses at most one). The server joins
/// the chunks in order; the result must play as one file.
struct PageAudioWriterTests {
  private func tone(seconds: Double, format: AVAudioFormat) -> [AVAudioPCMBuffer] {
    let frames: AVAudioFrameCount = 4410
    var buffers: [AVAudioPCMBuffer] = []
    var phase = 0.0
    for _ in 0..<Int(seconds * format.sampleRate / Double(frames)) {
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
      buffer.frameLength = frames
      let samples = buffer.floatChannelData![0]
      for i in 0..<Int(frames) {
        samples[i] = Float(sin(phase)) * 0.3
        phase += 2 * .pi * 440 / format.sampleRate
      }
      buffers.append(buffer)
    }
    return buffers
  }

  @Test func segmentsJoinIntoOnePlayableFile() async throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    let chunks = ChunkBox()
    let writer = try PageAudioWriter(format: format, segmentSeconds: 1) { chunks.add($0) }
    for buffer in tone(seconds: 3.5, format: format) { try writer.append(buffer) }
    try await writer.finish()
    #expect(chunks.all.count >= 3, "one segment a second, after the header")
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
    defer { try? FileManager.default.removeItem(at: file) }
    try chunks.all.reduce(Data(), +).write(to: file)
    let duration = try await AVURLAsset(url: file).load(.duration).seconds
    #expect(abs(duration - 3.5) < 0.3, "joined audio lasts \(duration) s")
  }

  /// Issue #97: the app is stopped in the middle of a recording (no `finish`). What the
  /// journal on the device already holds plays, and is short by under one 2 s segment.
  @Test func aRecordingStoppedWithNoFinishLosesAtMostOneSegment() async throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("rec-" + UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let journal = try RecordingJournal.create(
      .init(id: RecordingJournal.newID(), owner: "me", folder: "notebooks:Notes", title: "Recording",
            startedAt: Date(), chunkSeconds: PageAudioWriter.segmentSeconds), in: root)
    #expect(PageAudioWriter.segmentSeconds == 2)
    let writer = try PageAudioWriter(format: format) { try? journal.append($0) }
    for buffer in tone(seconds: 9.5, format: format) { try writer.append(buffer) }
    // Segments are handed over on the writer's own queue: give the last whole one a moment.
    for _ in 0..<100 where journal.count < 4 { try await Task.sleep(for: .milliseconds(20)) }
    // The app stops here. A new launch reads the journal from storage.
    let found = try #require(RecordingJournal.all(in: root).first)
    #expect(found.count >= 4, "four whole 2 s segments of 9.5 s are on the device")
    let file = root.appendingPathComponent("joined.m4a")
    try found.audio().write(to: file)
    let duration = try await AVURLAsset(url: file).load(.duration).seconds
    #expect(duration > 7.4 && duration <= 9.6, "the journal plays \(duration) s of 9.5 s")
    #expect(abs(found.duration - duration) < 0.5, "the journal's own count of its length is right")
    _ = writer
  }

  @Test func theFirstChunkCarriesTheHeader() async throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    let chunks = ChunkBox()
    let writer = try PageAudioWriter(format: format, segmentSeconds: 30) { chunks.add($0) }
    for buffer in tone(seconds: 1, format: format) { try writer.append(buffer) }
    try await writer.finish()
    let first = try #require(chunks.all.first)
    #expect(String(decoding: first.prefix(8).suffix(4), as: UTF8.self) == "ftyp")
  }
}

final class ChunkBox: @unchecked Sendable {
  private let lock = NSLock()
  private var chunks: [Data] = []
  func add(_ data: Data) { lock.withLock { chunks.append(data) } }
  var all: [Data] { lock.withLock { chunks } }
}
