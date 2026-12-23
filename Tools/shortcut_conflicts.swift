// Read-only. Check configured shortcuts without claiming a global key or sending an event.
import AppKit
import Carbon.HIToolbox

var data: Unmanaged<CFArray>?
guard CopySymbolicHotKeys(&data) == noErr,
  let keys = data?.takeRetainedValue() as? [[String: Any]]
else {
  print("System shortcuts unavailable.")
  exit(1)
}
let enabled = keys.filter { ($0["kHISymbolicHotKeyEnabled"] as? NSNumber)?.boolValue == true }
for (letter, key) in [("S", kVK_ANSI_S), ("X", kVK_ANSI_X)] {
  let matches = enabled.filter {
    ($0["kHISymbolicHotKeyCode"] as? Int) == key
      && ($0["kHISymbolicHotKeyModifiers"] as? Int) == (cmdKey | shiftKey)
  }
  print(
    "Cmd-Shift-\(letter) · \(matches.count) matches among \(enabled.count) enabled macOS symbolic shortcuts"
  )
}
let prefs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
  "Library/Preferences")
let domains = try FileManager.default.contentsOfDirectory(
  at: prefs, includingPropertiesForKeys: nil
)
.filter { $0.pathExtension == "plist" && !$0.lastPathComponent.hasPrefix(".") }
.map { $0.deletingPathExtension().lastPathComponent }
let customDomains =
  CFPreferencesCopyValue(
    "com.apple.custommenu.apps" as CFString,
    kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]
  ?? []
let names = Set(
  domains + customDomains + [kCFPreferencesAnyApplication as String]
    + NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
var checked = 0
var matches = 0
for domain in names {
  guard
    let values = CFPreferencesCopyValue(
      "NSUserKeyEquivalents" as CFString, domain as CFString,
      kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: String]
  else { continue }
  for (_, binding) in values {
    checked += 1
    guard let last = binding.last, ["x", "s"].contains(last.lowercased()),
      binding.contains("@"), binding.contains("$") || last.isUppercase,
      !binding.contains("~"), !binding.contains("^")
    else { continue }
    print("App shortcut overlap · \(domain) · \(binding)")
    matches += 1
  }
}
print(
  "App shortcuts · \(matches) matches among \(checked) custom entries found across \(names.count) preference domains"
)
print("The check excludes built-in per-app menus, remappers and third-party interception.")
