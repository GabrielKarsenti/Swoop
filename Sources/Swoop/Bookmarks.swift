import AppKit
import Policy

/// Finds bookmarks by name in the browser's own Bookmarks menu. That works even when the
/// bookmarks bar is hidden, and reads names only.
enum Bookmarks {
  private static let commands: Set<String> = [
    "bookmark manager", "bookmark this tab", "bookmark all tabs", "show bookmarks bar",
    "edit bookmarks", "add bookmark", "add bookmarks for these tabs", "show bookmarks",
    "add bookmark folder", "always show bookmarks bar", "bookmarks bar", "other bookmarks",
  ]
  struct Match {
    let title: String
    let item: AXUIElement
  }
  static func find(_ name: String, in app: AXUIElement) throws -> Match? {
    guard let bar = app.element("AXMenuBar"),
      let menu = (bar.attr("AXChildren") as? [AXUIElement])?.first(where: {
        $0.text("AXTitle") == "Bookmarks"
      })
    else { return nil }
    let wanted = Rules.normal(name)
    let words = Set(wanted.split(separator: " ").map(String.init))
    guard !words.isEmpty else { return nil }
    let limit = ProcessInfo.processInfo.systemUptime + 1.6
    var queue = (menu.attr("AXChildren") as? [AXUIElement]) ?? []
    var pos = 0
    var same = [Match]()
    var close = [Match]()
    while pos < queue.count, pos < 1500, ProcessInfo.processInfo.systemUptime < limit {
      let el = queue[pos]
      pos += 1
      let kids = (el.attr("AXChildren") as? [AXUIElement]) ?? []
      if el.text("AXRole") == "AXMenu" || !kids.isEmpty {
        queue += kids.prefix(400)
        continue
      }
      let title = el.text("AXTitle")
      let label = Rules.normal(title)
      guard !label.isEmpty, !commands.contains(label), title.count <= 120,
        ActionPolicy.clean(title), !ActionPolicy.sensitive(title),
        el.attr("AXEnabled") as? Bool != false, el.pressable
      else { continue }
      if label == wanted {
        same.append(Match(title: title, item: el))
      } else if words.isSubset(of: label.split(separator: " ").map(String.init)) {
        close.append(Match(title: title, item: el))
      }
    }
    if let first = same.first { return first }
    guard close.count < 2 else {
      throw Problem(
        "Several bookmarks match: " + close.prefix(4).map(\.title).joined(separator: ", ") + ".")
    }
    return close.first
  }
}

@MainActor
extension Session {
  func bookmark(_ name: String, current: Target?, id: UUID) async throws -> Proposal {
    guard let current, Sites.known.contains(current.bundle) else {
      // Bring the browser forward, then look.
      let app = try await Task.detached {
        try AppInventory.resolve(bundle: "com.google.Chrome")
      }.value
      try check(id)
      sequence.insert(.bookmark(name), at: 0)
      return launch(app)
    }
    status = "Looking in your bookmarks…"
    let view = try await snapshot(current, false)
    try check(id)
    let app = current.app
    guard let match = try await Task.detached(operation: { try Bookmarks.find(name, in: app) }).value
    else {
      throw Problem("There’s no bookmark called “" + name + "” in " + current.name + ".", gap: true)
    }
    try check(id)
    return Proposal(
      action: .bookmark(match.title), state: view, title: "Open bookmark “" + match.title + "”",
      menuItem: match.item, quick: quick)
  }
}
