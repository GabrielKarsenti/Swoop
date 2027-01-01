import AppKit
import Policy

/// Follows the note in which the person ticks what Swoop may do, and keeps its ticks the same as the settings.
///
/// Less works at once. More is shown to the person first, with what it opens up, because other apps and other
/// devices can write to the note too.
@MainActor
final class ControlsNote {
  let url: URL
  private let preferences: UserDefaults
  /// What is on now, in the settings.
  private let access: () -> Access
  /// Change the settings, without asking again.
  private let use: (Access) -> Void
  /// The pop-ups the person said yes to, as far as full access is on.
  private let onPops: (Controls.Pops) -> Void
  /// Show what this opens up. True when they want it.
  private let agrees: (_ more: Controls, _ all: Controls) -> Bool
  /// Somebody is there to ask, and Swoop isn't in the middle of something.
  private let canAsk: () -> Bool
  private var loop: Task<Void, Never>?
  /// The note as it was when everything in it was dealt with.
  private var settled: String?
  /// What it said at the last look. Somebody who still ticks lines isn't asked after each one.
  private var seen: String?
  private var misses = 0
  private var isAsking = false

  init(
    _ url: URL, preferences: UserDefaults, access: @escaping () -> Access, use: @escaping (Access) -> Void,
    onPops: @escaping (Controls.Pops) -> Void, canAsk: @escaping () -> Bool, agrees: @escaping (Controls, Controls) -> Bool
  ) {
    (self.url, self.preferences, self.access, self.use) = (url, preferences, access, use)
    (self.onPops, self.canAsk, self.agrees) = (onPops, canAsk, agrees)
  }

  private(set) var pops: Controls.Pops {
    get { Controls.Pops(words: preferences.stringArray(forKey: "macPops") ?? []) }
    set { if newValue != pops { preferences.set(newValue.words, forKey: "macPops") } }
  }
  var now: Controls { Controls(access: access(), pops: pops) }

  func start() {
    // Made once. Somebody who deletes it doesn't get it back until they ask for it.
    if !preferences.bool(forKey: "madeControls"), make() { preferences.set(true, forKey: "madeControls") }
    loop = Task { [weak self] in
      while !Task.isCancelled {
        self?.look()
        try? await Task.sleep(for: .seconds(2))
      }
    }
  }
  func stop() { loop?.cancel() }

  /// The note is there, or is now.
  @discardableResult
  func make() -> Bool {
    if FileManager.default.fileExists(atPath: url.path) { return true }
    // A new note starts with what is on, and with no pop-ups.
    pops = .init()
    guard FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path),
      (try? Data(now.note.utf8).write(to: url, options: .withoutOverwriting)) != nil
    else { return false }
    return true
  }
  /// There were too many pop-ups.
  func dropPops() {
    pops = .init()
    look()
  }

  func look() {
    guard !isAsking else { return }
    defer { onPops(access() == .full ? pops : .init()) }
    guard let text = try? String(contentsOf: url, encoding: .utf8), let wanted = Controls(text, now: now) else {
      // Obsidian and a sync replace the file, so it can be gone for a moment.
      misses += 1
      if misses > 2 { (pops, settled) = (.init(), nil) }
      return
    }
    misses = 0
    defer { seen = text }
    if text == settled {
      // Nobody touched the note, so a difference comes from the settings.
      if wanted != now { write(now, over: text) }
      return
    }
    let less = Controls(access: access().intersection(wanted.access), pops: pops.common(wanted.pops))
    if less.access != access() { use(less.access) }
    pops = less.pops
    guard wanted != now else {
      settled = text
      return
    }
    guard text == seen, canAsk() else { return }
    isAsking = true
    let agreed = agrees(Controls(access: wanted.access.subtracting(access()), pops: wanted.pops.more(than: pops)), wanted)
    isAsking = false
    if agreed {
      if wanted.access != access() { use(wanted.access) }
      pops = wanted.pops
      // What changed in it meanwhile is dealt with at the next look.
      settled = text
    } else {
      write(now, over: text)
    }
  }
  /// Set the ticks, unless the person changed the note in the meantime.
  private func write(_ controls: Controls, over text: String) {
    guard (try? String(contentsOf: url, encoding: .utf8)) == text else { return }
    let new = controls.mark(text)
    guard new == text || (try? Data(new.utf8).write(to: url, options: .atomic)) != nil else { return }
    settled = new
  }
}

extension AppDelegate {
  func followControls() {
    let note = ControlsNote(
      session.mind.controls, preferences: session.preferences, access: { [session] in session.reach },
      use: { [weak self] in self?.use($0, asks: $0 == .full ? false : nil) },
      onPops: { [overseer] in if overseer.grants != $0 { overseer.grants = $0 } },
      canAsk: { [weak self] in
        guard let self else { return false }
        // Claude or ChatGPT having Swoop do something must not be what brings this up.
        return !session.busy && !Visitor.isHere && !Self.locked && NSApp.modalWindow == nil
      },
      agrees: { [weak self] in self?.agrees(to: $0.access, full: $1.access == .full, pops: $0.pops) == true })
    overseer.onFlood = { [weak note] in note?.dropPops() }
    controls = note
    note.start()
  }
  func openControls() {
    guard let controls, controls.make() else { return }
    Mind.show(controls.url)
  }
}
