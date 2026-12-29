import Foundation
import Policy

/// What Swoop knows of the person's voice, in one file on this Mac that only they can read.
@MainActor
final class KnownVoice {
  private(set) var voice = OwnVoice()
  private let file: URL?
  private let preferences: UserDefaults
  init(_ file: URL?, preferences: UserDefaults) {
    self.file = file
    self.preferences = preferences
    if let file, let data = try? Data(contentsOf: file), let known = try? JSONDecoder().decode(OwnVoice.self, from: data) { voice = known }
  }
  /// The model that tells voices apart is on this Mac.
  static var canTell: Bool {
    ["CamPlusPlus_v2.mlmodelc", "CamPlusPreprocessor_v2.mlmodelc"].allSatisfy {
      FileManager.default.fileExists(atPath: Worker.root.appendingPathComponent("models/campplus/" + $0).path)
    }
  }
  /// Off until the person asks for it, since it means keeping something of their voice.
  var isOn: Bool {
    get { preferences.bool(forKey: "onlyMyVoice") && Self.canTell }
    set { preferences.set(newValue, forKey: "onlyMyVoice") }
  }
  func learn(_ samples: [OwnVoice.Sample], at place: String, claimed: Bool = false) {
    let before = voice
    if claimed { voice.claim(samples, at: place) } else { voice.learn(samples, at: place) }
    if voice != before { save() }
  }
  func forget() {
    voice = OwnVoice()
    if let file { try? FileManager.default.removeItem(at: file) }
  }
  private func save() {
    guard let file, let data = try? JSONEncoder().encode(voice) else { return }
    try? data.write(to: file, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
  }
  /// Where it stands, for the settings.
  var story: String {
    guard voice.learned > 0 else { return "Not learned yet. Hold Control and Option and talk to Swoop, and it learns it." }
    guard voice.isReady else {
      return "Learning it: \(Int(voice.learned)) of \(Int(OwnVoice.enough)) seconds. Hold Control and Option and talk to Swoop."
    }
    return "Learned. It stays on this Mac, and Swoop keeps up as your voice changes."
  }
}
