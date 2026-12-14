import AVFoundation
import Foundation
import NotebookKit
import NotebookRecording
import Testing
@testable import NotebookUI

/// Just Maple's recorder keeps Japanese Maple's promise (issue #97): what reached the
/// device's storage is never lost, even when the app stops mid-recording.
@MainActor
struct PageRecorderTests {
  private func tone(seconds: Double, format: AVAudioFormat) -> [AVAudioPCMBuffer] {
    let frames: AVAudioFrameCount = 4410
    var phase = 0.0
    return (0..<Int(seconds * format.sampleRate / Double(frames))).map { _ in
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
      buffer.frameLength = frames
      for i in 0..<Int(frames) {
        buffer.floatChannelData![0][i] = Float(sin(phase)) * 0.3
        phase += 2 * .pi * 440 / format.sampleRate
      }
      return buffer
    }
  }

  private func temp(_ name: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(name + "-" + UUID().uuidString, isDirectory: true)
  }

  /// The app stops in the middle of a recording (no Stop). The next launch finds the
  /// journal and writes its audio into the page's folder in the notebook.
  @Test func aCutOffRecordingIsSavedIntoItsNotebookAtTheNextLaunch() async throws {
    let notes = temp("notes"), journals = temp("journals")
    defer { try? FileManager.default.removeItem(at: notes); try? FileManager.default.removeItem(at: journals) }
    let library = NotebookLibrary(root: notes)
    _ = try await library.createNotebook(named: "Paris")
    let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    let journal = try RecordingJournal.create(
      .init(id: RecordingJournal.newID(), owner: "", folder: PageRecorder.place(notebook: "Paris", folder: ""),
            title: "Recording", startedAt: Date(), chunkSeconds: PageAudioWriter.segmentSeconds), in: journals)
    let writer = try PageAudioWriter(format: format) { try? journal.append($0) }
    for buffer in tone(seconds: 7, format: format) { try writer.append(buffer) }
    for _ in 0..<100 where journal.count < 3 { try await Task.sleep(for: .milliseconds(20)) }
    _ = writer  // the app stops here: no finish, no stop.

    let defaults = UserDefaults(suiteName: UUID().uuidString)!
    let recorder = PageRecorder(root: journals, defaults: defaults)
    recorder.resume(library: library)
    var done: PageRecorder.Finished?
    for _ in 0..<200 where done == nil {
      try await Task.sleep(for: .milliseconds(25))
      done = recorder.known(journal.id)
    }
    let saved = try #require(done)
    #expect(saved.src.hasPrefix("assets/") && saved.src.hasSuffix(".m4a"))
    let file = notes.appendingPathComponent("Paris").appendingPathComponent(saved.src)
    let duration = try await AVURLAsset(url: file).load(.duration).seconds
    #expect(duration > 5, "the notebook has \(duration) s of the 7 s recorded")
    // The pieces stay on the device until a page names the audio.
    #expect(RecordingJournal.all(in: journals).first?.hasAudio == true)
    recorder.settled(journal.id)
    #expect(RecordingJournal.all(in: journals).first?.hasAudio == false)
  }

  @Test func aPlaceSplitsBackIntoNotebookAndFolder() {
    #expect(PageRecorder.split(PageRecorder.place(notebook: "Paris", folder: "")) == ("Paris", ""))
    #expect(PageRecorder.split(PageRecorder.place(notebook: "Paris", folder: "Days/Monday")) == ("Paris", "Days/Monday"))
  }
}
