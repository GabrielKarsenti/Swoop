import SwiftUI

/// A chat to open, from a list of chats or from what used the plan.
struct OpenChat: Hashable {
  let id: String
  let plan: AwakeRule.Plan
  let title: String
  init(id: String, plan: AwakeRule.Plan, title: String) { (self.id, self.plan, self.title) = (id, plan, title) }
  init(_ line: ChatLine) { (id, plan, title) = (line.id, line.plan, line.title) }
  init(_ job: UsageReport.Job) { (id, plan, title) = (job.id, job.plan, job.title) }
}

extension UsageReport.Job {
  var isGoing: Bool { state == .working || state == .waiting }
  func status(at now: Date) -> String {
    switch state {
    case .working: return started.map { "Working for " + Words.length(from: $0, to: now) } ?? state.title
    case .waiting: return state.title
    case .stopped: return "Stopped " + Words.age(updated, at: now)
    case .finished, .unknown: return Words.age(updated, at: now)
    }
  }
}

/// All chats with Claude and Codex on the Mac: the ones that are going on, then the rest.
struct ChatsView: View {
  let mac: Mac
  @State private var search = ""
  @State private var plan: AwakeRule.Plan?
  @State private var showsAll = false
  private var lines: [ChatLine] { (mac.chats?.lines ?? []).filter { plan == nil || $0.plan == plan } }
  private func job(_ line: ChatLine) -> UsageReport.Job? { mac.usage?.jobs.first { $0.id == line.id } }
  private func isGoing(_ line: ChatLine) -> Bool { line.isBusy || job(line)?.isGoing == true }

  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { time in
      List {
        if !search.isEmpty {
          Section { rows(lines, time.date) }
        } else {
          let going = lines.filter(isGoing)
          let web = lines.filter { $0.web != nil }
          let archived = lines.filter { $0.web == nil && $0.isArchived == true && !isGoing($0) }
          let earlier = lines.filter { $0.web == nil && $0.isArchived != true && !isGoing($0) }
          if !going.isEmpty { Section { rows(going, time.date) } header: { Text("Working now").foregroundStyle(Color.onSky) } }
          if !earlier.isEmpty {
            Section {
              rows(showsAll ? earlier : Array(earlier.prefix(12)), time.date)
              if earlier.count > 12 {
                Button(showsAll ? "Show fewer" : "Show all \(earlier.count)") { withAnimation { showsAll.toggle() } }.listRowBackground(Color.card)
              }
            } header: {
              Text("Earlier").foregroundStyle(Color.onSky)
            }
          }
          if !archived.isEmpty { folded("Archived", archived, time.date) }
          if !web.isEmpty { folded("From the web", web, time.date) }
        }
      }
    }
    .overlay {
      if mac.chats == nil {
        ProgressView("Reading your chats")
      } else if lines.isEmpty {
        if search.isEmpty {
          ContentUnavailableView("No chats yet", systemImage: "bubble.left.and.text.bubble.right")
        } else {
          ContentUnavailableView(
            "No results", systemImage: "magnifyingglass", description: Text("Check the spelling or try other words.").foregroundStyle(Color.onSky))
        }
      }
    }
    .onSky()
    .searchable(text: $search)
    .refreshable { mac.findChats(search) }
    .navigationTitle("Chats")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      Menu("Show", systemImage: "line.3.horizontal.decrease") {
        Picker("Show", selection: $plan) {
          Text("Claude and Codex").tag(AwakeRule.Plan?.none)
          ForEach(AwakeRule.Plan.allCases, id: \.self) { Text("Only \($0.title)").tag(AwakeRule.Plan?.some($0)) }
        }
      }
      .symbolVariant(plan == nil ? .none : .circle.fill)
    }
    .task(id: search) {
      if !search.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
      if !Task.isCancelled { mac.findChats(search) }
    }
  }
  private func rows(_ some: [ChatLine], _ now: Date) -> some View {
    ForEach(some) { line in
      // One from the web has only a name here.
      if line.web == nil {
        NavigationLink(value: CareView.Page.chat(OpenChat(line))) { ChatRow(mac: mac, line: line, job: job(line), now: now) }
      } else if mac.tellsHistory {
        Menu { Button("Open on Mac", systemImage: "macbook") { mac.show(line.id) } } label: { ChatRow(mac: mac, line: line, job: nil, now: now).contentShape(.rect) }
          .tint(.primary)
      } else {
        ChatRow(mac: mac, line: line, job: nil, now: now)
      }
    }
    .listRowBackground(Color.card)
  }
  private func folded(_ title: LocalizedStringKey, _ some: [ChatLine], _ now: Date) -> some View {
    Section {
      DisclosureGroup {
        rows(some, now)
      } label: {
        LabeledContent(title) { Text(some.count, format: .number) }
      }
      .listRowBackground(Color.card)
    }
  }
}
private struct ChatRow: View {
  let mac: Mac
  let line: ChatLine
  let job: UsageReport.Job?
  let now: Date
  private var place: String { line.web ?? (line.folder.isEmpty || !mac.showsTitles ? line.plan.title : line.plan.title + " · " + line.folder) }
  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(mac.title(line.title, line.plan)).lineLimit(2)
      if let found = line.found, mac.showsTitles { Text(found).font(.subheadline).foregroundStyle(Color.onCard).lineLimit(2) }
      HStack(spacing: 6) {
        Text(place).lineLimit(1)
        Spacer()
        if let job, job.isGoing {
          Text(job.status(at: now)).foregroundStyle(job.state == .waiting ? Color.ask : .swoop)
        } else if line.isBusy {
          Text("Working").foregroundStyle(.tint)
        } else {
          Text(job?.status(at: now) ?? Words.age(line.updated, at: now))
        }
      }
      .font(.footnote).foregroundStyle(Color.onCard)
    }
  }
}

