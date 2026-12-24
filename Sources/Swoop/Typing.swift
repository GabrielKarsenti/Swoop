import AppKit
import Carbon.HIToolbox
import Policy

/// Learns from the user's typing, when they turn it on. Keys go into `Habits`, which only counts.
/// Password boxes, password apps, private windows and keys that Swoop or another app sent are
/// skipped. A lesson is one line in a note the user can read, change or delete.
@MainActor
final class TypingCoach {
  private var habits = Habits()
  private let mind: Mind
  private let preferences: UserDefaults
  init(mind: Mind, preferences: UserDefaults) {
    self.mind = mind
    self.preferences = preferences
  }
  var isOn: Bool {
    get { preferences.bool(forKey: "learnTyping") }
    set {
      preferences.set(newValue, forKey: "learnTyping")
      habits = Habits()
    }
  }

  private static let named: [Int: String] = [
    kVK_Return: "return", kVK_ANSI_KeypadEnter: "return", kVK_Escape: "escape", kVK_Tab: "tab", kVK_Space: "space",
    kVK_Delete: "delete", kVK_ForwardDelete: "delete", kVK_UpArrow: "up", kVK_DownArrow: "down", kVK_LeftArrow: "left",
    kVK_RightArrow: "right", kVK_PageUp: "pageup", kVK_PageDown: "pagedown", kVK_Home: "home", kVK_End: "end",
  ]
  /// A key press from the keyboard. Runs after the app in front has it.
  func heard(_ event: NSEvent) {
    guard isOn, !IsSecureEventInputEnabled(), let front = Target(NSWorkspace.shared.frontmostApplication), front.eligible
    else { return }
    let flags = event.modifierFlags
    let special = Self.named[Int(event.keyCode)]
    let chord = flags.contains(.command) || flags.contains(.control)
    var key: Key?
    if chord || (special != nil && special != "space") {
      let base = special ?? event.charactersIgnoringModifiers?.lowercased() ?? ""
      let held = [(NSEvent.ModifierFlags.command, "cmd"), (.shift, "shift"), (.option, "opt"), (.control, "ctrl")]
        .filter { flags.contains($0.0) }.map(\.1)
      key = Key((held + [base]).joined(separator: "+"))
      guard key != nil else { return habits.restart() }
    }
    let stroke = Habits.Stroke(app: front.bundle, text: event.characters ?? "", key: key, time: ProcessInfo.processInfo.systemUptime)
    guard let lesson = habits.take(stroke, isWord: Polisher.isWord) else { return }
    learn(lesson, from: front)
  }
  func moved() { habits.restart() }

  private func learn(_ lesson: Habits.Lesson, from front: Target) {
    let place = front.app
    // Only now is it worth asking what is on screen.
    if let focus = place.element("AXFocusedUIElement"), focus.protectedField { return }
    let title = place.element("AXFocusedWindow")?.text("AXTitle").lowercased() ?? ""
    guard !["incognito", "inprivate", "private browsing", "private window"].contains(where: title.contains) else { return }
    mind.refresh()
    let now = Date()
    switch lesson {
    case .name(let name):
      guard Lessons.savable(name), !mind.vault.names.contains(where: { Rules.normal($0) == Rules.normal(name) }),
        let note = mind.text(of: "Words.md"), let next = Vault.teach(name, wrong: name, in: note, at: now)
      else { return }
      save("Words.md", next, "name")
    case .style(let style, _):
      guard let note = mind.text(of: Manner.file), let next = Vault.style(style, for: front.name, in: note, at: now) else { return }
      save(Manner.file, next, "style")
    case .shortcut(let key, _):
      let path = mind.vault.notes.first { $0.bundle == front.bundle }.map { ($0.folder.isEmpty ? "" : $0.folder + "/") + $0.name + ".md" }
        ?? "Apps/" + front.name.replacingOccurrences(of: "/", with: "-") + ".md"
      let note = mind.text(of: path)
        ?? "---\napp: \(front.name)\nbundle: \(front.bundle)\ntags: [swoop, swoop-memory]\n---\n# \(front.name)\n\n[[About Swoop]]\n"
      Task {
        // Without a name for it, a shortcut isn't worth remembering.
        guard let name = await Task.detached(operation: { Desktop.menuName(of: key, in: front) }).value,
          let next = Vault.shortcut(name, key, in: note, at: now)
        else { return }
        save(path, next, "shortcut")
      }
    }
  }
  private func save(_ path: String, _ text: String, _ kind: String) {
    mind.write(path, text)
    #if LAB
      Lab.sent.append("habit " + kind + " -> " + path)
    #endif
  }
}

extension Desktop {
  /// The menu item with this shortcut, such as “New Chat” for Command N.
  nonisolated static func menuName(of key: Key, in target: Target) -> String? {
    guard let bar = target.app.element("AXMenuBar") else { return nil }
    var queue = bar.attr("AXChildren") as? [AXUIElement] ?? []
    var pos = 0
    let start = ProcessInfo.processInfo.systemUptime
    while pos < queue.count, pos < 900, ProcessInfo.processInfo.systemUptime - start < 2 {
      let node = queue[pos]
      pos += 1
      if let letter = node.attr("AXMenuItemCmdChar") as? String, !letter.isEmpty,
        key.matches(menuKey: letter, modifiers: node.attr("AXMenuItemCmdModifiers") as? Int ?? 0)
      {
        let title = node.text("AXTitle")
        if !title.isEmpty { return title }
      }
      queue += node.attr("AXChildren") as? [AXUIElement] ?? []
    }
    return nil
  }
}
