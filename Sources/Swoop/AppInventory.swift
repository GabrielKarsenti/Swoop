import AppKit
import Policy

/// Only launch real .app bundles from standard installation directories, or
/// switch to an already-running foreground-capable app by its exact identity.
enum AppInventory {
  static let builtins = [
    "com.apple.finder": "/System/Library/CoreServices/Finder.app",
    "com.apple.Notes": "/System/Applications/Notes.app",
    "com.apple.TextEdit": "/System/Applications/TextEdit.app",
    "com.apple.Preview": "/System/Applications/Preview.app",
    "com.apple.calculator": "/System/Applications/Calculator.app",
    "com.apple.Safari": "/Applications/Safari.app",
  ]
  static let locations = [
    "/Applications", "/Applications/Utilities", "/System/Applications",
    "/System/Applications/Utilities", "/System/Library/CoreServices",
    "/System/Cryptexes/App/System/Applications",
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path,
  ].map {
    URL(fileURLWithPath: $0, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL.path
  }

  static func builtin(_ id: String) -> AppChoice? {
    guard let path = builtins[id], let choice = identify(URL(fileURLWithPath: path)),
      choice.bundle == id, locations.contains(choice.url.deletingLastPathComponent().path)
    else { return nil }
    return choice
  }

  static func identify(_ raw: URL) -> AppChoice? {
    let url = raw.resolvingSymlinksInPath().standardizedFileURL
    guard url.pathExtension.lowercased() == "app", let bundle = Bundle(url: url),
      let id = bundle.bundleIdentifier, let executable = bundle.executableURL,
      FileManager.default.isExecutableFile(atPath: executable.path),
      bundle.infoDictionary?["LSBackgroundOnly"] as? Bool != true,
      bundle.infoDictionary?["LSUIElement"] as? Bool != true
    else { return nil }
    let name =
      bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
      ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
      ?? url.deletingPathExtension().lastPathComponent
    let result = AppChoice(bundle: id, name: name, url: url)
    return result.eligible && !name.isEmpty && ActionPolicy.clean(name) ? result : nil
  }

  static func current(_ choice: AppChoice) -> NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: choice.bundle).first {
      $0.activationPolicy == .regular && !$0.isTerminated
        && $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path == choice.url.path
    }
  }
  static func validate(_ choice: AppChoice) throws {
    guard identify(choice.url) == choice,
      locations.contains(choice.url.deletingLastPathComponent().path)
        || current(choice) != nil
    else { throw Problem("The application changed. Ask again.") }
  }

  static func installed() -> [AppChoice] {
    var urls = NSWorkspace.shared.runningApplications.filter {
      $0.activationPolicy == .regular && !$0.isTerminated
    }.compactMap(\.bundleURL)
    #if LAB
      urls.removeAll { $0.path.hasPrefix(Lab.folder.path) }
    #endif
    for root in locations {
      let folder = URL(fileURLWithPath: root, isDirectory: true)
      let children = try? FileManager.default.contentsOfDirectory(
        at: folder,
        includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
      urls += (children ?? []).filter {
        $0.pathExtension == "app"
          && $0.resolvingSymlinksInPath().deletingLastPathComponent().path == root
          && (root != "/System/Library/CoreServices" || $0.lastPathComponent == "Finder.app")
      }
    }
    var found = Set<String>()
    return urls.compactMap { raw -> AppChoice? in
      let url = raw.resolvingSymlinksInPath().standardizedFileURL
      guard found.insert(url.path).inserted else { return nil }
      return identify(url)
    }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }
  /// The installed app with this name, when it is one Swoop stays out of.
  static func offLimits(_ name: String) -> String? {
    let wanted = Rules.normal(name)
    guard !wanted.isEmpty else { return nil }
    for root in locations {
      for file in (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
      where file.hasSuffix(".app") && Rules.normal(String(file.dropLast(4))) == wanted {
        let url = URL(fileURLWithPath: root).appendingPathComponent(file)
        let title = String(file.dropLast(4))
        if let bundle = Bundle(url: url)?.bundleIdentifier, !ActionPolicy.allowsApp(bundle, name: title) {
          return title
        }
      }
    }
    return nil
  }
  static func resolve(name: String? = nil, bundle: String? = nil) throws -> AppChoice {
    if let bundle, let choice = builtin(bundle) { return choice }
    let candidates: [AppChoice]
    if let bundle, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle),
      let choice = identify(url), choice.bundle == bundle, (try? validate(choice)) != nil
    {
      candidates = [choice]
    } else if let name {
      candidates = AppChoice.matching(name, in: installed())
    } else {
      candidates = installed().filter { $0.bundle == bundle }
    }
    guard candidates.count == 1, let app = candidates.first else {
      throw Problem(
        candidates.isEmpty
          ? "No supported app with that name." : "Multiple matching apps. Open one manually.")
    }
    return app
  }

  /// Keep using the browser already in front, or the one named. Otherwise the default.
  static func browser(for url: URL, preferring bundle: String? = nil) throws -> AppChoice {
    if let bundle, Sites.known.contains(bundle), ActionPolicy.safeWebsite(url),
      let preferred = NSWorkspace.shared.urlsForApplications(toOpen: url)
        .compactMap({ identify($0) }).first(where: { $0.bundle == bundle })
    {
      try validate(preferred)
      return preferred
    }
    guard ActionPolicy.safeWebsite(url),
      let appURL = NSWorkspace.shared.urlForApplication(toOpen: url),
      let choice = identify(appURL)
    else { throw Problem("No available web browser.") }
    try validate(choice)
    return choice
  }
}
