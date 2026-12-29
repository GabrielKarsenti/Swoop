import AVFoundation
import AppKit
import Policy
import Vision

/// Turns pictures and sound of a post into words, on this Mac.
enum PostReader {
  /// Reads pictures one after the other, while the next ones still come in.
  actor Eyes {
    private var pages = [(at: Double, large: [String], small: [String])]()
    private var known = Set<Data>()
    /// Text in a video under this share of its longer side is part of something it shows.
    private static let tiny = 0.018
    func read(_ picture: PostPage.Picture, isVideo: Bool) {
      autoreleasepool {
        guard known.insert(picture.jpg).inserted, let image = NSBitmapImageRep(data: picture.jpg)?.cgImage else { return }
        let ask = VNRecognizeTextRequest()
        ask.recognitionLevel = .accurate
        ask.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: image).perform([ask])
        let size = Double(image.height) / Double(max(image.width, image.height))
        var page = (at: picture.at, large: [String](), small: [String]())
        for line in ask.results ?? [] {
          guard let best = line.topCandidates(1).first, best.confidence > 0.3 else { continue }
          if isVideo, line.boundingBox.height * size < Self.tiny { page.small.append(best.string) } else { page.large.append(best.string) }
        }
        pages.append(page)
      }
    }
    var screen: (large: [[String]], small: [[String]]) {
      let all = pages.sorted { $0.at < $1.at }
      return (all.map(\.large), all.map(\.small))
    }
  }
  static let rate = 48_000.0
  private static let folder = Worker.root.appendingPathComponent("shared-sound", isDirectory: true)
  /// Sound that a crash left behind.
  static func clear() { try? FileManager.default.removeItem(at: folder) }

  /// The longest track that can be read. The file is only there while it is being read.
  static func samples(of tracks: [Data]) async -> [Float] {
    let manager = FileManager.default
    try? manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    defer { clear() }
    var best = [Float]()
    for track in tracks {
      let file = folder.appendingPathComponent(UUID().uuidString + ".mp4")
      defer { try? manager.removeItem(at: file) }
      guard manager.createFile(atPath: file.path, contents: track, attributes: [.posixPermissions: 0o600]) else { continue }
      // AVFoundation stops after the first piece of what TikTok's player gets, without an error.
      for found in [(try? await read(file, upTo: PostPage.limit + 5)) ?? [], pieces(file, upTo: PostPage.limit + 5)] where found.count > best.count { best = found }
    }
    return best
  }
  /// The sound of a file from the phone.
  static func samples(in file: URL, upTo limit: Double) async throws -> [Float] { Array(try await read(file, upTo: limit).prefix(Int(limit * rate))) }
  private static func read(_ file: URL, upTo limit: Double) async throws -> [Float] {
    let asset = AVURLAsset(url: file)
    guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
      ])
    reader.add(output)
    // A lecture of three hours would need gigabytes, and only its beginning is used.
    reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: limit, preferredTimescale: 600))
    reader.startReading()
    var all = [Float]()
    while let part = output.copyNextSampleBuffer() {
      guard let block = CMSampleBufferGetDataBuffer(part) else { continue }
      var data = Data(count: CMBlockBufferGetDataLength(block))
      data.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
      all += data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }
    return all
  }

  /// The same for a file that is still in pieces, all of them one after the other.
  private static func pieces(_ url: URL, upTo limit: Double) -> [Float] {
    var opened: ExtAudioFileRef?
    guard ExtAudioFileOpenURL(url as CFURL, &opened) == noErr, let file = opened else { return [] }
    defer { ExtAudioFileDispose(file) }
    var kind = AudioStreamBasicDescription(), size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    guard ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &size, &kind) == noErr else { return [] }
    let sides = min(max(kind.mChannelsPerFrame, 1), 2), room: UInt32 = 16384
    var plain = AudioStreamBasicDescription(
      mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: 4 * sides, mFramesPerPacket: 1, mBytesPerFrame: 4 * sides,
      mChannelsPerFrame: sides, mBitsPerChannel: 32, mReserved: 0)
    guard ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, size, &plain) == noErr else { return [] }
    var all = [Float](), part = [Float](repeating: 0, count: Int(room * sides))
    while Double(all.count) < limit * rate {
      var count = room
      let isRead = part.withUnsafeMutableBytes { bytes in
        var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: sides, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
        return ExtAudioFileRead(file, &count, &list) == noErr
      }
      guard isRead, count > 0 else { break }
      all += sides == 1 ? Array(part[..<Int(count)]) : (0..<Int(count)).map { (part[$0 * 2] + part[$0 * 2 + 1]) / 2 }
    }
    return all
  }

  /// What is said. `pause` waits while the person needs Swoop.
  static func speech(in samples: [Float], voice: Worker, pause: () async throws -> Void) async throws -> String {
    guard samples.contains(where: { abs($0) > 0.004 }) else { return "" }
    // Nobody is waiting, so the better model listens from the first word. After an update macOS gets it ready
    // first, which can take minutes. If that never ends, the small one has to do.
    let start = ProcessInfo.processInfo.systemUptime
    while try await voice.call(Request(op: "begin", names: [])).large != true, ProcessInfo.processInfo.systemUptime - start < 900 {
      _ = try await voice.call(Request(op: "cancel"))
      try await pause()
      try await Task.sleep(for: .milliseconds(300))
    }
    var said = [String]()
    let size = Int(rate / 4) * 4
    for at in stride(from: 0, to: samples.count, by: size) {
      try await pause()
      let bytes = samples[at..<min(at + size, samples.count)].withUnsafeBytes { Data($0) }
      if try await voice.call(Request(op: "chunk", samples: bytes, rate: rate)).ended == true { said.append(try await voice.call(Request(op: "next")).text ?? "") }
    }
    said.append(try await voice.call(Request(op: "finish")).text ?? "")
    return said.filter { !$0.isEmpty }.joined(separator: " ")
  }
}
