import Foundation

/// 16-bit mono sound, the way it travels between the phone and the Mac.
public enum Sound {
  public static let microphoneRate = 16_000.0

  public static func floats(_ data: Data) -> [Float] {
    data.withUnsafeBytes { raw in
      (0..<(raw.count / 2)).map { Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32768 }
    }
  }
  public static func data(_ samples: some Collection<Float>) -> Data {
    var data = Data(capacity: samples.count * 2)
    for sample in samples {
      let value = Int16(max(-1, min(1, sample.isFinite ? sample : 0)) * 32767).littleEndian
      withUnsafeBytes(of: value) { data.append(contentsOf: $0) }
    }
    return data
  }

  /// Sound of Swoop speaking, with its rate in front.
  public static func speech(_ pcm: Data, rate: Int) -> Packet {
    Packet(.speech, Bytes.number(UInt32(rate)) + pcm)
  }
  public static func speech(_ packet: Packet) -> (pcm: Data, rate: Double)? {
    guard packet.kind == .speech, packet.body.count > 5 else { return nil }
    let rate = Bytes.number(in: packet.body)
    guard (8_000...48_000).contains(rate) else { return nil }
    return (Data(packet.body.dropFirst(4)), Double(rate))
  }

  /// The samples in a WAV file. Only 16-bit mono, which is what Kokoro makes.
  public static func wave(_ file: Data) -> (pcm: Data, rate: Int)? {
    let file = Data(file)
    guard file.count > 44, file.prefix(4) == Data("RIFF".utf8), file[8..<12] == Data("WAVE".utf8) else { return nil }
    func number(_ at: Int, _ bytes: Int) -> Int {
      (0..<bytes).reduce(0) { $0 | Int(file[at + $1]) << (8 * $1) }
    }
    var at = 12
    var rate = 0
    while at + 8 <= file.count {
      let name = file[at..<(at + 4)]
      let size = number(at + 4, 4)
      let start = at + 8
      if name == Data("fmt ".utf8), start + 16 <= file.count {
        guard number(start + 2, 2) == 1, number(start + 14, 2) == 16 else { return nil }
        rate = number(start + 4, 4)
      } else if name == Data("data".utf8) {
        guard (8_000...48_000).contains(rate) else { return nil }
        let end = min(file.count, start + size)
        return (Data(file[start..<(end - (end - start) % 2)]), rate)
      }
      at = start + size + size % 2
    }
    return nil
  }
}
