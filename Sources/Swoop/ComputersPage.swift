import Policy
import SwiftUI

/// The other computers, what each one is doing, and a line to ask it something.
struct ComputersPage: View {
  let computers: Computers
  var body: some View {
    Form {
      ForEach(computers.all) { computer in
        Section { ComputerCard(computer: computer) { computers.forget(computer) } }
      }
      Section(computers.all.isEmpty ? "" : "Add a computer") { AddComputer(computers: computers) }
    }
    .cardForm()
    .onAppear { computers.look(true) }
    .onDisappear { computers.look(false) }
  }
}
private struct ComputerCard: View {
  let computer: OtherComputer
  let forget: () -> Void
  @State private var text = ""
  @State private var problem = ""
  @State private var isAsking = false
  private var line: String {
    switch computer.phase {
    case .resting, .looking: return "Looking for it…"
    case .connected: return computer.state.locked ? "Connected, but locked" : "Connected"
    case .away(let why): return why
    }
  }
  var body: some View {
    LabeledContent {
      if computer.state.busy { Button("Stop") { computer.stop() } }
      Button("Forget…") { isAsking = true }
    } label: {
      Text(computer.name).fontWeight(.medium)
      Text(line)
    }
    .confirmationDialog("Forget \(computer.name)?", isPresented: $isAsking) {
      Button("Forget", role: .destructive, action: forget)
    } message: {
      Text("This Mac can’t control it until you pair them again.")
    }
    if computer.isConnected {
      HStack {
        TextField("Request", text: $text, prompt: Text("What should \(computer.name) do?")).labelsHidden().textFieldStyle(.roundedBorder).onSubmit(send)
        Button("Send", action: send).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
      }
      if let question = computer.state.question {
        VStack(alignment: .leading, spacing: 8) {
          Text(question.title).fontWeight(.medium)
          if !question.details.isEmpty { Text(question.details).foregroundStyle(Color.onCard).textSelection(.enabled) }
          if question.yes.isEmpty {
            Text("Write the answer above.").foregroundStyle(Color.onCard)
          } else {
            HStack {
              Button(question.yes) { computer.answer(question, true) }
              Button("No") { computer.answer(question, false) }
            }
          }
        }
        .padding(.vertical, 4)
      } else if !words.isEmpty {
        VStack(alignment: .leading, spacing: 4) {
          if !computer.state.request.isEmpty { Text(computer.state.request).fontWeight(.medium) }
          Text(words).foregroundStyle(Color.onCard).textSelection(.enabled)
        }
        .padding(.vertical, 4)
      }
    }
  }
  private var words: String {
    if !problem.isEmpty { return problem }
    if !computer.trouble.isEmpty { return computer.trouble }
    return computer.state.answer.isEmpty ? computer.state.status : computer.state.answer
  }
  private func send() {
    let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !request.isEmpty else { return }
    (text, problem) = ("", "")
    Task {
      // The card shows the answer by itself, from what the other computer says.
      do { _ = try await computer.ask(request) } catch { if !computer.state.failed { problem = error.localizedDescription } }
    }
  }
}
private struct AddComputer: View {
  let computers: Computers
  @State private var link = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Control a Windows PC or another Mac from here. On a Mac, open Swoop’s Settings, choose Pair, then Copy Code. On a PC, Swoop for Windows prints a link when it starts. Paste that here.")
        // Not fixedSize: at the narrowest width that is tried, it would stretch the window.
        .foregroundStyle(Color.onCard)
      HStack {
        // Whoever has the link can control that computer, so it doesn't stay readable.
        SecureField("Pairing link", text: $link, prompt: Text("swoop://pair…")).labelsHidden().textFieldStyle(.roundedBorder).onSubmit(add)
        Button("Pair", action: add).disabled(link.isEmpty || computers.isPairing)
      }
      if !computers.notice.isEmpty { Text(computers.notice).foregroundStyle(Color.onCard) }
      Text("Then say “On my PC, open Notepad”, or write to it on this page.").font(.callout).foregroundStyle(Color.onCard)
    }
    .padding(.vertical, 5)
  }
  private func add() {
    let code = link
    link = ""
    Task { await computers.pair(code) }
  }
}
