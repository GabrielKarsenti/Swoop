import Foundation
import Testing
@testable import Policy

private func trial(_ body: (ToDoList, URL) throws -> Void) throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent("todo-" + UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  for folder in ["Open Work/Planner Items", "Software Projects/Swoop/Swoop Memory", "School/Fall 2026/MATH 120", "Lifestyle/Gym"] {
    try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
  }
  try "# Swoop".write(to: root.appendingPathComponent("Software Projects/Swoop/Swoop Workspace.md"), atomically: true, encoding: .utf8)
  let list = try #require(ToDoList(around: root.appendingPathComponent("Software Projects/Swoop/Swoop Memory")))
  try body(list, root.appendingPathComponent("Open Work/Planner Items"))
}
private func names(_ folder: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

@Test func readsToDoSteps() {
  #expect(Move.parse("todo | file this") == .toDo(ToDo(file: "this")))
  #expect(Move.parse("todo: Read the lab guide | file ~/Documents/Lab guide.pdf | in MATH 120") == .toDo(ToDo("Read the lab guide", file: "~/Documents/Lab guide.pdf", section: "MATH 120")))
  guard case .toDo(let item) = Move.parse("todo Call the dentist | day 2026-12-30 | time 09:30 | due 2026-12-31 | minutes 10") else { Issue.record("not read"); return }
  #expect(item.title == "Call the dentist" && item.day == "2026-12-30" && item.time == "09:30" && item.due == "2026-12-31" && item.minutes == 10)
  for wrong in ["todo", "todo |", "todo A | day tomorrow", "todo A | day 2026-02-30", "todo A | time 09:30", "todo A | minutes 2", "todo A | colour red", "todo A | file"] { #expect(Move.parse(wrong) == nil, "\(wrong)") }
  #expect(Thinking.rules([]).contains("todo TEXT") && Thinking.rules(.full).contains("todo | file this"))
}

@Test func addsAPDFOnceUnderOtherWithItsLink() throws {
  try trial { list, folder in
    let pdf = URL(fileURLWithPath: "/Users/me/Papers/Plan (v2) - All [final].pdf")
    #expect(try list.add(ToDo(file: "this", minutes: 20), link: pdf) == .added("Read the Plan (v2) - All [final] PDF"))
    let note = folder.appendingPathComponent("Read the Plan (v2) - All final PDF.md")
    let text = try String(contentsOf: note, encoding: .utf8)
    #expect(text == """
      ---
      type: plan-item
      title: "Read the Plan (v2) - All [final] PDF"
      status: To do
      area: Personal
      project:
      day:
      time:
      minutes: 20
      due:
      repeat:
      ---

      [Plan (v2) - All (final).pdf](file:///Users/me/Papers/Plan%20%28v2%29%20-%20All%20%5Bfinal%5D.pdf)

      """)
    #expect(try list.add(ToDo(file: "this"), link: pdf) == .there("Read the Plan (v2) - All [final] PDF", linked: false))
    #expect(try names(folder).count == 1)
  }
}

@Test func givesAnOldToDoTheLinkItMisses() throws {
  try trial { list, folder in
    let pdf = URL(fileURLWithPath: "/Users/me/A.pdf")
    #expect(try list.add(ToDo("Read the A PDF")) == .added("Read the A PDF"))
    #expect(try list.add(ToDo("read the a PDF"), link: pdf) == .there("Read the A PDF", linked: true))
    let note = folder.appendingPathComponent("Read the A PDF.md")
    #expect(try String(contentsOf: note, encoding: .utf8).hasSuffix("---\n\n[A.pdf](file:///Users/me/A.pdf)\n"))
    // A finished one doesn't stand in the way of doing it again.
    try String(contentsOf: note, encoding: .utf8).replacingOccurrences(of: "status: To do", with: "status: Done").write(to: note, atomically: true, encoding: .utf8)
    #expect(try list.add(ToDo("Read the A PDF"), link: pdf) == .added("Read the A PDF"))
    #expect(try names(folder) == ["Read the A PDF 2.md", "Read the A PDF.md"])
  }
}

@Test func sortsToDosTheWayPlannerDoes() throws {
  try trial { list, _ in
    let sorted = try [nil, "Other", "math 120", "Swoop", "gym"].map { try list.place($0) }.map { [$0.area, $0.project] }
    #expect(sorted == [["Personal", ""], ["Personal", ""], ["Classes", "[[MATH 120]]"], ["Projects", "[[Swoop Workspace|Swoop]]"], ["Lifestyle", "Gym"]])
    #expect(throws: ToDoList.Trouble.self) { try list.place("Knitting") }
  }
  #expect(ToDoList(around: FileManager.default.temporaryDirectory) == nil)
}
