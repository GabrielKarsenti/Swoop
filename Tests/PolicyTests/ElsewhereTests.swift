import Testing
@testable import Policy

struct ElsewhereTests {
  private let all = ["DESKTOP-4F2K9", "Test’s Mac mini"]
  @Test func aRequestGoesToTheComputerItNames() {
    for text in ["On my PC, open Notepad.", "on the PC open Notepad.", "Swoop, on my Windows PC, open Notepad.", "On desktop 4F2K9, open Notepad."] {
      #expect(Elsewhere(text, computers: all)?.computer == all[0], "\(text)")
      #expect(Elsewhere(text, computers: all)?.request == "Open Notepad.", "\(text)")
    }
    #expect(Elsewhere("Open Safari on my Mac mini.", computers: all)?.computer == all[1])
    #expect(Elsewhere("Open Safari on the mini, please", computers: all)?.request == "Open Safari")
    #expect(Elsewhere("Open Safari on Test's Mac mini", computers: all)?.computer == all[1])
  }
  @Test func everythingElseStaysHere() {
    for text in ["Open Notepad.", "Open my PC settings", "What is on my PC case?", "Turn on my PC", "What\u{2019}s on my PC?", "On my PC", "Write that I left it on my PC at home", "Open the note on my Mac"] {
      #expect(Elsewhere(text, computers: all) == nil, "\(text)")
    }
    #expect(Elsewhere("Open Notepad on my PC", computers: []) == nil)
  }
  @Test func aNameWithSignsInIt() {
    let names = ["Test's MacBook Pro 16\" (6)", "Mac mini (2)"]
    for name in names + ["Test\u{2019}s MacBook Pro 16 6"] {
      for text in ["On \(name), open Notes", "Open Notes on \(name)?", "Open Notes, on \(name), please."] {
        let found = Elsewhere(text, computers: names)
        #expect(found?.request == "Open Notes" && found?.computer == (name == names[1] ? name : names[0]), "\(text)")
      }
    }
    #expect(Elsewhere("Open Notes on my Mac mini", computers: names)?.computer == names[1])
    #expect(Elsewhere("Open Notes on Mac mini 25", computers: names) == nil)
  }
  @Test func twoThatFitAreNobodys() {
    let two = ["DESKTOP-1", "LAPTOP-2"]
    #expect(Elsewhere("Open Notepad on my PC", computers: two) == nil)
    #expect(Elsewhere("Open Notepad on laptop 2", computers: two)?.computer == "LAPTOP-2")
  }
}
