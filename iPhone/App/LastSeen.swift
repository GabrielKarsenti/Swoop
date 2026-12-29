import Foundation

/// What the Mac said last, to show while it sleeps or can't be reached.
struct LastSeen: Codable {
  var at = Date()
  var care = MacCare()
  var usage: UsageReport?
  var isAwake: Bool { care.noctal?.isOn ?? (care.rule != nil) }

  private static var place: URL { .applicationSupportDirectory.appending(path: "LastSeen.json") }
  static func load() -> LastSeen? {
    (try? Data(contentsOf: place)).flatMap { try? JSONDecoder().decode(LastSeen.self, from: $0) }
  }
  /// Without the names of chats, and without the settings, which are no use without the Mac.
  func save() {
    var kept = self
    kept.usage?.jobs = []
    kept.usage?.isChecking = false
    kept.usage?.trouble = ""
    kept.care.noctal?.setup = nil
    kept.care.noctal?.lines = nil
    kept.care.noctal?.throttled = nil
    var place = Self.place
    try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
    guard let data = try? JSONEncoder().encode(kept), (try? data.write(to: place, options: [.atomic, .completeFileProtection])) != nil else { return }
    var local = URLResourceValues()
    local.isExcludedFromBackup = true
    try? place.setResourceValues(local)
  }
  static func forget() { try? FileManager.default.removeItem(at: place) }
}