/// One chat: where it stands, and its newest words.
struct ChatView: View {
  let mac: Mac
  let chat: OpenChat
  @State private var isWriting = false
  @State private var showsDetails = false
  private var page: ChatPage? { mac.chat?.id == chat.id ? mac.chat : nil }
  private var job: UsageReport.Job? { mac.usage?.jobs.first { $0.id == chat.id } }
  private func catchUp() {
    isWriting = true
    mac.openChat(chat.id, summarized: true)
  }
  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 10) {
        ForEach(Array((page?.words ?? []).enumerated()), id: \.offset) { _, words in
          // What they asked is a headline and the answer is a card, as on the first screen.
          if words.isMine {
            Text(words.text).font(.headline).padding(.horizontal, 4).padding(.top, 8).accessibilityLabel("You: \(words.text)")
          } else {
            AnswerText(text: words.text).padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
          }
        }
      }
      .textSelection(.enabled).padding(16)
    }
    .defaultScrollAnchor(.bottom)
    .onSky()
    // It stays in sight while the chat scrolls under it.
    .safeAreaInset(edge: .top) { standing }
    .overlay { if page == nil { ProgressView() } }
    .navigationTitle(mac.title(chat.title, chat.plan))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if mac.tellsHistory {
        Menu("More", systemImage: "ellipsis") {
          Button("Open on Mac", systemImage: "macbook") { mac.show(chat.id) }
          Button("Show Folder on Mac", systemImage: "folder") { mac.show(chat.id, folder: true) }
          if job != nil || chat.plan == .codex { Button("Details", systemImage: "info.circle") { showsDetails = true } }
        }
      } else if job != nil {
        Button("Details", systemImage: "info.circle") { showsDetails = true }
      }
      Button("Catch Me Up", systemImage: "text.append", action: catchUp).disabled(page == nil || isWriting)
    }
    .sheet(isPresented: $showsDetails) {
      ChatDetails(mac: mac, chat: chat, job: job).presentationDetents([.medium, .large])
    }
    .onAppear { mac.openChat(chat.id) }
    .onChange(of: page?.summary) { _, new in if new != nil { isWriting = false } }
    .onChange(of: page?.catchUp?.written) { isWriting = false }
    // The Mac may go away before it is done.
    .task(id: isWriting) {
      guard isWriting else { return }
      try? await Task.sleep(for: .seconds(120))
      if !Task.isCancelled { isWriting = false }
    }
  }
  @ViewBuilder private var standing: some View {
    if let catchUp = page?.catchUp {
      panel {
        VStack(alignment: .leading, spacing: 12) {
          part("Done", catchUp.done)
          part("Now", catchUp.now)
          part("Next", catchUp.next.isEmpty ? "Nothing needs you." : catchUp.next)
          HStack {
            let isBehind = (job?.updated ?? .distantPast) > catchUp.written
            Text("Written \(Words.age(catchUp.written, at: .now))" + (isBehind ? ", before the newest part" : "")).foregroundStyle(Color.onCard)
            Spacer()
            if isWriting { ProgressView() } else { Button("Update", action: self.catchUp).bold() }
          }
          .font(.footnote)
        }
      }
    } else if let summary = page?.summary {
      // Why there is none, or what an older Swoop on the Mac wrote.
      panel { Text(summary).textSelection(.enabled) }
    } else if isWriting {
      ProgressView("Your Mac is reading the chat").padding(14).glassEffect(.regular, in: .rect(cornerRadius: .cardCorner, style: .continuous))
    }
  }
  @ViewBuilder private func part(_ name: LocalizedStringKey, _ text: String) -> some View {
    if !text.isEmpty {
      VStack(alignment: .leading, spacing: 2) {
        Text(name).font(.subheadline.bold()).foregroundStyle(chat.plan.tint)
        Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
      }
      .accessibilityElement(children: .combine)
    }
  }
  private func panel(@ViewBuilder _ content: () -> some View) -> some View {
    ScrollView { content().padding(16).frame(maxWidth: .infinity, alignment: .leading) }
      .frame(maxHeight: 280).fixedSize(horizontal: false, vertical: true).scrollBounceBehavior(.basedOnSize)
      .glassEffect(.regular, in: .rect(cornerRadius: .cardCorner, style: .continuous)).padding(.horizontal, 16)
  }
}

