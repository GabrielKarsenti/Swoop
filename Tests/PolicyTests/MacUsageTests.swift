import Foundation
import Testing

@testable import Policy

@Test func questionsAboutWhatUsesTheMacAreHeard() {
  for text in [
    "whats using my gpu the most right now", "What’s using my GPU?", "what is taking up all my ram", "why are my fans so loud", "why is my mac so slow",
    "what's draining my battery", "is anything using a lot of memory", "what is my computer doing right now", "whats running in the background",
    "which app uses the most internet", "how much memory is chrome using", "what was using my cpu an hour ago",
  ] { #expect(MacUsage.isAsked(text), "\(text)") }
  for text in [
    "how much claude usage do I have left", "what's my chatgpt usage", "how much battery is left", "open Messages", "remember that I like tea",
    "use the blue one", "write a prompt about memory", "what is on my calendar", "how much is left on my plan usage", "tell Sam I'm running late",
  ] { #expect(!MacUsage.isAsked(text), "\(text)") }
  #expect(Fact.parse("what's using my battery") == nil && Fact.parse("what's taking up my storage") == nil)
  #expect(Fact.parse("how much battery is left") == .battery && Fact.parse("how much storage is left") == .storage)
}
@Test func theMacsOwnListsAreRead() {
  let top = "CPU usage: 1.0% user, 1.0% sys, 98.0% idle\nPID %CPU MEM COMMAND\n1 0.0 5M launchd\n\nCPU usage: 6.29% user, 4.89% sys, 88.81% idle \nPID    %CPU MEM    COMMAND         \n412    43.0 805M+  WindowServer    \n11535  26.9 1.5G-  Google Chrome He\n7 0.0 2048K a\n"
  let all = MacUsage.processes(top: top)
  #expect(all.map(\.pid) == [412, 11535, 7] && all[1].memory == 1536 && all[1].command == "Google Chrome He" && all[2].memory == 2)
  #expect(abs((MacUsage.busy(top: top) ?? 0) - 11.19) < 0.01)
  let net = MacUsage.traffic(nettop: ",bytes_in,bytes_out,\napsd.383,500,1,\n,bytes_in,bytes_out,\nlaunchd.1,0,0,\npython3.14.94669,10,20,\n")
  #expect(net.count == 1 && net[0].pid == 94669 && net[0].name == "python3.14" && net[0].bytes == 30)
  #expect(MacUsage.recorded("python3=9.1;mds_stores=8.1;") == [.init("python3", 9.1), .init("Spotlight indexing", 8.1)])
  #expect(MacUsage.average([[.init("a", 4)], [.init("b", 1)]]) == [.init("a", 2), .init("b", 0.5)])
}
@Test func aProcessGetsTheNameAPersonKnows() {
  let python = "/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python"
  #expect(MacUsage.name(path: "/Applications/Google Chrome.app/Contents/Frameworks/X.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper", command: "") == "Google Chrome")
  #expect(MacUsage.name(path: python, command: "Python", arguments: [python, "-u", "/Users/a/Engineering Hub/server.py", "--token", "hunter2"]) == "python running server.py in Engineering Hub")
  #expect(MacUsage.name(path: "/x/bin/python3.12", command: "python3.12", arguments: ["python", "-B", "-c", "secret"]) == "python")
  #expect(MacUsage.name(path: "/x/bin/python", command: "python", arguments: ["python", "-IB", "/Users/a/Applications/Swoop.app/Contents/Resources/infer.py"]) == "Swoop (infer.py)")
  #expect(MacUsage.name(path: "/x/bin/python", command: "python", arguments: ["python", "-m", "hub.server"]) == "python running hub.server")
  #expect(MacUsage.name(path: "/Users/a/.local/share/claude/versions/2.1.9", command: "2.1.9") == "Claude Code")
  #expect(MacUsage.name(path: "/Users/a/x/claude.app/Contents/MacOS/claude", command: "claude") == "Claude Code")
  #expect(MacUsage.name(path: "", command: "WindowServer").hasPrefix("WindowServer ("))
}
@Test func theUsageReadsAsLines() {
  var usage = MacUsage()
  usage.parts = [.gpu: [.init("Blender", 60.4), .init("Chrome", 3.21), .init("tiny", 0.01)], .memory: [.init("Chrome", 2048)]]
  usage.totals = [.gpu: 64]
  usage.before = [("last hour", [.gpu: [.init("python3", 9.1)]], [:])]
  #expect(usage.text == "Now, GPU and CPU in percent of the whole Mac:\n- GPU 64% in all: Blender 60%, Chrome 3.2%\n- Memory: Chrome 2.0 GB\nAverage of the last hour, from Wattwind:\n- GPU: python3 9.1%")
  #expect(Move.parse("look usage") == .usage && Visitor.refuses(Move.usage) != nil)
  #expect(Plan(#"{"do":["look usage"],"say":"It is Chrome.","more":false}"#)?.more == true)
}
