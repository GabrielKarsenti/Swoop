import Foundation
import Testing

@testable import Policy

private let dictionary: Set<String> = [
  "tell", "that", "we", "are", "late", "the", "meeting", "with", "is", "at", "noon", "hey", "see", "you", "there", "ok",
  "sounds", "good", "to", "me", "i", "will", "be", "home", "soon", "my", "word", "and", "then", "ask", "about",
]
private func isWord(_ text: String) -> Bool { dictionary.contains(text.lowercased()) }
private struct Typist {
  var habits = Habits()
  var now = 0.0
  var lessons = [Habits.Lesson]()
  mutating func type(_ text: String, in app: String = "com.apple.Notes") {
    for letter in text {
      now += 0.1
      let key = letter == "\n" ? Key("return") : letter == "<" ? Key("delete") : letter == "^" ? Key("left") : nil
      if let lesson = habits.take(.init(app: app, text: String(letter), key: key, time: now), isWord: isWord) { lessons.append(lesson) }
    }
  }
  mutating func press(_ key: String, in app: String) {
    now += 1
    if let lesson = habits.take(.init(app: app, text: "", key: Key(key), time: now), isWord: isWord) { lessons.append(lesson) }
  }
}

@Test func namesTypedOftenAreLearned() {
  var me = Typist()
  me.type("tell Oriole that we are late. ")
  me.type("the meeting with Oriole is at noon. ")
  #expect(me.lessons.isEmpty)
  me.now += 90
  me.type("ask Oriole’s ")
  #expect(me.lessons == [.name("Oriole")])
  me.now += 90
  me.type("then Oriole and Oriole and Oriole ")
  #expect(me.lessons.count == 1)
}

@Test func onlyNamesAreEverLearned() {
  func learned(_ text: String, times: Int = 5, app: String = "com.apple.Notes") -> [Habits.Lesson] {
    var me = Typist()
    for _ in 0..<times {
      me.type(text, in: app)
      me.now += 60
    }
    return me.lessons
  }
  // Codes, passwords and addresses hold numbers or symbols, so the whole word is skipped.
  for text in [
    "my word is Hunter42 ", "my Tr0ub4dor&3 ", "me@Quillfeather.com ", "ask Xkcdqz ", "about QUILLFEATHERS ",
    // Ordinary words, a word that starts a sentence, and small typos in lower case.
    "the Meeting is at noon ", "Quillby is late. ", "tell orioel ", "ask Li ", "ask Abcdefghijklmnopqrstuvwxyz ",
  ] {
    #expect(learned(text).isEmpty, "\(text)")
  }
  #expect(learned("ask Quillby ") == [.name("Quillby")])
  #expect(learned("tell the TUMI ") == [.name("TUMI")] && learned("ask GitHub ") == [.name("GitHub")])
  // Nothing is read in a terminal.
  #expect(learned("ask Quillby ", app: "com.apple.Terminal").isEmpty)
  // The same thing three times in a few seconds isn't a habit.
  var fast = Typist()
  fast.type("ask Quillby ask Quillby ask Quillby ")
  #expect(fast.lessons.isEmpty)
}

@Test func editingInsideAWordCountsForNothing() {
  var me = Typist()
  for _ in 0..<5 {
    // The arrow moves into another word, so “Quillby” may be half of something.
    me.type("ask ^Quillby ")
    me.now += 60
  }
  #expect(me.lessons.isEmpty)
  for _ in 0..<3 {
    me.type("ask Quilx<by ")
    me.now += 60
  }
  #expect(me.lessons == [.name("Quilby")])
}

@Test func shortcutsUsedOftenAreLearned() {
  var me = Typist()
  for _ in 0..<2 { me.press("cmd+shift+o", in: "com.example.chat") }
  me.press("cmd+shift+o", in: "com.example.notes")
  #expect(me.lessons.isEmpty)
  me.press("cmd+shift+o", in: "com.example.chat")
  #expect(me.lessons == [.shortcut(Key("cmd+shift+o")!, app: "com.example.chat")])
  for _ in 0..<5 {
    me.press("cmd+c", in: "com.example.chat")
    me.press("ctrl+c", in: "com.apple.Terminal")
    me.press("cmd+shift+o", in: "com.example.chat")
  }
  #expect(me.lessons.count == 1)
}

@Test func chatStyleComesFromHowMessagesStartAndEnd() {
  func style(_ message: String, count: Int = 12, app: String = "com.apple.MobileSMS") -> [Habits.Lesson] {
    var me = Typist()
    for _ in 0..<count { me.type(message + "\n", in: app) }
    return me.lessons
  }
  let messages = "com.apple.MobileSMS"
  #expect(style("sounds good to me") == [.style(.lowercase, app: messages)])
  #expect(style("Sounds good to me") == [.style(.casual, app: messages)])
  #expect(style("I will be home soon.") == [.style(.formal, app: messages)])
  #expect(style("sounds good to me", count: 11).isEmpty && style("ok good").isEmpty)
  #expect(style("sounds good to me", app: "com.apple.TextEdit").isEmpty)
  var mixed = Typist()
  for n in 0..<30 { mixed.type(n % 2 == 0 ? "sounds good to me\n" : "I will be home soon.\n", in: messages) }
  #expect(mixed.lessons.isEmpty)
}

@Test func lessonsBecomeOneLineInANote() throws {
  let day = Date(timeIntervalSince1970: 1_800_000_000)
  let note = "# Chat\n\n## Shortcuts\n\n- **New chat** · Command N\n\n## Good to know\n\n- **Usage** · here\n"
  let key = try #require(Key("cmd+shift+o"))
  let next = try #require(Vault.shortcut("Open Quickly…", key, in: note, at: day))
  #expect(next.contains("- **New chat** · Command N\n- **Open Quickly** · Command Shift O · seen 2027-01-15\n\n## Good to know"))
  #expect(Vault.shortcut("Open Quickly", key, in: next, at: day) == nil)
  #expect(Vault.shortcut("New Chat", try #require(Key("cmd+n")), in: note, at: day) == nil)
  let empty = try #require(Vault.shortcut("New Chat", key, in: "# App\n", at: day))
  #expect(empty == "# App\n\n## Shortcuts\n\n- **New Chat** · Command Shift O · seen 2027-01-15\n")
  let manner = "# Dictation\n\n## Styles\n\n- **Email** · formal\n"
  let casual = try #require(Vault.style(.lowercase, for: "Messages", in: manner, at: day))
  #expect(Manner(casual).styles["messages"] == .lowercase && Manner(casual).styles["email"] == .formal)
  // What the user set stays.
  #expect(Vault.style(.casual, for: "Email", in: manner, at: day) == nil)
}

@Test func menuShortcutsMatchWhatMacOSReports() throws {
  // macOS leaves Command out of the number, and sets 8 when there is none.
  #expect(try #require(Key("cmd+n")).matches(menuKey: "N", modifiers: 0))
  #expect(try #require(Key("cmd+shift+o")).matches(menuKey: "O", modifiers: 1))
  #expect(try #require(Key("ctrl+cmd+f")).matches(menuKey: "F", modifiers: 4))
  #expect(try !#require(Key("cmd+n")).matches(menuKey: "N", modifiers: 1))
  #expect(try !#require(Key("cmd+n")).matches(menuKey: "N", modifiers: 8))
}
