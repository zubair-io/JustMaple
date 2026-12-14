// PageAudioWriter.swift — turns microphone buffers into AAC in fragmented MP4,
// handed over a segment at a time (memo-pages engineering design §3.4).
//
// 1. The first chunk is the file's header (ftyp and moov); each later chunk is one
//    segment of `segmentSeconds` of audio (moof and mdat).
// 2. Each chunk is handed to `onChunk` as soon as it is written, so it can be saved on
//    the device and uploaded at once: a crash loses at most one segment (2 s).
// 3. The chunks joined in order are one playable .m4a, which is what the server's
//    commit does. Safari's own recorder makes the same kind of file on the web.

import AVFoundation
import CoreMedia
import Foundation
import UniformTypeIdentifiers

public final class PageAudioWriter: NSObject, AVAssetWriterDelegate, @unchecked Sendable {
  private let writer: AVAssetWriter
  private let input: AVAssetWriterInput
  private let format: AVAudioFormat
  private let onChunk: @Sendable (Data) -> Void
  private var frames: Int64 = 0
  private var started = false
  private var header: Data?

  /// Seconds in a chunk. Short, because the chunk being recorded is all that a stop of
  /// the app can lose (issue #97); each one is on the phone's storage as soon as it ends.
  public static let segmentSeconds: Double = 2

  public init(format: AVAudioFormat, segmentSeconds: Double = PageAudioWriter.segmentSeconds,
              onChunk: @escaping @Sendable (Data) -> Void) throws {
    self.format = format
    self.onChunk = onChunk
    writer = AVAssetWriter(contentType: UTType(AVFileType.mp4.rawValue)!)
    writer.outputFileTypeProfile = .mpeg4AppleHLS
    writer.preferredOutputSegmentInterval = CMTime(seconds: segmentSeconds, preferredTimescale: 600)
    writer.initialSegmentStartTime = .zero
    input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVSampleRateKey: format.sampleRate,
      AVNumberOfChannelsKey: min(2, Int(format.channelCount)),
      AVEncoderBitRateKey: 64_000 * min(2, Int(format.channelCount)),
    ])
    input.expectsMediaDataInRealTime = true
    super.init()
    writer.delegate = self
    guard writer.canAdd(input) else { throw PageAudioError.cannotWrite }
    writer.add(input)
  }

  /// Seconds of audio appended so far.
  public var seconds: Double { Double(frames) / format.sampleRate }

  /// Appends one buffer from the microphone (in `format`).
  public func append(_ buffer: AVAudioPCMBuffer) throws {
    if !started {
      guard writer.startWriting() else { throw writer.error ?? PageAudioError.cannotWrite }
      writer.startSession(atSourceTime: .zero)
      started = true
    }
    let sample = try Self.sampleBuffer(buffer, at: frames)
    frames += Int64(buffer.frameLength)
    // In real time the encoder keeps up; a buffer it cannot take now is dropped, not queued.
    if input.isReadyForMoreMediaData, !input.append(sample) {
      throw writer.error ?? PageAudioError.cannotWrite
    }
  }

  /// Writes what is left; the last segment reaches `onChunk` before this returns.
  public func finish() async throws {
    guard started else { return }
    // A writer that already failed cannot be finished: asking it to ends the app.
    guard writer.status == .writing else { throw writer.error ?? PageAudioError.cannotWrite }
    input.markAsFinished()
    await writer.finishWriting()
    if writer.status == .failed { throw writer.error ?? PageAudioError.cannotWrite }
  }

  public func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData segmentData: Data,
                          segmentType: AVAssetSegmentType) {
    switch segmentType {
    case .initialization:
      // Kept and sent with the first segment, so chunk 0 alone is a playable file.
      header = segmentData
    case .separable:
      if let first = header {
        header = nil
        onChunk(first + segmentData)
      } else {
        onChunk(segmentData)
      }
    @unknown default:
      onChunk(segmentData)
    }
  }

  private static func sampleBuffer(_ buffer: AVAudioPCMBuffer, at frame: Int64) throws -> CMSampleBuffer {
    let format = buffer.format
    var description: CMAudioFormatDescription?
    var asbd = format.streamDescription.pointee
    guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil,
                                         magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                         formatDescriptionOut: &description) == noErr, let description else {
      throw PageAudioError.cannotWrite
    }
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(format.sampleRate)),
                                    presentationTimeStamp: CMTime(value: frame, timescale: CMTimeScale(format.sampleRate)),
                                    decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    guard CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil,
                               refcon: nil, formatDescription: description, sampleCount: CMItemCount(buffer.frameLength),
                               sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0,
                               sampleSizeArray: nil, sampleBufferOut: &sample) == noErr, let sample else {
      throw PageAudioError.cannotWrite
    }
    guard CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil,
                                                         blockBufferMemoryAllocator: nil, flags: 0,
                                                         bufferList: buffer.audioBufferList) == noErr else {
      throw PageAudioError.cannotWrite
    }
    return sample
  }
}

public enum PageAudioError: LocalizedError {
  case cannotWrite
  public var errorDescription: String? { "The recording's audio could not be written." }
}
