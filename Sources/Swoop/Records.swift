import Foundation
import Observation
import Policy

/// The journal and its file. Everything stays in Application Support on this Mac, readable only by
/// this user, and never goes to the vault or to Claude.
@MainActor
@Observable
final class Records {
  private(set) var journal = Journal()
  private(set) var stats = Journal.Stats()
  @ObservationIgnored private let file: URL?
  @ObservationIgnored private let preferences: UserDefaults
  @ObservationIgnored private var saving: Task<Void, Never>?
  /// The last request, in case a password turns up in it.
  @ObservationIgnored private var lastRequest: UUID?

  init(_ file: URL?, preferences: UserDefaults) {
    self.file = file
    self.preferences = preferences
    if let file, let data = try? Data(contentsOf: file) {
      let decoder = JSONDecoder()
      decoder.dateDecodingStrategy = .iso8601
      if let known = try? decoder.decode(Journal.self, from: data) {
        journal = known
      } else {
        // Something is wrong with the file. Keep it, and start another.
        try? FileManager.default.moveItem(at: file, to: file.deletingPathExtension().appendingPathExtension("broken.json"))
      }
    }
    recount()
  }
  /// Without this only the numbers are kept, not the words.
  var keepsText: Bool {
    get { !preferences.bool(forKey: "neverJournal") }
    set { preferences.set(!newValue, forKey: "neverJournal") }
  }
  func add(_ kind: Journal.Kind, _ text: String, app: String, seconds: Double = 0, hidden: Bool = false) {
    // What looks like a password, a code or a long number is only counted.
    let line = text.replacingOccurrences(of: "\n", with: " ")
    let id = journal.add(kind, text, app: app, seconds: seconds, at: Date(), keeps: !hidden && keepsText && Journal.keeps(line))
    if kind == .request { lastRequest = id }
    changed()
  }
  /// What Swoop answered or did about the last request.
  func reply(_ text: String, steps: [String], failed: Bool) {
    guard let lastRequest, keepsText else { return }
    journal.reply(lastRequest, text, steps: steps, failed: failed)
    changed()
  }
  func hideLastRequest() {
    guard let lastRequest else { return }
    journal.hide(lastRequest)
    changed()
  }
  func delete(_ id: UUID) {
    journal.delete(id)
    changed()
  }
  func clear() {
    journal.clearEntries()
    changed()
  }
  /// A new day may have begun since the last look.
  func recount() { stats = journal.stats(at: Date()) }
  /// For looking at the window with made-up entries.
  func use(_ sample: Journal) {
    journal = sample
    recount()
  }
  private func changed() {
    recount()
    guard file != nil else { return }
    saving?.cancel()
    saving = Task {
      try? await Task.sleep(for: .seconds(1))
      if !Task.isCancelled { save() }
    }
  }
  /// Swoop is about to quit.
  func finish() {
    guard saving != nil else { return }
    save()
  }
  private func save() {
    saving = nil
    guard let file else { return }
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    guard let data = try? encoder.encode(journal) else { return }
    let new = file.appendingPathExtension("new")
    // Private from the first byte, then moved into place whole.
    try? FileManager.default.removeItem(at: new)
    guard FileManager.default.createFile(atPath: new.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
    if rename(new.path, file.path) != 0 { try? FileManager.default.removeItem(at: new) }
  }
}
