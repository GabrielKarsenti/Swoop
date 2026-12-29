import Foundation
import Testing

@testable import Policy

private func visiting<T>(_ body: () throws -> T) rethrows -> T { try Visitor.$trial.withValue(true) { try body() } }

@Test func anotherAppGetsNoneOfTheUsersAccess() {
  Access.$trial.withValue(.full) {
    #expect(Access.allows(.freely) && ActionPolicy.allowsApp("com.1password.1password", name: "1Password"))
    visiting {
      #expect(Access.now == [])
      #expect(!ActionPolicy.allowsApp("com.1password.1password", name: "1Password"))
      #expect(!ActionPolicy.allowsApp("com.apple.SecurityAgent", name: "SecurityAgent"))
      #expect(ActionPolicy.hides("Password: tulip-42") && ActionPolicy.hidesBox("Password"))
      #expect(!ActionPolicy.opens(URL(fileURLWithPath: "/etc/hosts")))
      // The person's own dictation goes on as usual.
      Visitor.$aside.withValue(true) { #expect(Access.now == .full && ActionPolicy.allowsApp("com.apple.Terminal", name: "Terminal")) }
    }
    #expect(Access.now == .full)
  }
}
@Test func aTrustedAppGetsTheUsersAccessButCantApproveItself() {
  Access.$trial.withValue(.full) {
    Visitor.$trialTrust.withValue(true) {
      visiting {
        #expect(Access.now == .full && Visitor.isHere && !Visitor.isLimited)
        for bundle in ["com.apple.Terminal", "com.microsoft.VSCode", "com.apple.systempreferences", "com.1password.1password"] {
          #expect(ActionPolicy.allowsApp(bundle, name: "App"), "\(bundle)")
        }
        #expect(ActionPolicy.safeWebsite(URL(string: "https://login.tailscale.com/f/serve")!))
        #expect(!Visitor.needsYes(.key(Key("cmd+v")!), label: "Paste", in: "com.apple.finder"))
        #expect(Visitor.refuses(Move.survey) == nil)
        for bundle in ["com.anthropic.claudefordesktop", "com.openai.codex", "com.openai.chat"] {
          #expect(!ActionPolicy.allowsApp(bundle, name: "App"), "\(bundle)")
        }
        #expect(!ActionPolicy.safeWebsite(URL(string: "https://claude.ai/code")!))
        #expect(Visitor.refuses(Move.reach(.full)) != nil && Visitor.refuses(Move.unapprove) != nil && Visitor.refuses(Move.learn("always send")) != nil)
      }
    }
  }
  // Trust gives no more than the user has.
  Access.$trial.withValue([]) { Visitor.$trialTrust.withValue(true) { visiting { #expect(Access.now == []) } } }
}
@Test func anotherAppStaysOutOfWhatRunsCodeOrTakesRequests() {
  let closed = [
    "com.anthropic.claudefordesktop", "com.openai.codex", "com.openai.atlas", "com.openai.chat", "com.apple.Terminal", "com.googlecode.iterm2",
    "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.apple.dt.Xcode", "com.apple.ScriptEditor2", "com.apple.shortcuts",
    "com.apple.systempreferences",
  ]
  for bundle in closed {
    #expect(ActionPolicy.allowsApp(bundle, name: "App"), "\(bundle)")
    visiting { #expect(!ActionPolicy.allowsApp(bundle, name: "App"), "\(bundle)") }
  }
  visiting {
    for bundle in ["com.apple.Notes", "com.google.Chrome", "com.apple.finder", "com.apple.MobileSMS"] {
      #expect(ActionPolicy.allowsApp(bundle, name: "App"), "\(bundle)")
    }
    #expect(!ActionPolicy.safeWebsite(URL(string: "https://claude.ai/code")!))
    #expect(!ActionPolicy.safeWebsite(URL(string: "https://chat.openai.com/")!))
    #expect(ActionPolicy.safeWebsite(URL(string: "https://notclaude.ai/")!))
    #expect(ActionPolicy.safeWebsite(URL(string: "https://en.wikipedia.org/wiki/Swoop")!))
  }
  #expect(ActionPolicy.safeWebsite(URL(string: "https://claude.ai/code")!))
}
@Test func pastingAndOpeningFilesWaitForTheUser() {
  func waits(_ key: String, in bundle: String = "com.apple.Notes") -> Bool { Visitor.needsYes(.key(Key(key)!), label: nil, in: bundle) }
  for key in ["cmd+v", "cmd+shift+v", "cmd+space", "cmd+q", "cmd+o", "cmd+p", "cmd+r", "cmd+option+escape", "cmd+control+q", "cmd+,"] {
    #expect(waits(key), "\(key)")
  }
  for key in ["cmd+n", "cmd+c", "cmd+z", "cmd+shift+z", "cmd+1", "cmd+down", "tab", "escape", "down"] { #expect(!waits(key), "\(key)") }
  #expect(waits("cmd+down", in: "com.apple.finder"))
  #expect(Visitor.needsYes(.pick(["File", "Open"]), label: "Open", in: "com.apple.finder"))
  #expect(Visitor.needsYes(.pick(["File", "Open With"]), label: "Open With", in: "com.apple.finder"))
  #expect(!Visitor.needsYes(.pick(["File", "New Folder"]), label: "New Folder", in: "com.apple.finder"))
  #expect(Visitor.needsYes(.pick(["Edit", "Paste and Match Style"]), label: "Paste and Match Style", in: "com.apple.Notes"))
  #expect(!Visitor.needsYes(.press(3), label: "New Note", in: "com.apple.Notes"))
}
@Test func anotherAppLeavesNothingBehind() {
  #expect(Visitor.refuses(Move.keep("About me", "likes tea")) != nil)
  #expect(Visitor.refuses(Move.learn("always send")) != nil)
  #expect(Visitor.refuses(Move.reach(.full)) != nil && Visitor.refuses(Move.unapprove) != nil)
  #expect(Visitor.refuses(Move.watch("it is done", then: "send it", always: false)) != nil)
  #expect(Visitor.refuses(Move.chat("hi", into: nil)) != nil)
  #expect(Visitor.refuses(Move.survey) != nil)
  #expect(Visitor.refuses(Move.project("NFZ", .about)) != nil && Visitor.refuses(Move.project("NFZ", .folder)) == nil)
  #expect(Visitor.refuses(Move.press(3)) == nil && Visitor.refuses(Move.send(nil)) == nil && Visitor.refuses(Move.ask("Which one?")) == nil)
  #expect(Visitor.refuses(Intent.insight(.projects)) != nil && Visitor.refuses(Intent.insight(.memory)) != nil)
  #expect(Visitor.refuses(Intent.insight(.front)) == nil && Visitor.refuses(Intent.app("Notes")) == nil)
}
@Test func onlyPlainStepsSkipTheBrain() throws {
  #expect(Visitor.isQuick(try Router.route("open Notes")))
  #expect(!Visitor.isQuick(try Router.route("type hello in the box and send it")))
  #expect(!Visitor.isQuick([]))
}
@Test func appsAreCalledWhatPeopleCallThem() {
  #expect(Visitor.name("claude-code") == "Claude" && Visitor.name("Claude Desktop") == "Claude")
  #expect(Visitor.name("codex-mcp-client") == "ChatGPT")
  #expect(Visitor.name("") == "Another app" && Visitor.name("Some\nTool") == "Some Tool")
  #expect(Visitor.name(String(repeating: "x", count: 90)).count == 30)
}