private struct ChatDetails: View {
  let mac: Mac
  let chat: OpenChat
  let job: UsageReport.Job?
  var body: some View {
    NavigationStack {
      TimelineView(.periodic(from: .now, by: 30)) { time in
        SkyForm {
          if let job { JobSection(title: mac.title(chat.title, chat.plan), job: job, now: time.date) }
          if chat.plan == .codex, mac.tellsHistory { CostSection(cost: mac.costs[chat.id]) }
        }
      }
      .navigationTitle("Details").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { DoneButton() } }
      .task { if chat.plan == .codex, mac.tellsHistory { mac.askCost(chat.id) } }
    }
  }
}
/// What OpenAI says this chat cost. Claude Code says nothing about that.
private struct CostSection: View {
  let cost: ChatCost?
  var body: some View {
    Section {
      if let cost {
        if let problem = cost.problem {
          Text(problem).foregroundStyle(Color.onCard)
        } else if cost.billed == nil, cost.estimated == nil, cost.credits == nil {
          Text("OpenAI names no cost for this chat.").foregroundStyle(Color.onCard)
        } else {
          if let billed = cost.billed { LabeledContent("Billed", value: billed.formatted(.currency(code: "USD").precision(.fractionLength(2...4)))) }
          if let estimated = cost.estimated { LabeledContent("Worth about", value: estimated.formatted(.currency(code: "USD").precision(.fractionLength(2...4)))) }
          if let credits = cost.credits { LabeledContent("Credits, about", value: credits.formatted(.number.precision(.fractionLength(0...2)))) }
        }
      } else {
        ProgressView().frame(maxWidth: .infinity)
      }
    } header: {
      Text("What it cost").foregroundStyle(Color.onSky)
    } footer: {
      Text("OpenAI’s own estimate for the whole chat. It isn’t a bill.").foregroundStyle(Color.onSky)
    }
  }
}
private struct JobSection: View {
  let title: String
  let job: UsageReport.Job
  let now: Date
  var body: some View {
    Section {
      LabeledContent(job.plan.title, value: job.state.title)
      if let started = job.started, started <= job.updated {
        LabeledContent(job.state == .working ? "Working for" : "Took", value: Words.length(from: started, to: job.state == .working ? now : job.updated))
        LabeledContent("Started", value: Words.time(started, at: now))
      }
      LabeledContent(job.isGoing ? "Last active" : "Ended", value: Words.age(job.updated, at: now))
      if let model = job.model { LabeledContent("Model", value: Words.model(model)) }
      if let tokens = job.tokens { LabeledContent(job.isPartial ? "Tokens, at least" : "Tokens", value: tokens.formatted()) }
    } header: {
      Text(title).foregroundStyle(Color.onSky)
    } footer: {
      if job.tokens != nil {
        Text(
          job.plan == .codex
            ? "Codex counts all tokens of the chat. The plan’s limit can go down faster or slower."
            : "Input, cache and output, each message once. For a long chat it may be only the newest part."
        )
        .foregroundStyle(Color.onSky)
      }
    }
  }
}
