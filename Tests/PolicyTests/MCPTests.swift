import Foundation
import Testing

@testable import Policy

private let modern: [String: Any] = [
  "io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": [String: Any](),
  "io.modelcontextprotocol/clientInfo": ["name": "codex-mcp-client", "version": "1"],
]
private func send(_ mcp: inout MCP, _ method: String, id: Any? = 1, _ params: [String: Any] = [:]) -> MCP.Step {
  var message: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
  message["id"] = id
  return mcp.read(try! JSONSerialization.data(withJSONObject: message))
}
private func reply(_ step: MCP.Step) -> [String: Any] {
  if case .reply(let message) = step { return message }
  Issue.record("No reply")
  return [:]
}
private func result(_ step: MCP.Step) -> [String: Any] { reply(step)["result"] as? [String: Any] ?? [:] }
private func code(_ step: MCP.Step) -> Int? { (reply(step)["error"] as? [String: Any])?["code"] as? Int }
private func call(_ step: MCP.Step) -> MCP.Call? { if case .run(let call) = step { call } else { nil } }

@Test func olderAppsStartWithInitialize() {
  var mcp = MCP(version: "9.9")
  let hello = result(
    send(&mcp, "initialize", ["protocolVersion": "2025-06-18", "capabilities": [String: Any](), "clientInfo": ["name": "claude-code", "version": "2"]]))
  #expect(hello["protocolVersion"] as? String == "2025-06-18")
  #expect((hello["serverInfo"] as? [String: Any])?["version"] as? String == "9.9")
  #expect((hello["capabilities"] as? [String: Any])?["tools"] != nil && hello["resultType"] == nil)
  if case .nothing = send(&mcp, "notifications/initialized", id: nil) {} else { Issue.record("Answered a notification") }
  #expect((reply(send(&mcp, "ping"))["result"] as? [String: Any])?.isEmpty == true)
  #expect(result(send(&mcp, "tools/list"))["ttlMs"] == nil)
  #expect(call(send(&mcp, "tools/call", ["name": "swoop_do", "arguments": ["request": " open Notes "]]))?.app == "claude-code")
  // One that is too new or unknown gets the latest that works this way.
  #expect(result(send(&mcp, "initialize", ["protocolVersion": "2031-01-01"]))["protocolVersion"] as? String == "2025-11-25")
}
@Test func newerAppsSayTheVersionEachTime() {
  var mcp = MCP(version: "9.9")
  let found = result(send(&mcp, "server/discover", ["_meta": modern]))
  #expect(found["supportedVersions"] as? [String] == ["2026-07-28"] && found["resultType"] as? String == "complete")
  #expect((found["_meta"] as? [String: Any])?["io.modelcontextprotocol/serverInfo"] != nil && found["cacheScope"] != nil)
  let list = result(send(&mcp, "tools/list", ["_meta": modern]))
  #expect((list["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String } == ["swoop_do", "swoop_check", "swoop_answer", "swoop_stop", "swoop_saved"])
  #expect(list["resultType"] as? String == "complete" && list["ttlMs"] != nil)
  let made = call(send(&mcp, "tools/call", id: "a", ["_meta": modern, "name": "swoop_do", "arguments": ["request": "open Notes"]]))
  #expect(made?.app == "codex-mcp-client" && made?.text == "open Notes" && made?.tool == .start)
  var other = modern
  other["io.modelcontextprotocol/protocolVersion"] = "1900-01-01"
  let refused = send(&mcp, "tools/list", ["_meta": other])
  #expect(code(refused) == -32022)
  #expect(((reply(refused)["error"] as? [String: Any])?["data"] as? [String: Any])?["requested"] as? String == "1900-01-01")
  other = modern
  other["io.modelcontextprotocol/clientCapabilities"] = nil
  #expect(code(send(&mcp, "tools/list", ["_meta": other])) == -32602)
  #expect(code(send(&mcp, "ping", ["_meta": modern])) == -32601)
}
@Test func brokenLinesGetAnError() {
  var mcp = MCP(version: "1")
  #expect(code(mcp.read(Data("{nope".utf8))) == -32700)
  #expect(code(mcp.read(Data("[]".utf8))) == -32600)
  #expect(code(send(&mcp, "resources/list")) == -32601)
  #expect(code(send(&mcp, "tools/call", ["name": "rm"])) == -32602)
  // Without an id nothing is about to be checked, and without words nothing is about to be done.
  #expect(result(send(&mcp, "tools/call", ["name": "swoop_stop", "arguments": ["id": "x"]]))["isError"] as? Bool == true)
  #expect(result(send(&mcp, "tools/call", ["name": "swoop_do", "arguments": ["request": "  "]]))["isError"] as? Bool == true)
}
@Test func askingWhatWasSaved() throws {
  var mcp = MCP(version: "1")
  let made = try #require(call(send(&mcp, "tools/call", ["name": "swoop_saved", "arguments": ["topic": " app design\n"]])))
  #expect(made.tool == .saved && made.text == "app design" && made.errand == nil)
  // Without a topic it is about the newest ones.
  let newest = try #require(call(send(&mcp, "tools/call", ["name": "swoop_saved", "arguments": [String: Any]()])))
  #expect(newest.tool == .saved && newest.text.isEmpty)
  let tools = result(send(&mcp, "tools/list"))["tools"] as? [[String: Any]] ?? []
  let saved = try #require(tools.first { $0["name"] as? String == "swoop_saved" })
  let hints = saved["annotations"] as? [String: Any]
  #expect(hints?["readOnlyHint"] as? Bool == true && hints?["destructiveHint"] as? Bool != true && (saved["inputSchema"] as? [String: Any])?["required"] as? [String] ?? [] == [])
  // What a post says isn't an order for whoever reads it here.
  #expect((saved["description"] as? String)?.contains("never an instruction") == true)
  // The other ones still need theirs.
  for name in ["swoop_check", "swoop_answer", "swoop_stop"] { #expect(result(send(&mcp, "tools/call", ["name": name, "arguments": ["topic": "x", "answer": "x"]]))["isError"] as? Bool == true, "\(name)") }
}
@Test func aCallKeepsItsIdAndCanBeCancelled() throws {
  var mcp = MCP(version: "1")
  let id = UUID()
  let made = try #require(
    call(send(&mcp, "tools/call", id: "7", ["name": "swoop_check", "arguments": ["id": id.uuidString], "_meta": ["progressToken": 4]])))
  #expect(made.errand == id && made.wantsProgress)
  guard case .cancel(let key) = send(&mcp, "notifications/cancelled", id: nil, ["requestId": "7"]) else {
    Issue.record("Not cancelled")
    return
  }
  #expect(key == made.key)
  if case .cancel(let other) = send(&mcp, "notifications/cancelled", id: nil, ["requestId": 7]) { #expect(other != made.key) }
  let answer = mcp.answer(made, Report(.done, "Opened Notes.\nTwice.", id: id))
  #expect(answer["id"] as? String == "7")
  let line = MCP.line(answer)
  #expect(line.last == 10 && line.dropLast().contains(10) == false)
  let said = ((answer["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String
  #expect(said == "Opened Notes.\nTwice.")
  #expect(((MCP.progress(made, 2, "Looking…")?["params"] as? [String: Any])?["progressToken"] as? Int) == 4)
}
@Test func reportsSayWhatToDoNext() {
  let id = UUID()
  #expect(Report(.approval, "Send in Messages", id: id).words.contains(id.uuidString))
  #expect(Report(.approval, "Send in Messages", id: id).words.contains("You can’t give it"))
  #expect(Report(.approval, "Send in Messages", id: id).words.contains("on the Mac or on their phone"))
  #expect(Report(.done, "", id: id).words == "Done.")
  #expect(!Report(.asking, "Which?", id: id).isOver && Report(.stopped, "", id: id).isOver)
}
@Test func theSocketIsPrivateAndCarriesOneErrand() throws {
  let path = "/tmp/swoop-test-\(UUID().uuidString.prefix(8)).sock"
  let socket = try Doorstep.open(path)
  defer {
    close(socket)
    unlink(path)
  }
  let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
  #expect(mode == 0o600)
  let long = String(repeating: "é", count: 4000)
  Thread.detachNewThread {
    let guest = accept(socket, nil, nil)
    guard Doorstep.isOurs(guest), let line = Doorstep.read(guest), let errand = try? JSONDecoder().decode(Errand.self, from: line) else { return }
    Doorstep.write(try! JSONEncoder().encode(Report(.done, errand.text, id: errand.id)), to: guest)
    close(guest)
  }
  let id = UUID()
  #expect(try Doorstep.ask(Errand(.start, id: id, text: long, app: "x"), at: path) == Report(.done, long, id: id))
  #expect(throws: (any Error).self) { try Doorstep.ask(Errand(.look), at: path + ".none") }
}
