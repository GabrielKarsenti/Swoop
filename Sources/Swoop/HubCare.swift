import AppKit
import Policy
import SwiftUI

// MARK: Keep Awake

struct AwakePage: View {
  @ObservedObject var noctal: Noctal
  var body: some View {
    NoctalForm(state: noctal.state, tell: noctal.tell) { noctal.host?.show($0) }.environment(\.findApps, noctal.host.map { host in { await host.apps() } }).task { await noctal.watch() }
  }
}

// MARK: Claude & ChatGPT

struct ChatsPage: View {
  @ObservedObject var plans: Plans
  let book: ChatBook
  @State private var search = ""
  @State private var lines = [ChatLine]()
  @State private var spent = [ChatBook.Spent]()
  @State private var isWeek = false
  /// How much of the chats was read. The first time takes a while.
  @State private var progress: Double? = 0
  @State private var chosen: ChatLine?
  var body: some View {
    Form {
      Section("What’s left") {
        ForEach(plans.limits) { LimitMeter(limit: $0).padding(.vertical, 4) }
        if plans.limits.isEmpty { Text(plans.isAsking ? "Asking Claude and ChatGPT…" : "Sign in to Claude Code or ChatGPT on this Mac to see this.").foregroundStyle(Color.onCard) }
      }
      Section {
        ForEach(spent.prefix(6)) { item in
          LabeledContent(item.model) { Text(item.tokens.formatted(.number.notation(.compactName))).monospacedDigit() }
        }
        if spent.isEmpty { Text(progress == nil ? "Nothing yet." : "Counting…").foregroundStyle(Color.onCard) }
      } header: {
        HStack {
          Text("Tokens used")
          Spacer()
          Picker("Tokens used", selection: $isWeek) {
            Text("Today").tag(false)
            Text("7 days").tag(true)
          }
          .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
      }
      Section("Chats") {
        if let progress { ProgressView("Reading your chats", value: progress) }
        ForEach(lines) { line in
          Button { chosen = line } label: { ChatRow(line: line) }.buttonStyle(.plain)
        }
        if lines.isEmpty, progress == nil { Text(search.isEmpty ? "No chats yet." : "No chat has these words.").foregroundStyle(Color.onCard) }
      }
    }
    .cardForm()
    .searchable(text: $search, placement: .toolbar, prompt: "Search your chats")
    .task { await plans.refresh() }
    .task {
      await book.scan { done in Task { @MainActor in progress = done } }
      await Task.yield()
      progress = nil
      await count()
      lines = await book.list(search)
    }
    .task(id: search) {
      guard progress == nil else { return }
      try? await Task.sleep(for: .milliseconds(250))
      if !Task.isCancelled { lines = await book.list(search) }
    }
    .onChange(of: isWeek) { Task { await count() } }
    .sheet(item: $chosen) { ChatSheet(line: $0, book: book) }
  }
  private func count() async {
    let today = Calendar.current.startOfDay(for: Date())
    spent = await book.spent(since: isWeek ? today.addingTimeInterval(-6 * 86400) : today)
  }
}
extension ChatLine {
  fileprivate var place: String { [plan.title, folder, isArchived == true ? "Archived" : ""].filter { !$0.isEmpty }.joined(separator: " · ") }
}
private struct ChatRow: View {
  let line: ChatLine
  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack {
        Text(line.title).lineLimit(1)
        if line.isBusy { Text("Working").font(.callout).foregroundStyle(.tint) }
        Spacer()
        Text(line.updated, format: .relative(presentation: .named)).font(.callout).foregroundStyle(Color.onCard)
      }
      Text(line.found ?? line.place).font(.callout).foregroundStyle(Color.onCard).lineLimit(2)
    }
    .padding(.vertical, 3).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
  }
}
private struct ChatSheet: View {
  let line: ChatLine
  let book: ChatBook
  @State private var page: ChatPage?
  @State private var summary = ""
  @State private var isWriting = false
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text(line.title).font(.title3.bold()).lineLimit(1)
          Text(line.place).foregroundStyle(Color.onSky)
        }
        Spacer()
        if isWriting { ProgressView().controlSize(.small) }
        Button("Summarize") {
          isWriting = true
          Task {
            do { summary = try await book.summary(of: line.id) } catch { summary = error.localizedDescription }
            isWriting = false
          }
        }
        .disabled(isWriting || !summary.isEmpty)
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
      .padding(16)
      if !summary.isEmpty {
        Text(summary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(14).frame(maxWidth: .infinity, alignment: .leading)
          .card().padding([.horizontal, .bottom], 16)
      }
      Divider()
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 10) {
          ForEach(Array((page?.words ?? []).enumerated()), id: \.offset) { _, words in
            // What they asked is a headline and the answer is a card, as on the phone.
            if words.isMine {
              Text(words.text).font(.headline).textSelection(.enabled).padding(.horizontal, 4).padding(.top, 8).accessibilityLabel("You: " + words.text)
            } else {
              Text((try? AttributedString(markdown: words.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(words.text))
                .textSelection(.enabled).padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
            }
          }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
      }
      .defaultScrollAnchor(.bottom)
    }
    .frame(width: 640, height: 560)
    .onSky()
    .task { page = await book.page(line.id) }
  }
}
