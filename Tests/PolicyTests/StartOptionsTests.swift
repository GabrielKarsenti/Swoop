import Policy
import Testing

@Suite struct StartOptionsTests {
  @Test(arguments: [
    (["--keep-awake-indefinitely"], [AwakeWish.keep(AwakeRule())]),
    (["--keep-awake-until-agents-finish"], [.keep(AwakeRule(whenDone: true))]),
    (["--codex-left=20"], [.keep(AwakeRule(low: [.init(.codex, isWeek: true, left: 20)]))]),
    (["--codex-left=0", "--or-agents-idle"], [.keep(AwakeRule(whenDone: true, low: [.init(.codex, isWeek: true, left: 0)]))]),
    (["--chats"], [.open(.chats)]),
    (["--pair-iphone", "--keep-awake-indefinitely"], [.open(.phone), .keep(AwakeRule())]),
    // The most exact one counts.
    (["--keep-awake-indefinitely", "--codex-left=5"], [.keep(AwakeRule(low: [.init(.codex, isWeek: true, left: 5)]))]),
  ]) func means(_ arguments: [String], _ wishes: [AwakeWish]) { #expect(StartOptions.wishes(["Swoop"] + arguments) == wishes) }

  @Test(arguments: [["--codex-left=100"], ["--codex-left=-1"], ["--codex-left=many"], ["--codex-left=100", "--keep-awake-indefinitely"], ["--or-agents-idle"], ["--lab", "--moon"], []])
  func leavesTheMacAlone(_ arguments: [String]) { #expect(StartOptions.wishes(arguments).isEmpty) }

  @Test func passesOnlyItsOwn() {
    #expect(StartOptions.among(["/a/Swoop", "--check-mic", "--chats", "-NSDocumentRevisionsDebugMode", "YES", "--codex-left=9"]) == ["--chats", "--codex-left=9"])
  }
}

@Suite struct HeldKeyTests {
  /// The phone names the keys this way in a shortcut.
  @Test func areUnderstoodTogether() {
    let key = Key((HeldKey.allCases.map(\.rawValue) + ["left"]).joined(separator: "+"))
    #expect(key?.name == "left")
    #expect(key?.command == true && key?.option == true && key?.control == true && key?.shift == true)
  }
}
