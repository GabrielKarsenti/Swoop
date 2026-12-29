import AppKit
import PDFKit
import Policy

/// To-dos for Planner. Swoop writes the note itself, so Planner stays closed and the app in front stays in front.
extension Session {
  func adds(_ item: ToDo, _ pursuit: Pursuit, id: UUID) async throws {
    // A page can't put something on the list. Either the request is about the list, or these are the user's own words.
    let said = Rules.normal(pursuit.words)
    let isAsked = said.range(of: #"\b(to ?dos?|planner|list|tasks?)\b"#, options: .regularExpression) != nil
    guard FullAccess.isOn || isAsked else { throw Problem("Only add a to-do when the user asked for one.") }
    guard let list = ToDoList(around: mind.folder) else { throw Problem("I can’t find Planner’s to-dos. They are in the Open Work folder of the vault that Swoop’s memory is in.") }
    var item = item, link: URL?
    if let file = item.file {
      let found = try await Self.file(file, in: target, page: scene?.view?.page)
      if found.isFileURL, item.minutes == nil, let pages = PDFDocument(url: found)?.pageCount {
        // About two minutes a page, as one of the lengths Planner offers.
        item.minutes = [10, 15, 20, 30, 45, 60, 90, 120, 180].first { $0 >= pages * 2 } ?? 180
      }
      link = found
    }
    let outcome = try list.add(item, link: link)
    pursuit.trail = nil
    switch outcome {
    case .added(let title):
      pursuit.log.append("did: added the to-do “" + title + "”" + (link == nil ? "" : " with a link to " + link!.lastPathComponent) + ". It is in Planner now, nothing had to be opened")
      completed.append("Added “" + title + "” to your to-do list")
    case .there(let title, let linked):
      pursuit.log.append("did: “" + title + "” was already on the to-do list" + (linked ? ", and now it links the file" : ""))
      completed.append("“" + title + "” " + (linked ? "was already on your to-do list. I added the link" : "is already on your to-do list"))
    }
  }

  /// The file or page that “this”, a path, an address or a name stands for.
  static func file(_ said: String, in front: Target?, page: URL?) async throws -> URL {
    let isThis = ["this", "it", "that", "here"].contains(said.lowercased())
    if isThis {
      let window = front?.app.attr("AXFocusedWindow").map { $0 as! AXUIElement } ?? (front?.app.attr("AXWindows") as? [AXUIElement])?.first
      let place = (window?.text("AXDocument")).flatMap { $0.isEmpty ? nil : URL(string: $0) } ?? page
      guard let place else { throw Problem("The window in front doesn’t say which file it shows. Use its name or path instead of this.") }
      if place.isFileURL { return try real(place.standardizedFileURL) }
      guard ["http", "https"].contains(place.scheme) else { throw Problem("What is in front has no address to link. Use the file’s name or path instead of this.") }
      return place
    }
    if let page = URL(string: said), ["http", "https"].contains(page.scheme) { return page }
    if said.hasPrefix("file://"), let url = URL(string: said) { return try real(url.standardizedFileURL) }
    if said.contains("/") {
      let path = (said as NSString).expandingTildeInPath
      return try real(URL(fileURLWithPath: path.hasPrefix("/") ? path : NSHomeDirectory() + "/" + path).standardizedFileURL)
    }
    let all = await Task.detached { named(said) }.value
    guard let first = all.first else { throw Problem("There’s no file called " + said + " on this Mac.") }
    guard all.count == 1 else { throw Problem("There are several files called " + said + ". Use the whole path of the right one: " + all.prefix(5).map(\.path).joined(separator: ", ")) }
    return first
  }
  private static func real(_ url: URL) throws -> URL {
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { throw Problem("There’s no file at " + url.path + ".") }
    guard !isFolder.boolValue || NSWorkspace.shared.isFilePackage(atPath: url.path) else { throw Problem("That is a folder. Use the file’s name instead.") }
    return url
  }
  /// Files with this name, by Spotlight. Copies in backups and hidden or system folders don't count.
  private nonisolated static func named(_ name: String) -> [URL] {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
    p.arguments = ["-onlyin", NSHomeDirectory(), "-name", name]
    (p.standardOutput, p.standardError) = (out, FileHandle.nullDevice)
    guard (try? p.run()) != nil else { return [] }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let home = NSHomeDirectory().count
    let all = String(decoding: data, as: UTF8.self).split(separator: "\n").map { URL(fileURLWithPath: String($0)) }.filter { url in
      let inside = url.path.dropFirst(home).lowercased()
      return !inside.contains("backup") && !inside.contains("/.") && !inside.hasPrefix("/library/") && !url.hasDirectoryPath
    }
    let whole = all.filter { $0.lastPathComponent.lowercased() == name.lowercased() || $0.deletingPathExtension().lastPathComponent.lowercased() == name.lowercased() }
    return whole.isEmpty ? all : whole
  }
}
