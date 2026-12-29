import Foundation

/// What is known to be harmless: reading, building and testing.
///
/// This is a list of what may pass, and not of what may not, since nobody can name every dangerous command.
/// Whatever isn't here is left to the person, also when nothing about it looks wrong.
enum Harmless {
  struct Word: Equatable {
    var text: String
    var isQuoted = false
    var isOption: Bool { text.hasPrefix("-") && text.count > 1 }
  }

  // MARK: Reading a command

  /// The commands in a line, each one as its words. Nil when anything in it could hide or change what runs:
  /// variables, a command inside another one, output that goes into a file, or quotes in the middle of a word.
  static func parts(_ raw: String) -> [[Word]]? {
    let line = Array(raw.trimmingCharacters(in: .whitespacesAndNewlines))
    let isPlain = raw.unicodeScalars.allSatisfy { sign in
      if sign == " " || sign == "\n" || sign == "\t" { return true }
      // Signs nobody sees, and spaces that aren't spaces for the shell.
      return ![.control, .format, .spaceSeparator, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned].contains(sign.properties.generalCategory)
    }
    // A mark on top of a sign, such as “;” with an accent, is one sign here and two for the shell.
    guard !line.isEmpty, line.count < 2000, isPlain, line.allSatisfy({ $0.unicodeScalars.count == 1 }),
      // The Greek question mark is “;” for Swift and a letter for the shell, so nothing that has a simpler form.
      raw.unicodeScalars.elementsEqual(raw.precomposedStringWithCanonicalMapping.unicodeScalars)
    else { return nil }
    func ends(_ n: Int) -> Bool { n >= line.count || " \t\n;|&".contains(line[n]) }
    /// Output that goes nowhere, or errors that go where the rest goes. Returns where it ends.
    func dropped(_ n: Int) -> Int? {
      for text in ["2>&1", "2>/dev/null", "2> /dev/null", "&>/dev/null", "&> /dev/null", ">/dev/null", "> /dev/null", "1>/dev/null"] {
        let end = n + text.count
        if end <= line.count, String(line[n..<end]) == text, ends(end) { return end }
      }
      return nil
    }
    var (all, n) = ([[Word]()], 0)
    while n < line.count {
      if let end = dropped(n) {
        n = end
        continue
      }
      switch line[n] {
      case " ", "\t": n += 1
      case "\n", ";":
        all.append([])
        n += 1
      case "|":
        n += n + 1 < line.count && line[n + 1] == "|" ? 2 : 1
        guard n >= line.count || line[n] != "&" else { return nil }
        all.append([])
      case "&":
        // A single one goes on in the background.
        guard n + 1 < line.count, line[n + 1] == "&" else { return nil }
        all.append([])
        n += 2
      default:
        guard let (word, end) = word(line, n), ends(end) else { return nil }
        all[all.count - 1].append(word)
        n = end
      }
    }
    return all.filter { !$0.isEmpty }
  }
  private static func word(_ line: [Character], _ start: Int) -> (Word, Int)? {
    var (text, n) = ("", start)
    while n < line.count, !" \t\n;|&".contains(line[n]) {
      let sign = line[n]
      if sign == "'" || sign == "\"" {
        // Around all of it, or around the value of an option such as --include="*.swift".
        guard text.isEmpty || text.range(of: #"^--?[A-Za-z][\w-]*=(?:t?format:)?$"#, options: .regularExpression) != nil, let (inner, end) = quoted(line, n) else { return nil }
        return (Word(text: text + inner, isQuoted: true), end)
      }
      if isResult(line, n) {
        text += "0"
        n += 2
        continue
      }
      guard sign.isLetter || sign.isNumber || "_-./,:=+@%~*?[]^".contains(sign) else { return nil }
      text.append(sign)
      n += 1
    }
    return text.isEmpty ? nil : (Word(text: text), n)
  }
  /// “$?” is only the number that the last command ended with. Every other variable could be anything, and so could this
  /// one: zsh makes “-delete” out of “$?:s+0+-delete+”. So nothing that could belong to it may stand behind it.
  private static func isResult(_ line: [Character], _ n: Int) -> Bool {
    line[n] == "$" && n + 1 < line.count && line[n + 1] == "?" && (n + 2 == line.count || " \t\n;|&\",.)".contains(line[n + 2]))
  }
  private static func quoted(_ line: [Character], _ start: Int) -> (String, Int)? {
    let sign = line[start]
    var (text, n) = ("", start + 1)
    while n < line.count, line[n] != sign {
      if sign == "\"" {
        if isResult(line, n) {
          text += "0"
          n += 2
          continue
        }
        // Between these quotes the shell still fills in variables and commands.
        if line[n] == "$" || line[n] == "`" { return nil }
        if line[n] == "\\" {
          guard n + 1 < line.count, !"\"$`\n".contains(line[n + 1]) else { return nil }
          text.append(line[n])
          n += 1
        }
      }
      text.append(line[n])
      n += 1
    }
    return n < line.count ? (text, n + 1) : nil
  }

  // MARK: Commands

  /// Whether each command in the line is known, and only reads, builds or tests.
  static func command(_ raw: String) -> Bool {
    var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    // ChatGPT may show the shell around it: /bin/zsh -lc 'git status'.
    if let found = line.wholeMatch(of: #/(?:/bin/|/usr/bin/)?(?:zsh|bash|sh) -lc (.+)/#.dotMatchesNewlines()) {
      line = String(found.1)
      if let one = parts(line), one.count == 1, one[0].count == 1, one[0][0].isQuoted { line = one[0][0].text }
    }
    guard let all = parts(line), !all.isEmpty, all.count <= 16 else { return false }
    // In another folder only what needs a project there, since reading there could be about anything.
    let isAway = all.contains { $0[0].text == "cd" && !$0.dropFirst().allSatisfy { isInside($0.text) } }
    return all.allSatisfy { isKnown($0, isAway: isAway) }
  }
  /// These say something about the Mac or change a few words, and open no file.
  private static let talks: Set<String> = ["pwd", "echo", "df", "basename", "dirname", "tr", "seq", "id", "whoami", "uname", "sw_vers", "true", "false", "which"]
  /// These write nothing and start nothing, whatever stands after them. They show what is in files.
  private static let reads: Set<String> = ["cat", "head", "tail", "nl", "cut", "diff", "cmp", "comm", "paste", "rev"]
  /// These only show names, sizes and kinds.
  private static let lists: Set<String> = ["ls", "wc", "stat", "du", "realpath", "readlink", "file", "tree"]
  /// Without a file, these only pass on what comes in, like “| tail -20”.
  private static let filters: Set<String> = ["cat", "head", "tail", "wc", "nl", "cut", "rev", "sort", "uniq", "sed", "jq"]
  /// Tools that may be asked for their version.
  private static let tools: Set<String> = [
    "swift", "swiftc", "xcodebuild", "node", "npm", "pnpm", "yarn", "bun", "deno", "python", "python3", "ruby", "go", "cargo", "rustc", "git", "java", "javac", "gradle", "mvn", "cmake", "make", "clang", "gcc", "ffmpeg", "docker", "psql", "sqlite3", "jq", "rg",
    "tsc", "swiftlint", "swiftformat", "ruff", "mypy", "eslint", "prettier", "pytest",
  ]
  private static func isKnown(_ words: [Word], isAway: Bool) -> Bool {
    // Written exactly like this. A Mac also starts /bin/rm for “RM”.
    guard let first = words.first, !first.isQuoted else { return false }
    let name = first.text
    let args = Array(words.dropFirst())
    let texts = args.map(\.text)
    // “-d*” becomes “-delete” next to a file that is called that.
    guard !args.contains(where: { !$0.isQuoted && $0.isOption && $0.text.prefix { $0 != "=" }.contains(where: "*?[".contains) }) else { return false }
    if talks.contains(name) || name == "printf" {
      // “echo ~/Documents/*” shows what is in there, like “ls” does.
      guard !args.contains(where: { !$0.isQuoted && $0.text.contains(where: "*?[".contains) && (isAway || !isInside($0.text)) }) else { return false }
      return name != "printf" || prints(args)
    }
    // A dash alone goes back to where nobody can see it from here.
    if name == "cd" { return texts.count == 1 && !texts[0].hasPrefix("-") && (isInside(texts[0]) || isFolder(texts[0])) && !texts[0].contains(where: "*?[".contains) }
    if tools.contains(name), texts == ["--version"] || texts == ["-version"] || texts == ["-V"] { return true }
    if ["grep", "egrep", "fgrep"].contains(name) { return search(args, isAway: isAway) }
    /// Letters after a single dash, such as the “rn” in -rn.
    let letters = texts.filter { $0.hasPrefix("-") && !$0.hasPrefix("--") }.joined()
    let long = texts.filter { $0.hasPrefix("--") }
    // Everything it opens has to be in the project, as far as its name says that.
    if reads.contains(name) || lists.contains(name) || filters.contains(name) || name == "plutil" {
      guard let files = opened(name == "sed" ? args.dropFirst(2) : args[...], hasPattern: name == "jq"), files.allSatisfy(isInside), !isAway || files.isEmpty && filters.contains(name) else { return false }
      if !lists.contains(name), !args.allSatisfy(isExact) { return false }
      // Two folders are compared with every file that is in them, also without -r. Two files are only what they are.
      if name == "diff", files.contains(where: { isWide($0) && !isFile($0) }) { return false }
    }
    if reads.contains(name) || lists.contains(name) && !["file", "tree"].contains(name) { return true }
    // “*.txt” could be a file that is called like an option, which matters from here on.
    guard !args.contains(where: { !$0.isQuoted && ($0.text.hasPrefix("*") || $0.text.hasPrefix("?") || $0.text.hasPrefix("[")) }) else { return false }
    switch name {
    case "date": return texts.allSatisfy { $0.hasPrefix("+") || ["-u", "-R", "-I"].contains($0) }
    case "sleep": return texts.count == 1 && Double(texts[0]) != nil
    case "file": return given(args, "bIiLhkNnrsz", long: ["mime-type", "mime", "brief"]) != nil
    case "tree": return !letters.contains("o") && !letters.contains("R") && !long.contains { $0.hasPrefix("--o") }
    // A second file would be written to.
    case "uniq": return texts.allSatisfy { ["-c", "-d", "-u", "-i"].contains($0) }
    case "sort": return given(args, "bCcdfghiMmnRrsuVz", values: "kt", long: ["reverse", "numeric-sort", "unique", "human-numeric-sort", "version-sort", "ignore-case"]) != nil
    // It can show the variables of the shell, which may hold keys, and bring in other files.
    case "jq":
      return given(args, "rcnseSjaCM", long: ["raw-output", "compact-output", "null-input", "slurp", "exit-status", "sort-keys", "join-output", "tab"], longValues: ["indent"]) != nil
        && !texts.contains { $0.range(of: #"env|\b(?:import|include)\b"#, options: [.regularExpression, .caseInsensitive]) != nil }
    case "rg": return ripgrep(args, isAway: isAway)
    case "find": return find(args, isAway: isAway)
    case "sed":
      // Only to print some lines.
      return texts.count >= 2 && texts[0] == "-n" && texts[1].range(of: #"^(?:\d+(?:,(?:\d+|\$))?p;?)+$"#, options: .regularExpression) != nil && !args.dropFirst(2).contains(where: \.isOption)
    case "mkdir": return !texts.isEmpty && !isAway && args.allSatisfy { $0.isOption ? ["-p", "-v", "-pv"].contains($0.text) : isInside($0.text) }
    case "plutil": return texts.count >= 2 && ["-p", "-lint"].contains(texts[0]) && !args.dropFirst().contains(where: \.isOption)
    case "xcode-select": return texts == ["-p"] || texts == ["--print-path"]
    case "xcrun": return texts.joined(separator: " ").range(of: #"^(?:(?:--sdk [a-z]+ )?(?:--show-sdk-(?:path|version|platform-path)|--find [\w.-]+)|simctl list(?: [\w -]+)?)$"#, options: .regularExpression) != nil
    case "git": return git(args, isAway: isAway)
    case "swift": return swift(args)
    case "xcodebuild": return xcode(args)
    case "npm", "pnpm", "yarn", "bun": return script(name, args)
    case "cargo": return cargo(args)
    case "go":
      guard let what = texts.first, ["build", "test", "vet", "version", "list"].contains(what) else { return false }
      return uses(args.dropFirst(), ["-v", "-race", "-short", "-cover"], values: ["-run", "-count", "-timeout", "-bench", "-tags"]) { !$0.contains("@") && isPath($0) }
    case "make":
      return args.allSatisfy { ["-s", "-k", "--silent", "--keep-going", "build", "test", "tests", "check", "lint", "all", "debug", "typecheck"].contains($0.text) || $0.text.range(of: #"^-j\d*$"#, options: .regularExpression) != nil }
    case "pytest": return pytest(args)
    case "python", "python3":
      guard texts.count >= 2, texts[0] == "-m" else { return false }
      if texts[1] == "pytest" { return pytest(args.dropFirst(2)) }
      return texts[1] == "unittest" && uses(args.dropFirst(2), ["-v", "-q", "-f", "-b"], values: ["-s", "-p", "-t", "-k"], words: isPath)
    case "tsc": return texts.contains("--noEmit") && uses(args, ["--noEmit", "--strict"], values: ["-p", "--project"])
    case "swiftlint": return uses(args.first?.text == "lint" ? args.dropFirst() : args[...], ["--strict", "--quiet"], words: isPath)
    case "ruff": return texts.first == "check" && uses(args.dropFirst(), ["--quiet"], words: isPath)
    case "mypy", "eslint": return uses(args[...], ["--strict", "--quiet"], words: isPath)
    case "prettier": return texts.contains("--check") && uses(args[...], ["--check"], words: isPath)
    // They only make the words of a build shorter.
    case "xcbeautify", "xcpretty": return uses(args[...], ["--color", "--simple", "-c", "-s", "-q", "-qq", "--quiet", "--quieter"])
    default: return false
    }
  }
  /// With an option it sets a variable of the shell, and so does “%n”. For “%d” zsh works out what it gets, which can
  /// run a command. So only words, and plain numbers.
  private static func prints(_ args: [Word]) -> Bool {
    guard let form = args.first, !form.isOption else { return false }
    // “\u0025” is a percent sign as well, so of these only a new line and a tab.
    guard form.text.range(of: #"\\(?:[^nt\\]|$)"#, options: .regularExpression) == nil else { return false }
    let signs = form.text.replacingOccurrences(of: "%%", with: "").matches(of: #/%[-+ 0#]*\d*(?:\.\d+)?(.?)/#).map { String($0.1) }
    let isWords = signs.allSatisfy { ["s", "b", "c"].contains($0) }
    return isWords || signs.allSatisfy { "sbcdiufgexXo".contains($0) && !$0.isEmpty } && args.dropFirst().allSatisfy { $0.text.wholeMatch(of: #/-?\d+(?:\.\d+)?/#) != nil }
  }
  /// What stands behind a command, read the way the command reads it: “-nA3” is -n, and -A with “3”.
  private struct Given {
    var options = [(name: String, value: String)]()
    var words = [Word]()
    func has(_ names: String...) -> Bool { options.contains { names.contains($0.name) } }
    func values(_ names: String...) -> [String] { options.filter { names.contains($0.name) }.map(\.value) }
  }
  /// Nil as soon as there is an option that isn't listed here. `values` take the rest of their word, or the next one.
  private static func given(_ args: some Sequence<Word>, _ flags: String, values: String = "", long: Set<String> = [], longValues: Set<String> = []) -> Given? {
    var (all, rest) = (Given(), Array(args)[...])
    while let word = rest.popFirst() {
      if word.text == "--" {
        all.words += rest
        return all
      }
      guard word.isOption else {
        all.words.append(word)
        continue
      }
      if word.text.hasPrefix("--") {
        let pair = word.text.dropFirst(2).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        if pair.count == 1, long.contains(pair[0]) {
          all.options.append((pair[0], ""))
        } else if longValues.contains(pair[0]), let value = pair.count == 2 ? pair[1] : rest.popFirst()?.text {
          all.options.append((pair[0], value))
        } else {
          return nil
        }
        continue
      }
      var letters = word.text.dropFirst()
      while let letter = letters.popFirst() {
        if flags.contains(letter) {
          all.options.append((String(letter), ""))
        } else if values.contains(letter), let value = letters.isEmpty ? rest.popFirst()?.text : String(letters) {
          all.options.append((String(letter), value))
          break
        } else {
          return nil
        }
      }
    }
    return all
  }
  private static let around: Set<String> = ["after-context", "before-context", "context", "max-count"]
  /// What a search opens. The pattern stands first, unless an option brings it.
  private static func searched(_ given: Given) -> [String]? {
    var words = given.words
    if !given.has("e", "regexp", "files") {
      guard let pattern = words.first, pattern.isQuoted || isExact(pattern) && !pattern.text.hasPrefix("~") && !pattern.text.hasPrefix("/") else { return nil }
      words.removeFirst()
    }
    return words.allSatisfy { isExact($0) && isInside($0.text) } ? words.map(\.text) : nil
  }
  private static func search(_ args: [Word], isAway: Bool) -> Bool {
    guard
      let found = given(
        args, "0123456789EFGHILPRUabchilnoqrsvwxyz", values: "ABCDdem",
        long: [
          "color", "colour", "count", "ignore-case", "line-number", "recursive", "files-with-matches", "files-without-match", "no-filename", "with-filename", "only-matching", "word-regexp", "line-regexp", "invert-match", "extended-regexp", "fixed-strings", "basic-regexp",
          "perl-regexp", "text", "null", "quiet", "silent", "no-messages", "line-buffered",
          // On a Mac its number only ever stands behind “=”, so the next word is what it looks for.
          "context",
        ], longValues: around.union(["color", "colour", "regexp", "include", "exclude", "exclude-dir", "binary-files"])), let files = searched(found)
    else { return false }
    let isDeep = found.has("r", "R", "recursive") || found.values("d").contains { $0 != "skip" }
    guard isDeep else { return !isAway || files.isEmpty }
    // It also looks into hidden files then, like one with keys in it. In a folder of its own, or in one kind of file, there are none.
    let kinds = found.values("include")
    return !isAway && (!kinds.isEmpty && kinds.allSatisfy(isKind) || kinds.isEmpty && !files.isEmpty && !files.contains(where: isWide))
  }
  /// It leaves out hidden files and what git ignores, as long as nothing here changes that.
  private static func ripgrep(_ args: [Word], isAway: Bool) -> Bool {
    guard
      let found = given(
        args, "0FHINPSUabchilnopqsvwx", values: "ABCMTdegjmrt",
        long: [
          "files", "count", "count-matches", "files-with-matches", "files-without-match", "fixed-strings", "heading", "no-heading", "ignore-case", "smart-case", "case-sensitive", "line-number", "no-line-number", "with-filename", "no-filename", "invert-match", "word-regexp",
          "line-regexp", "only-matching", "multiline", "multiline-dotall", "pcre2", "pretty", "quiet", "stats", "json", "trim", "null", "vimgrep", "column", "no-column", "text", "no-config", "no-messages", "byte-offset",
        ], longValues: around.union(["max-depth", "max-columns", "glob", "iglob", "type", "type-not", "regexp", "replace", "sort", "sortr", "color", "threads"])), !isAway, searched(found) != nil
    else { return false }
    // What fits a glob or a type is searched, also when it is hidden. A list of names shows nothing that is in them.
    return found.has("files") || found.values("g", "glob", "iglob").allSatisfy { $0.hasPrefix("!") || isKind($0) }
      && found.values("t", "type").allSatisfy { ["swift", "objc", "objcpp", "c", "cpp", "rust", "go", "py", "python", "ruby", "js", "ts", "typescript", "java", "kotlin", "php", "html", "css", "md", "markdown"].contains($0) }
  }
  private static func find(_ args: [Word], isAway: Bool) -> Bool {
    var rest = args[...]
    // The folders come first, after these few letters.
    while let word = rest.first, word.text.range(of: #"^-[HLPEXdsx]+$"#, options: .regularExpression) != nil { rest.removeFirst() }
    let folders = rest.prefix { !$0.isOption && !["(", "!"].contains($0.text) }
    guard !isAway, !folders.isEmpty, folders.allSatisfy({ isInside($0.text) }) else { return false }
    rest = rest.dropFirst(folders.count)
    while let word = rest.popFirst() {
      if ["(", ")", "!", "-not", "-o", "-or", "-a", "-and", "-print", "-print0", "-empty", "-prune", "-ls", "-depth"].contains(word.text) { continue }
      guard ["-name", "-iname", "-path", "-ipath", "-regex", "-iregex", "-type", "-maxdepth", "-mindepth", "-size", "-mtime", "-mmin", "-ctime", "-cmin", "-newer"].contains(word.text), let value = rest.popFirst(),
        !value.isOption || value.text.range(of: #"^-\d+[A-Za-z]?$"#, options: .regularExpression) != nil, word.text != "-newer" || isInside(value.text)
      else { return false }
    }
    return true
  }
  /// Without quotes, “master.k*” is a key too, and “*” is every file. Names may be listed that way, but not read.
  private static func isExact(_ word: Word) -> Bool {
    word.isQuoted || word.isOption || !word.text.contains(where: "*?[".contains) || isKind(word.text) || word.text.range(of: #"\.(?:txt|log)$"#, options: .regularExpression) != nil
  }
  /// The whole project, also as “./.”, or a folder that often has keys in it.
  private static func isWide(_ text: String) -> Bool {
    let names = text.lowercased().split(separator: "/")
    // “config.bak”, “config-old” and “config copy 2” are a copy of it.
    return names.allSatisfy { $0 == "." || $0.contains(where: "*?[".contains) }
      || names.contains { $0.range(of: #"^(?:copy of )?(?:configs?|configurations?|conf|certs?|certificates|keys?|private|envs?|secrets?|credentials?|fastlane)(?:[ ._(-]{0,2}(?:bak|backup|copy|old|orig|original|new|prev|previous|save|saved|tmp|temp|\d)\)?)*$"#, options: .regularExpression) != nil }
  }
  /// Its name ends the way a file's does.
  private static func isFile(_ text: String) -> Bool {
    let last = text.split(separator: "/").last ?? ""
    guard let dot = last.lastIndex(of: "."), dot > last.startIndex else { return false }
    let end = last[last.index(after: dot)...].lowercased()
    return kinds.contains(end) || ["json", "yml", "yaml", "toml", "txt", "log", "xml", "plist", "csv", "lock", "ini", "cfg"].contains(end)
  }
  /// “*.swift” or “**/*.{ts,tsx}”: files that people write code or text in. Settings often have keys in them.
  private static func isKind(_ glob: String) -> Bool {
    guard let found = glob.wholeMatch(of: #/(?:(?:[\w\-]+|\*\*)\/)*\*?[\w\-]*\.(?:([A-Za-z0-9]{1,10})|\{([A-Za-z0-9,]{1,60})\})/#) else { return false }
    return (found.1 ?? found.2 ?? "").split(separator: ",").allSatisfy { kinds.contains($0.lowercased()) }
  }
  private static let kinds = Set(
    "swift m mm h hh hpp c cc cpp cs rs go py pyi rb js jsx mjs cjs ts tsx mts cts vue svelte astro java kt kts scala php dart lua r jl ex exs erl hs clj sql md mdx markdown rst tex html htm css scss sass less svg graphql proto strings xcstrings metal glsl wgsl".split(separator: " ").map(String.init))
  /// What a command may open: every word that isn't an option, and what stands after “=”. Nil when that can't be told.
  private static func opened(_ args: ArraySlice<Word>, hasPattern: Bool = false) -> [String]? {
    // “-f/etc/x” has a file in it. For “cut” this one is a sign.
    guard !args.contains(where: { $0.isOption && !$0.text.hasPrefix("--") && $0.text != "-d/" && ($0.text.contains("/") || $0.text.contains("~")) }) else { return nil }
    var words = args.filter { !$0.isOption && $0.text != "-" && ($0.isQuoted || Double($0.text) == nil) }
    if hasPattern, let first = words.first {
      guard first.isQuoted || !first.text.hasPrefix("~") && !first.text.hasPrefix("/") else { return nil }
      words.removeFirst()
    }
    let values = args.filter { $0.isOption && !$0.text.hasPrefix("--exclude=") && !$0.text.hasPrefix("--exclude-dir=") }.compactMap { $0.text.split(separator: "=", maxSplits: 1).dropFirst().first.map(String.init) }
    return words.map(\.text) + values
  }
  /// Names with a dot in front that nobody hides anything in.
  private static let tame: Set<String> = [
    ".", ".gitignore", ".gitattributes", ".github", ".editorconfig", ".swiftlint.yml", ".swift-format", ".swiftformat", ".swift-version", ".prettierrc", ".prettierignore", ".eslintrc.json", ".eslintrc.js", ".eslintignore", ".nvmrc", ".node-version",
    ".python-version", ".build", ".next",
  ]
  /// In the project's folder, as far as a name can say that: not from the home folder or the root, nothing above it,
  /// nothing hidden and no key.
  private static func isInside(_ text: String) -> Bool { isInside(text, isFile: true) }
  private static func isInside(_ text: String, isFile: Bool) -> Bool {
    guard !text.hasPrefix("~"), !text.hasPrefix("/"), !text.hasPrefix("=") else { return false }
    return text.split(whereSeparator: { "/:=".contains($0) }).allSatisfy { !$0.hasPrefix(".") || tame.contains(String($0)) } && !isKey(text, isFile: isFile)
  }
  /// In a search “refreshToken” is only a word. In the name of a file it says that there is one in it.
  private static func isKey(_ text: String, isFile: Bool = false) -> Bool {
    holds(text) || (isFile || text.contains(where: "./".contains)) && holds(text.replacing(#/([a-z0-9])([A-Z])/#) { $0.1 + "_" + $0.2 }.replacing(#/([A-Z])([A-Z][a-z])/#) { $0.1 + "_" + $0.2 })
  }
  private static func holds(_ name: String) -> Bool {
    func has(_ pattern: String) -> Bool { name.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
    let isCode = kinds.contains(name.lowercased().split(separator: ".").last.map(String.init) ?? "")
    // Also “master.key.bak”.
    if has(#"\.(?:key|keystore|jks|kdbx?|ovpn|pem|p12|p8|pfx|ppk|asc|gpg|age|agekey|mobileprovision|env|vars|tfvars|tfstate|htpasswd)(?:$|[.~])"#) { return true }
    if has(#"(?:^|[/:=])(?:wp-config|(?:local|keystore|signing)\.properties|appsettings|database\.ya?ml|google-services|googleservice-info|kubeconfig|\.?htpasswd|rootkey|id_(?:rsa|dsa|ecdsa|ed25519)(?:$|[^a-z]))"#) { return true }
    // “env.production” is one of those too, and “env.ts” is code.
    if has(#"(?:^|[/:=])env\.[\w.-]+$"#), !isCode { return true }
    // “auth.json” or “serviceAccount*.json” holds one. “auth.ts” is only about them.
    return has(#"(?:^|[^a-z])(?:cred\w*|(?:private|secret|api|access|ssh|gpg|aws|deploy|signing|encryption|master|license)(?:keys?|tokens?)|service[-_]?accounts?|\w*adminsdk|keys?|auth|tokens?|secrets?|passwords?|passwd)(?:$|[^a-z])"#) && !isCode
  }
  /// What the card of a tool says it would look at, as far as that is a file. A list or an object stands there as JSON.
  static func isOpen(_ text: String) -> Bool {
    // “\\u002fUsers” and “%2FUsers” are “/Users” as well, also one inside the other.
    var form = text
    for _ in 0..<4 {
      guard opens(form) else { return false }
      let next = decoded(form)
      if next == form { return true }
      form = next
    }
    return false
  }
  private static func decoded(_ text: String) -> String {
    text.replacing(#/\\u\{?([0-9A-Fa-f]{2,6})\}?|\\x([0-9A-Fa-f]{2})|%([0-9A-Fa-f]{2})/#) { found in
      let digits = found.1.map { $0.count > 4 && !found.0.contains("{") ? $0.prefix(4) : $0 } ?? found.2 ?? found.3 ?? ""
      let sign = UInt32(digits, radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? " "
      return sign + (found.1.map { String($0.dropFirst(digits.count)) } ?? "")
    }
  }
  private static func opens(_ text: String) -> Bool {
    // “$HOME/…” stands for another folder.
    guard text.range(of: #"\$[A-Za-z_{(]"#, options: .regularExpression) == nil else { return false }
    // Whatever quote or bracket stands around a path, it begins behind that. In JSON a slash may have a backslash.
    return text.replacingOccurrences(of: "\\/", with: "/").split { !$0.isLetter && !$0.isNumber && !"/.~_-:=@+%#?&$*!^".contains($0) }.map(String.init).allSatisfy { word in
      guard !isKey(word) else { return false }
      // “path=/Users/…” and “file:///Users/…” name a file as well, and “https://…” a page.
      if word.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) != nil { return isInside(word, isFile: false) }
      return word.split { !$0.isLetter && !$0.isNumber && !"/.~_-".contains($0) }.map { String($0.drop { "-_".contains($0) }) }.allSatisfy {
        // “.swift” alone is a kind of file.
        !$0.contains("/") && !$0.hasPrefix(".") && !$0.hasPrefix("~") || $0.hasPrefix(".") && kinds.contains($0.dropFirst().lowercased()) || isInside($0, isFile: false)
      }
    }
  }
  /// Another folder below the home folder, but none of macOS's own and nothing hidden.
  private static func isFolder(_ text: String) -> Bool {
    guard let start = text.prefixMatch(of: #/(?:\/Users\/[^\/]+|~)\/(?!Library(?:\/|$))/#) else { return false }
    let names = text[start.range.upperBound...].split(separator: "/")
    return !names.isEmpty && names.allSatisfy { !$0.hasPrefix(".") }
  }
  /// Every option is one of these. A value stands after “=” or as the next word.
  private static func uses(_ args: ArraySlice<Word>, _ flags: Set<String>, values: Set<String> = [], words: (String) -> Bool = { _ in false }) -> Bool {
    var rest = args
    while let word = rest.popFirst() {
      if word.isOption {
        if flags.contains(word.text) { continue }
        let pair = word.text.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard values.contains(pair[0]), let value = pair.count == 2 ? pair[1] : rest.popFirst().flatMap({ $0.isOption ? nil : $0.text }) else { return false }
        // Another project may be built, but what comes out of it stays in this one or where nobody keeps anything.
        let writes = ["--scratch-path", "--build-path", "-derivedDataPath", "-resultBundlePath"].contains(pair[0])
        guard stays(value) || (writes ? value.range(of: #"^/(?:private/)?tmp/(?!.*\.\.)[\w.-]"#, options: .regularExpression) != nil : isFolder(value)) else { return false }
        continue
      }
      guard words(word.text) else { return false }
    }
    return true
  }
  private static func uses(_ args: [Word], _ flags: Set<String>, values: Set<String> = [], words: (String) -> Bool = { _ in false }) -> Bool {
    uses(args[...], flags, values: values, words: words)
  }
  /// In this folder, whatever it is a name for.
  private static func stays(_ text: String) -> Bool { !text.isEmpty && !text.hasPrefix("/") && !text.hasPrefix("~") && !text.split(separator: "/").contains("..") }
  /// The name of a file, a folder or a test, and not an address or a setting.
  private static func isPath(_ text: String) -> Bool {
    (stays(text) || isFolder(text)) && !text.contains("://") && !text.contains("=") && text.range(of: #"^[\w./~@][^\n]*$"#, options: .regularExpression) != nil
  }
  private static let bareLog =
    #"^(?:-\d+|-n\d*|-i|--(?:oneline|graph|decorate|no-decorate|all|stat|shortstat|name-only|name-status|no-merges|merges|reverse|first-parent|abbrev-commit)|--(?:format|pretty|since|until|after|before|author|date|max-count|grep|decorate)=.*)$"#
  private static func git(_ args: [Word], isAway: Bool) -> Bool {
    var (rest, isAway) = (args[...], isAway)
    // Another folder is like “cd” first. Any other setting before the command could start a program.
    while let word = rest.first, word.isOption {
      if word.text == "--no-pager" {
        rest.removeFirst()
      } else if word.text == "-C", rest.count > 2, let folder = rest.dropFirst().first?.text, isInside(folder) || isFolder(folder) {
        isAway = isAway || !isInside(folder)
        rest.removeFirst(2)
      } else {
        return false
      }
    }
    guard let what = rest.popFirst()?.text else { return false }
    let texts = rest.map(\.text)
    // In another folder only what shows nothing that is in its files.
    if isAway, ["diff", "show", "blame", "grep"].contains(what) || what == "log" && !rest.filter(\.isOption).allSatisfy({ $0.text.range(of: bareLog, options: .regularExpression) != nil })
      || what == "status" && texts.contains(where: { $0.hasPrefix("--v") || $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.contains("v") }) { return false }
    // These write a file, start a program or read files from anywhere. Git also takes the first letters of a long option.
    let isTame = !texts.contains { ($0.hasPrefix("--o") && $0 != "--oneline") || $0.hasPrefix("--ext") || $0.hasPrefix("--textconv") || $0.hasPrefix("-O") || $0.hasPrefix("--no-i") } && opened(rest)?.allSatisfy(isInside) == true
    switch what {
    case "status", "diff", "log", "show", "rev-parse", "ls-files", "ls-tree", "blame", "describe", "shortlog", "rev-list", "merge-base", "show-ref", "for-each-ref", "check-ignore", "count-objects": return isTame
    // A file's own number shows it whatever it is called, so only what kind it is and how large.
    case "cat-file": return texts.count == 2 && ["-t", "-s", "-e"].contains(texts[0]) && isTame
    case "grep":
      // “-O” opens what it finds in a program, also in the middle of other letters.
      let found = given(
        rest, "0123456789EFGHILPWabchilnopqrvwz", values: "ABCem",
        long: [
          "line-number", "ignore-case", "word-regexp", "fixed-strings", "extended-regexp", "basic-regexp", "perl-regexp", "files-with-matches", "files-without-match", "name-only", "count", "heading", "break", "column", "cached", "show-function", "function-context", "and", "or", "not",
          "all-match", "color", "no-color", "null", "quiet", "text", "invert-match", "full-name", "only-matching",
        ], longValues: around.union(["color", "max-depth", "threads"]))
      return found.flatMap(searched) != nil
    case "branch", "tag":
      let lists = texts.contains("--list") || texts.contains("-l")
      return uses(rest, ["-a", "-r", "-v", "-vv", "--list", "-l", "--show-current", "--all", "--remotes"], values: ["--sort", "--format", "--contains", "--merged", "--no-merged"]) { _ in lists }
    case "remote": return texts.isEmpty || texts == ["-v"] || (texts.count == 2 && texts[0] == "get-url")
    case "stash", "worktree": return texts.first == "list" && texts.count == 1
    case "reflog": return texts.allSatisfy { $0.range(of: #"^-(?:n )?\d+$"#, options: .regularExpression) != nil }
    default: return false
    }
  }
  private static func swift(_ args: [Word]) -> Bool {
    let rest = args.dropFirst()
    switch args.first?.text {
    case "build", "test":
      return uses(
        rest, ["-v", "--verbose", "-q", "--quiet", "--parallel", "--no-parallel", "--skip-build", "--build-tests", "--enable-code-coverage", "--show-bin-path", "--disable-automatic-resolution", "--list-tests"],
        values: ["-c", "--configuration", "--filter", "--skip", "--product", "--target", "--package-path", "--scratch-path", "--build-path", "-j", "--jobs", "--num-workers"])
    case "package": return ["describe", "show-dependencies", "dump-package"].contains(rest.first?.text) && uses(rest.dropFirst(), [], values: ["--type", "--format"])
    case "format": return rest.first?.text == "lint" && uses(rest.dropFirst(), ["-r", "--recursive", "-s", "--strict", "-p", "--parallel"], words: isPath)
    default: return false
    }
  }
  private static func xcode(_ args: [Word]) -> Bool {
    // A setting can name another compiler, so only these.
    let settings = #"^(?:CODE_SIGNING_ALLOWED|CODE_SIGNING_REQUIRED|ONLY_ACTIVE_ARCH|COMPILER_INDEX_STORE_ENABLE|ENABLE_TESTABILITY|SWIFT_TREAT_WARNINGS_AS_ERRORS)=(?:YES|NO)$|^CODE_SIGN_IDENTITY=-?$"#
    return uses(
      args.filter { $0.text.range(of: #"^-(?:only|skip)-testing:"#, options: .regularExpression) == nil }, ["-list", "-version", "-showBuildSettings", "-showsdks", "-showdestinations", "-quiet", "-json", "-verbose"],
      values: ["-project", "-workspace", "-scheme", "-target", "-configuration", "-destination", "-derivedDataPath", "-sdk", "-arch", "-resultBundlePath", "-testPlan", "-jobs", "-enableCodeCoverage", "-parallel-testing-enabled"]
    ) { ["build", "test", "analyze", "build-for-testing", "test-without-building"].contains($0) || $0.range(of: settings, options: .regularExpression) != nil }
  }
  /// The project's own scripts, as long as their name says that they build or test.
  private static func script(_ name: String, _ args: [Word]) -> Bool {
    var rest = args[...]
    while let text = rest.first?.text, ["--silent", "-s"].contains(text) { rest.removeFirst() }
    guard var what = rest.popFirst()?.text else { return false }
    if what == "run" || what == "run-script" {
      guard let script = rest.popFirst()?.text else { return false }
      what = script
    } else if name == "npm" || name == "bun" {
      // “bun build” is its own command, and npm knows only this one without “run”.
      guard what == "test" || what == "t" else { return false }
    }
    guard what == "t" || (what.range(of: #"^(?:build|test|tests|lint|typecheck|type-check|types|check|tsc|coverage|format:check|prettier:check)(?:[:-][\w:-]+)?$"#, options: .regularExpression) != nil && what.range(of: "fix|write|deploy|publish|release|watch|push|clean|update", options: .regularExpression) == nil) else { return false }
    return uses(
      rest, ["--", "--run", "--watch=false", "--watchAll=false", "--coverage", "--silent", "--verbose", "--runInBand", "-i", "--ci", "--passWithNoTests", "--noEmit", "--bail", "--quiet"],
      values: ["-t", "--testNamePattern", "--testPathPattern", "--testPathPatterns", "--grep", "-g", "--project", "--maxWorkers"], words: isPath)
  }
  private static func cargo(_ args: [Word]) -> Bool {
    guard let what = args.first?.text else { return false }
    if what == "fmt" { return args.contains { $0.text == "--check" } && uses(args.dropFirst(), ["--check", "--all", "--"]) }
    guard ["build", "b", "check", "c", "test", "t", "clippy", "tree", "metadata"].contains(what) else { return false }
    return uses(
      args.dropFirst(),
      ["--release", "-r", "--all", "--workspace", "--all-targets", "--all-features", "--no-default-features", "--lib", "--bins", "--tests", "--examples", "--doc", "-q", "--quiet", "-v", "--verbose", "--locked", "--offline", "--frozen", "--no-run", "--no-fail-fast", "--nocapture", "--"],
      values: ["-p", "--package", "--features", "-F", "--bin", "--test", "--example", "--profile", "-j", "--jobs", "--message-format", "-D", "-W", "-A", "--exclude", "--test-threads", "--format-version"], words: isPath)
  }
  private static func pytest(_ args: some Collection<Word>) -> Bool {
    uses(
      Array(args), ["-q", "-v", "-vv", "-x", "-s", "--lf", "--ff", "--co", "--collect-only", "--no-header", "-ra", "-rA", "-rf", "--disable-warnings"], values: ["-k", "-m", "--tb", "--maxfail", "-n", "--durations"], words: isPath)
  }

  // MARK: Tools and files

  /// A tool of another app whose name says that it only looks something up.
  static func tool(_ name: String) -> Bool {
    // get_event, getEvent and get-event, also with the name of the app in front: calendar.get_event.
    let bare = name.split(whereSeparator: { ".:/".contains($0) }).last.map(String.init) ?? name
    let words = bare.replacing(#/([a-z0-9])([A-Z])/#) { $0.1 + "_" + $0.2 }.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    guard let first = words.first, ["get", "list", "read", "search", "find", "view", "describe", "show", "lookup"].contains(first) else { return false }
    if words == ["search", "code"] { return true }
    // A query could be any SQL, and “get_or_create” does more than look.
    return !words.dropFirst().contains { word in
      ["and", "or", "then", "sql", "set", "add", "new", "make", "run", "call", "start", "stop", "open", "apply", "move", "copy", "join", "leave", "mark", "put", "patch", "save", "sync", "import", "export", "rename", "url", "link", "code", "codes", "script", "query", "clipboard", "pasteboard", "pin", "otp", "totp", "mfa", "jwt", "bearer", "oauth", "ssh", "ssn", "iban", "cvv", "passport", "verification", "autofill", "connection", "signed", "presigned", "card", "cards", "bank",
        "click", "tap", "drag", "append", "pop", "drop", "clear", "flush", "undo", "redo", "restore", "rollback", "pause", "resume", "mute", "lock", "unlock", "unsubscribe", "grant", "accept", "reject", "confirm"].contains(word)
        // What programs know about where they run often has keys in it.
        || word.range(of: "^(?:envs?|environments?|vars?|variables?|dsn|auth|login|cookies?|vaults?)$|^(?:creat|updat|writ|replac|execut|insert|delet|remov|edit|modif|merg|send|upload|post|publish|deploy|invit|shar|approv|archiv|cancel|clos|assign|schedul|purchas|buy|pay|order|book|install|enabl|disabl|chang|token|secret|password|credential|certificat|key)", options: .regularExpression) != nil
    }
  }
  /// SQL that does more than look something up.
  static func alters(_ text: String) -> Bool {
    text.range(of: #"^\s*(?:insert|update|delete|alter|drop|create|grant|revoke|truncate|merge|replace|call|do|copy|exec|vacuum|attach|pragma)\b|\b(?:insert\s+into|update\s+\S+\s+set|delete\s+from|(?:alter|drop|create|truncate)\s+(?:\w+\s+){0,3}(?:table|view|index|database|schema|user|role|function|trigger|sequence|type|extension)|into\s+(?:out|dump)file)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
  }
}
