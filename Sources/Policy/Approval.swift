import Foundation

/// What another app or macOS asks, and whether Swoop may say yes to it for the person.
///
/// What is on the screen is never an order. It only decides whether the one yes the person set up fits here,
/// and when in doubt it doesn't.
public enum Approval {
  /// A question with its buttons. `text` is everything it says apart from them.
  public struct Question: Equatable, Sendable {
    public var text: [String]
    public var buttons: [String]
    public init(text: [String], buttons: [String]) { (self.text, self.buttons) = (text, buttons) }
    public var words: String { text.joined(separator: "\n") }
  }
  /// Yes to this one time. Anything that says yes for later too is left to the person.
  private static let once: Set<String> = ["allow", "allow once", "allow this time", "approve", "approve once", "yes", "yes proceed", "yes run it", "run", "run once", "accept", "yes allow", "yes approve", "allow one time"]
  private static let no: Set<String> = ["deny", "decline", "reject", "no", "cancel", "don t allow", "dont allow", "skip", "not now", "deny once", "refuse", "dismiss"]
  static func plain(_ label: String) -> String {
    // “Allow ⏎” and “Yes (y)” show their key too.
    let bare = label.replacingOccurrences(of: #"\((?:[a-z]|esc|enter|return)\)|[⏎↩↵⌤⌘⌥⇧⌃⎋]+[a-z0-9]?$"#, with: " ", options: [.regularExpression, .caseInsensitive])
    return Rules.normal(bare).replacingOccurrences(of: #" (?:enter|return|esc|escape)$"#, with: "", options: .regularExpression)
  }
  public static func isYes(_ label: String) -> Bool { once.contains(plain(label)) }
  /// Any kind of yes, also one that counts for longer. It marks a question, and Swoop may still leave it.
  public static func offers(_ label: String) -> Bool {
    isYes(label) || plain(label).range(of: #"^(?:always )?(?:allow|approve|yes)\b"#, options: .regularExpression) != nil
  }
  public static func isNo(_ label: String) -> Bool {
    let text = plain(label)
    return no.contains(text) || text.hasPrefix("no and tell") || text.hasPrefix("no tell")
  }
  static func hides(_ label: String) -> Bool {
    plain(label) != "learn more" && plain(label).range(of: #"^(?:show|view|see|expand|read)\b(?!.*\bless\b)|\bmore\b|\bdetails?\b|\bfull (?:command|text|diff)\b|\blines?$"#, options: .regularExpression) != nil
      || label.trimmingCharacters(in: .whitespaces).range(of: #"^(?:…|\.{3}|\+ ?\d+)$"#, options: .regularExpression) != nil
  }
  /// The button for one yes. Nil unless there is exactly one, and a no beside it.
  public static func yes(_ question: Question) -> Int? {
    let found = question.buttons.indices.filter { isYes(question.buttons[$0]) }
    // “Show more” means that some of it can't be read, and that could be the part that matters.
    guard found.count == 1, question.buttons.count <= 8, question.buttons.contains(where: isNo), !question.buttons.contains(where: hides) else { return nil }
    return found[0]
  }

  /// Whether it asks something. ChatGPT's own cards say what they are first, and then maybe only a reason.
  public static func asks(_ question: Question) -> Bool {
    let all = question.words
    return all.contains("?") && all.count > 7 || question.text.count > 1 && labels.contains(flat(question.text[0]))
  }
  static let labels: Set<String> = ["Terminal", "Ask permission", "Edit files", "Internet access", "Permissions"]
  static func flat(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

  /// Why the person decides this themself. Nil only when it is known to be harmless.
  public static func risk(_ question: Question) -> String? {
    danger(question) ?? (question.buttons.contains(where: hides) ? "part of it is folded away" : question.buttons.contains { !isKnown($0) } ? "it has a button I don’t know" : doubt(question))
  }
  /// What may stand next to the answers. On any other button could be what a tool would read or change.
  private static func isKnown(_ label: String) -> Bool {
    isYes(label) || isNo(label) || ["approval options", "copy", "copy command", "copy code", "learn more", "collapse", "show less", "close"].contains(plain(label))
  }
  /// Only the questions ChatGPT's own app puts together, taken apart the same way. Anything else in it, or in
  /// another order, and it is for the person.
  private static func doubt(_ question: Question) -> String? {
    let text = question.text.filter { !flat($0).isEmpty }
    let words = text.map(flat)
    if let command = text.last, asksToRun(words.dropLast()) { return Harmless.command(command) ? nil : "I don’t know that this command is harmless" }
    // It shows the name of each file, and not that the edit moves one somewhere else as well.
    if words.prefix(2).contains(where: { $0.hasPrefix("Allow ChatGPT to edit the following file") }) { return "its card doesn’t show whether a file is also moved" }
    // The question about a tool comes in its own pieces: the app, “Allow <app> to run”, the tool, and “tool?”. What
    // stands below that was written by ChatGPT or by the app.
    guard words.count > 3, words[1] == "Allow " + words[0] + " to run", words[3] == "tool?", !labels.contains(words[0]) else { return "I don’t know this kind of question" }
    guard !isClosed(words[0]), !ActionPolicy.holdsPasswords("", name: words[0]), words[0].range(of: #"\b(?:vaults?|secrets?|infisical|doppler|keeper|akeyless)\b"#, options: [.regularExpression, .caseInsensitive]) == nil else { return "it is about a password or a key" }
    guard words[2].wholeMatch(of: #/[A-Za-z][\w.:\/\-]{1,80}/#) != nil, Harmless.tool(words[2]), !words.contains(where: { $0.contains("://") }), !words.dropFirst(2).contains(where: { $0.hasPrefix("Allow ") }) else { return "it could change something" }
    let details = words.dropFirst(4)
    if details.contains(where: Harmless.alters) { return "it could change something" }
    return details.allSatisfy(Harmless.isOpen) ? nil : "I don’t know that what it reads is harmless"
  }
  /// The command is the last thing on its card, as one text. Before it stands a label, and the usual question
  /// or, below “Terminal”, one that ChatGPT wrote itself.
  private static func asksToRun(_ head: ArraySlice<String>) -> Bool {
    if head.first == "Terminal", head.count == 2 { return true }
    let ask = head.first == "Terminal" || head.first == "Ask permission" ? head.dropFirst() : head
    return ask.joined(separator: " ").range(of: #"^(?:Allow ChatGPT|Do you want [^?]{1,60}) to run this command\?$"#, options: .regularExpression) != nil
  }
  /// What makes any question one for the person, whatever kind it is.
  public static func danger(_ question: Question) -> String? {
    let raw = question.words
    guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "it doesn’t say what it is about" }
    // Too long to judge, so a danger at the end can't hide behind harmless words.
    guard raw.count < 6000 else { return "it is too long to judge" }
    // A command may come in many small pieces, and a tool may be called send_email or sendEmail.
    let spaced = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    let apart = spaced.replacing("_", with: " ").replacing(#/([a-z0-9])([A-Z])/#) { $0.1 + " " + $0.2 }
    let forms = [raw, spaced, apart, question.text.joined()].map { $0.lowercased().replacingOccurrences(of: "’", with: "'") }
    func has(_ pattern: String) -> Bool { forms.contains { $0.range(of: pattern, options: .regularExpression) != nil } }
    for (why, pattern) in risks where has(pattern) { return why }
    // “Run this command?” without the command isn't enough to say yes.
    let shown = question.text.filter { $0.contains(where: \.isLetter) && !labels.contains(flat($0)) }
    if has(#"\b(?:this command|following files?|this (?:action|edit|change|tool))\b"#) || flat(question.text[0]) == "Ask permission", shown.count < 2 { return "it doesn’t show what it would do" }
    return nil
  }
  /// The app that ChatGPT wants to use, and the smallest yes for that, which counts for the conversation.
  public static func use(_ question: Question) -> (app: String, button: Int)? {
    // On a card about a command, those words would be ChatGPT's own.
    guard !["Terminal", "Edit files", "Internet access"].contains(question.text.lazy.map(flat).first { !$0.isEmpty } ?? ""),
      let found = question.text.lazy.compactMap({ $0.wholeMatch(of: #/Allow ChatGPT to use (.{1,60})\?/#) }).first
    else { return nil }
    let yes = question.buttons.indices.filter { ["allow this conversation", "allow for this chat", "allow for this conversation"].contains(plain(question.buttons[$0])) }
    guard yes.count == 1, question.buttons.contains(where: isNo) else { return nil }
    return (String(found.1), yes[0])
  }
  private static let risks: [(String, String)] = [
    ("ChatGPT itself calls it risky", #"elevated risk|high risk"#),
    ("it is about Claude or Swoop", #"\b(?:claude|anthropic|swoop)\b|local\.swoop"#),
    ("it needs administrator rights", #"\bsudo\b|\bdoas\b|administrator|\broot\b(?! (?:folder|directory|of the))|privileg|\bsu -|setuid"#),
    ("it is about a password or a key", #"password|passcode|passphrase|passkey|\bsecrets?\b|api[ _-]?keys?|access[ _-]?tokens?|\btokens?\b|credential|keychain|private key|\.env\b|\.ssh\b|\bid_(?:rsa|ed25519)\b|\.pem\b|\.netrc|\.aws\b|\.gnupg\b|\.kube\b|\.npmrc\b|\.pypirc\b|\.docker\b|\.config/gh\b|\bhosts\.ya?ml\b|\.p(?:12|8|fx)\b|\bcookies?\b|_history\b|\bwallet|recovery (?:key|code)|seed phrase|two-factor|2fa\b"#),
    ("it deletes something", #"\brm\b|\brmdir\b|\bunlink\b|\bshred\b|\bdel\b|delet|\berase|\bwipe|\btrash|\bremov(?:e|es|ing)\b|\bdestroy|\btruncate\b|\bdrop (?:table|database|schema)|\bpurge|\bprune\b|-delete\b|\bfind .*-exec\b"#),
    ("it throws work away or rewrites history", #"git (?:reset|clean|restore|checkout --|rebase|filter-|stash (?:drop|clear)|branch -d)|--hard\b|--force|\b(?:git|rm|ln|mv|cp)\b[^;|&\n]*\s-[a-z]*f\b|\bforce\b|overwrit|\bmkfs|\bdd if=|\bdiskutil\b|\breset\b"#),
    ("it sends or publishes something", #"\bgit push\b|\bpush(?:es|ing)?\b|\bpublish|\bdeploy|(?<!--|-c |-configuration |configuration=)\brelease\b|\bsend(?:s|ing)?\b|\be-?mails?\b|\bmessage (?:to|someone)|\bpost(?:s|ing)?\b(?!gres)|\bupload|\b(?:allow|start) sharing\b|\bshar(?:e|es|ing) (?:this|the|your|it|them|with)\b|anyone with (?:the|a) link|\btweet|\breply\b|\bcomment(?:s|ing)? on|\bsubmit|\binvite|\bgh (?:pr|issue|release|repo|api)\b|\bscp\b|\brsync\b|\bsftp\b|\bftp\b"#),
    ("it costs money", #"\bpay(?:s|ing|ment)?\b|\bbuy|\bpurchas|\border(?:s|ing)?\b(?! by)|\bcheckout\b(?! -)|\bsubscri|[$€£]\s?\d|\bcredit card|\bdonat|\btransfer"#),
    ("it installs or downloads something", #"\binstall|\buninstall|\bbrew\b|\bnpx\b|\bnpm (?:i|ci|add|exec|update)\b|\bpnpm (?:add|dlx|up)|\byarn (?:add|dlx)|\bbunx\b|\buvx\b|\bpipx?\b|\buv (?:add|pip|tool)|\bcargo add|\bgem\b|\bgo get|\bapt(?:-get)?\b|\bcurl\b|\bwget\b|\bdownload|\bgit clone\b|\bupgrade|\.pkg\b|\.dmg\b|\bopen .*\.app\b"#),
    ("it puts a command together from parts", #"\$\(|`[^`\n]{0,200}`\s*[;|&]|\$\{|[a-z]\\[a-z]|\bxargs\b|\balias\b|\bsource\s|\b[a-z_]+=\S+\s*[;&]"#),
    ("it runs hidden or built-up commands", #"\beval\b|\bbase64\b|\bosascript\b|\bxattr\b|\|\s*(?:ba|z)?sh\b|\b(?:ba|z)?sh -c\b|\bpython3? -c\b|\bnode -e\b|\bperl -e\b|\bruby -e\b|<\(|\bexec\b|\bnohup\b|\bcrontab\b|\blaunchctl\b|\blaunchagents?\b"#),
    ("it changes settings or security", #"\bchmod\b|\bchown\b|\bcsrutil\b|\bspctl\b|\btccutil\b|\bdefaults (?:write|delete|import)|\bscutil\b|\bnetworksetup\b|\bpmset\b|\bnvram\b|\bsecurity (?:add|delete|set|unlock|find|dump|export|import)|system settings|\bfirewall\b|\bpermissions?\b.{0,30}\b(?:always|all|full)\b|full (?:disk )?access|danger|outside (?:of )?(?:the )?(?:sandbox|workspace|project)|without (?:a )?sandbox|unsandboxed|\.zshrc|\.bash|\.zprofile|/etc/|/library/|/system/|/usr/|config\.toml|\bcodex\b.{0,20}\bconfig|approval[ _-]?policy|\bchange its settings\b|\.codex\b|\.agents\b|\bagents\.md\b|\bhooks\.json\b|\.git/|\.gitconfig\b|\.cursor\b|\.vscode\b|\.mcp\.json\b|\.z(?:shenv|login|logout)\b|\.profile\b"#),
    ("it connects to the internet", #"\bconnect to\b|\binternet access\b|\bnetwork access\b"#),
    ("it stops something", #"\bkill(?:all)?\b|\bpkill\b|\bshutdown\b|\breboot\b|\bhalt\b|\brestart\b|\bquit\b|\bterminate"#),
    ("it says yes for later too", #"\balways allow\b|don't ask again|for (?:the rest of )?this session|\bpermanently\b"#),
  ]

  /// What macOS asks for an app.
  public enum Kind: String, Codable, CaseIterable, Sendable {
    case files, network, control, data, notifications
    // Only for somebody who ticked them in their controls note.
    case camera, microphone, screen, photos, contacts, calendar, location, apps, other
    public var title: String {
      switch self {
      case .files: return "open files in your folders"
      case .network: return "find devices on your network"
      case .control: return "control another app"
      case .data: return "read data from other apps"
      case .notifications: return "send you notifications"
      case .camera: return "use the camera"
      case .microphone: return "use the microphone"
      case .screen: return "record the screen and the Mac’s sound"
      case .photos: return "see your photos"
      case .contacts: return "see your contacts"
      case .calendar: return "see your calendar and reminders"
      case .location: return "know where you are"
      case .apps: return "change or delete other apps"
      case .other: return "use Bluetooth, speech recognition, Apple Music, motion, Focus and Home"
      }
    }
  }
  public struct Pop: Equatable, Sendable {
    public let app: String
    public let kind: Kind
    /// The app it wants to control.
    public var target: String?
  }
  /// Apps nobody can say yes for ahead of time: those that run any command, and Swoop, Claude and macOS itself.
  public static func isClosed(_ app: String) -> Bool {
    let name = Rules.normal(app)
    return [
      "swoop", "terminal", "iterm", "iterm2", "ghostty", "warp", "kitty", "wezterm", "alacritty", "hyper", "tabby", "script editor", "automator", "shortcuts", "keyboard maestro", "hammerspoon", "raycast", "alfred", "cursor", "code", "visual studio code",
      "vscodium", "windsurf", "zed", "bash", "zsh", "sh", "fish", "osascript", "python", "python3", "node", "ruby", "perl", "deno", "bun", "sshd keygen wrapper", "system settings", "system preferences", "system events", "installer", "activity monitor", "disk utility", "keychain access", "passwords",
    ].contains(name) || ["claude", "warp ", "code ", "cursor ", "zed ", "iterm", "visual studio code"].contains(where: name.hasPrefix) || name.contains("anthropic")
  }
  /// The app and what it wants, when this is one of the few kinds that may be approved without the person.
  /// Everything else is nil: camera, microphone, screen, input, passwords, contacts, location and opening
  /// downloaded apps.
  public static func pop(_ question: Question) -> Pop? {
    let text = question.words.replacingOccurrences(of: "”", with: "\"").replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "’", with: "'")
    let low = text.lowercased()
    for never in [
      "password", "administrator", "microphone", "camera", "record", "screen", "keystroke", "input monitoring", "accessibility", "contacts", "calendar", "reminders", "photo", "location", "bluetooth", "speech",
      "home data", "homekit", "health", "full disk", "administer", "modify apps", "update or delete other", "downloaded", "malicious", "developer cannot be verified", "can't be opened", "install", "extension", "helper",
      "login item", "vpn", "proxy", "certificate", "keychain", "claude", "anthropic", "swoop", "system events", "terminal", "system settings", "messages", "mail", "passkey", "passwords",
    ] where low.contains(never) { return nil }
    var names = [String]()
    for found in text.matches(of: #/"([^"\n]{1,80})"/#) where !names.contains(String(found.1)) { names.append(String(found.1)) }
    guard let app = names.first, !names.contains(where: isClosed) else { return nil }
    let kind: Kind
    // Only its first sentence is macOS's own. What comes after that is what the maker of the app wrote.
    func says(_ words: String) -> Bool { low.range(of: #"^\s*"[^"\n]{1,80}" (?:"# + words + ")", options: .regularExpression) != nil }
    if says("would like to access (?:files in your (?:documents|desktop|downloads) folder|files on a (?:network|removable) volume|files managed by)") {
      kind = .files
    } else if says("would like to find (?:and connect to )?devices on (?:your )?local network")
      || low.range(of: #"^\s*allow "[^"\n]{1,80}" to find (?:and connect to )?devices on (?:your )?local network"#, options: .regularExpression) != nil
    {
      kind = .network
    } else if says("would like to access data from other apps") {
      kind = .data
    } else if says("wants (?:access )?to control \"") {
      kind = .control
    } else if says("would like to send you notifications") {
      kind = .notifications
    } else {
      return nil
    }
    if kind == .control {
      // Whoever controls another app can do whatever that one may do.
      guard names.count == 2 else { return nil }
      return Pop(app: app, kind: kind, target: names[1])
    }
    return names.count == 1 ? Pop(app: app, kind: kind) : nil
  }
  /// macOS's own words for yes. “OK” counts only here.
  public static func yes(toPop question: Question) -> Int? {
    let found = question.buttons.indices.filter { ["allow", "ok"].contains(plain(question.buttons[$0])) }
    guard found.count == 1, question.buttons.contains(where: { ["don t allow", "dont allow"].contains(plain($0)) }) else { return nil }
    return found[0]
  }
  /// The same for somebody who ticked the kind in their controls note, for any app. It goes by the words macOS itself
  /// uses, so what it doesn't know stays with the person: the administrator password, passkeys and downloaded apps.
  public static func wide(_ question: Question) -> Pop? {
    let text = question.words.replacingOccurrences(of: "”", with: "\"").replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "’", with: "'")
    // What comes after the first line is what the maker of the app wrote.
    let line = text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    let app = #""[^"]{1,80}""#
    for (kind, wish) in wishes {
      let wish = wish.replacingOccurrences(of: "APP", with: app)
      // It has to be the whole line, or an app could put other words into its own name.
      let shape = "^(?:(?:allow " + app + " to|" + app + " (?:would like|wants)(?: access)? to) (?:" + wish + ")|allow " + app + " (?:" + (upgrades[kind] ?? "(?!)") + "))[.?]?$"
      guard line.range(of: shape, options: [.regularExpression, .caseInsensitive]) != nil else { continue }
      var names = [String]()
      for found in line.matches(of: #/"([^"]{1,80})"/#) where !names.contains(String(found.1)) { names.append(String(found.1)) }
      guard let first = names.first, names.count <= 2, !names.contains(where: isClosed) else { return nil }
      if kind == .control, names.count != 2 { return nil }
      return Pop(app: first, kind: kind, target: names.count == 2 ? names[1] : nil)
    }
    return nil
  }
  /// macOS's own words, from its list of these questions in macOS 27, and the older ones.
  private static let wishes: [(Kind, String)] = [
    (.files, "access (?:files in your (?:documents|desktop|downloads) folder|files on a (?:network|removable) volume|files managed by APP|a file used in software development|files on connected cameras and in storage|and write to your external storage device)"),
    (.network, "find (?:and connect to )?devices on (?:your )?local networks?"),
    (.control, #"control APP(?:\. allowing control will provide access to documents and data in APP, and to perform actions within that app)?"#),
    (.data, "access (?:data from other apps|your APP data)"),
    (.notifications, "send you notifications"),
    (.camera, "access (?:the|your) camera"),
    (.microphone, "access (?:the|your) microphone"),
    (.screen, "capture the contents of the system display|record your system audio|record this computer's screen(?: and audio)?"),
    (.photos, "access your (?:photo library|photos)|add photos and videos to your photo library"),
    (.contacts, "access (?:your contacts|(?:all|basic) information for your contacts)"),
    (.calendar, "access your (?:calendars?|reminders)|add events to your calendar"),
    (.location, "use your (?:current )?location"),
    (.apps, "modify apps on your mac"),
    (.other, "use bluetooth|access what is said using speech recognition|access your music, video activity, and media library in apple music|access your motion and fitness activity|share that you have notifications silenced when using focus|access your home data"),
  ]
  private static let upgrades: [Kind: String] = [.photos: "full access to your photo library", .calendar: "full access to your calendar"]
  /// The yes for one of those. “Always Allow” only when the person ticked that.
  public static func yes(toWide question: Question, always: Bool) -> Int? {
    let labels = question.buttons.map(plain)
    guard labels.contains(where: { ["don t allow", "dont allow"].contains($0) }) else { return nil }
    let once = ["allow", "ok", "allow once", "allow while using app", "allow full access", "allow all photos"]
    let order = always ? ["always allow", "allow full access", "allow all photos", "allow while using app", "allow", "ok", "allow once"] : once
    guard let label = order.first(where: labels.contains) else { return nil }
    return labels.filter { $0 == label }.count == 1 ? labels.firstIndex(of: label) : nil
  }
  /// One line for the list of what happened. Long commands are cut, and anything like a secret is left out.
  public static func gist(_ question: Question) -> String {
    let lines = said(question)
    // A question may come in pieces too, with the name of a tool in the middle.
    guard let start = lines.firstIndex(where: opens) ?? lines.firstIndex(where: { $0.contains("?") }) ?? lines.indices.first else { return "a question" }
    // What comes after the question is what it is about. A command may come in many pieces.
    return bare(lines[start...].joined(separator: " "))
  }
  /// Only the question, without the command or whatever else stands below it. No more than this goes to the phone
  /// and into a call.
  public static func topic(_ question: Question) -> String {
    let lines = said(question)
    guard let start = lines.firstIndex(where: opens) ?? lines.indices.first else { return "a question" }
    var text = lines[start]
    // “Allow Garden to run”, “list_plants”, “tool?”
    if opens(text), !text.contains("?"), let end = lines[start...].prefix(8).firstIndex(where: { $0.hasSuffix("?") }), lines[start...end].allSatisfy({ $0.count < 80 }) { text = lines[start...end].joined(separator: " ") }
    if let mark = text.firstIndex(of: "?") { text = String(text[...mark]) }
    return bare(text)
  }
  static func said(_ question: Question) -> [String] { question.text.map(flat).filter { !$0.isEmpty && !labels.contains($0) } }
  static func opens(_ line: String) -> Bool { line.hasPrefix("Allow ") || (line + " ").hasPrefix("Do you want ") }
  private static func bare(_ text: String) -> String { ActionPolicy.sensitive(text) || holdsKey(text) ? "something with a password or a key in it" : String(text.prefix(160)) }
  /// A password or a key in the middle of a command, going by its form: “-pTulip”, “user:tulip@host”, “TOKEN=…”.
  static func holdsKey(_ text: String) -> Bool {
    let signs = [
      #"://[^/\s:@]+:[^/\s@]+@"#, #"(?i)\bbearer\s+\S{6,}"#, #"(?i)\b\w*(?:key|token|secret|passw?o?r?d?|pwd|auth)\w*\s*[=:]\s*\S{3,}"#, #"(?i)--?(?:password|passwd|pass|pwd|token|secret|api-?key|auth)(?:[= ]|$)"#, #"(?:^|\s)-p[^\s-]\S{2,}"#, #"(?i)\bsshpass\b"#,
      #"\b(?:gh[oprsu]_|github_pat_|sk-|sk_|pk_|rk_|xox[abprs]-|AKIA|ASIA|AIza|ya29\.|glpat-|npm_|hf_|eyJ)[\w.-]{8,}"#, #"-----BEGIN "#,
    ]
    return signs.contains { text.range(of: $0, options: .regularExpression) != nil }
  }
}
