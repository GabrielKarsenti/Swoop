import AppKit
import Policy

/// Remembered positions of controls, kept only on this Mac. Holds short control names and
/// distances, never window contents.
@MainActor
final class LayoutStore {
  private(set) var memory = LayoutMemory()
  private let url: URL?
  init(_ url: URL?) {
    self.url = url
    if let url, let data = try? Data(contentsOf: url), data.count < 1_000_000,
      let saved = try? JSONDecoder().decode(LayoutMemory.self, from: data)
    {
      memory = saved
      memory.tidy()
    }
  }
  private func save() {
    guard let url, let data = try? JSONEncoder().encode(memory) else { return }
    try? data.write(to: url, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }
  func learn(_ said: String, _ item: Found, in view: ViewState) {
    memory.learn(
      said, in: view.target.bundle, role: item.info.role, label: item.info.label, at: item.rect,
      window: view.frame)
    save()
  }
  func forget(_ said: String, in bundle: String) {
    memory.forget(said, in: bundle)
    save()
  }
  /// After reading a window, keep the places of the controls people usually ask for.
  func absorb(_ view: ViewState) -> [(name: String, rect: CGRect)] {
    var found = [(name: String, rect: CGRect)]()
    for name in Layouts.names(in: view.target.bundle) {
      let labels = Layouts.labels(for: name, in: view.target.bundle)
      for label in labels {
        let same = view.entries.filter {
          Rules.normal($0.info.label) == label
            && (ActionPolicy.buttons.contains($0.info.role)
              || ActionPolicy.fields.contains($0.info.role))
        }
        guard same.count == 1 else { continue }
        memory.learn(
          name, in: view.target.bundle, role: same[0].info.role, label: same[0].info.label,
          at: same[0].rect, window: view.frame)
        found.append((name, same[0].rect))
        break
      }
    }
    if !found.isEmpty { save() }
    return found
  }
}

@MainActor
extension Session {
  /// Remember where the usual controls are, both exactly and in words in the app's note.
  @discardableResult
  func absorb(_ view: ViewState) -> Int {
    let found = layouts.absorb(view)
    if preferences === UserDefaults.standard, view.frame.width > 300 {
      for item in found {
        mind.place(
          item.name,
          at: (
            (item.rect.midX - view.frame.minX) / view.frame.width,
            (item.rect.midY - view.frame.minY) / view.frame.height
          ), bundle: view.target.bundle, app: view.target.name)
      }
    }
    return found.count
  }
  /// Look where this control was last time. Its role and name must still match.
  func remembered(_ said: String, current: Target) -> (Found, ViewState)? {
    guard let spot = layouts.memory.spot(said, in: current.bundle),
      let window = try? current.window(), let frame = window.bounds
    else { return pictured(said, current: current) }
    current.wake()
    for point in LayoutMemory.places(spot, in: frame) {
      var node = current.app.element(at: point)
      for _ in 0..<6 {
        guard let el = node else { break }
        if el.text("AXRole") == spot.role {
          let label = el.label.isEmpty && ActionPolicy.fields.contains(spot.role)
            ? ViewState.unnamed : el.label
          if label == spot.label, let view = try? ViewState(current, only: el),
            let item = view.entries.first
          {
            return (item, view)
          }
        }
        node = el.element("AXParent")
      }
    }
    return pictured(said, current: current)
  }
  /// Look where the picture memory has it. The control there has to have that name, or none.
  private func pictured(_ said: String, current: Target) -> (Found, ViewState)? {
    guard let pin = Album.look(current.bundle)?.pin(for: said),
      let window = try? current.window(), let frame = window.bounds
    else { return nil }
    current.wake()
    let names = Set(([pin.name] + pin.also).map(Rules.normal))
    for point in pin.places(in: frame) {
      var node = current.app.element(at: point)
      for _ in 0..<4 {
        guard let el = node else { break }
        let role = el.text("AXRole")
        if ActionPolicy.buttons.contains(role) || ActionPolicy.fields.contains(role) {
          let label = Rules.normal(Look.name(el.label, in: current.bundle) ?? el.label)
          if label.isEmpty || names.contains(label),
            let view = try? ViewState(current, only: el, known: pin.name), let item = view.entries.first
          {
            return (item, view)
          }
          break
        }
        node = el.element("AXParent")
      }
    }
    return nil
  }

  /// Visit the user's main apps once and remember where their controls are.
  func learnLayouts() {
    guard !busy, proposal == nil else { return }
    refresh()
    let id = begin("Learning your apps…", timeout: 60)
    result = ""
    job = Task {
      do {
        let start = target
        var report = [String]()
        for bundle in ["com.anthropic.claudefordesktop", "com.openai.codex", "com.google.Chrome"] {
          guard
            let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first
          else { continue }
          app.activate()
          for _ in 0..<20 {
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundle { break }
            try await Task.sleep(for: .milliseconds(100))
          }
          refresh()
          expectedPID = target?.pid
          expectedWindow = nil
          guard let target, target.bundle == bundle else { continue }
          let name = target.name
          if let view = try? await snapshot(target, true) {
            report.append(name + " \(absorb(view))")
          }
          try check(id)
        }
        if let start { NSRunningApplication(processIdentifier: start.pid)?.activate() }
        expectedPID = nil
        guard !report.isEmpty else { throw Problem("Open Claude, ChatGPT or Chrome first.") }
        answered = true
        result = "Places learned · " + report.joined(separator: " · ")
        end("Learned")
      } catch { fail(error, id) }
    }
  }
}
