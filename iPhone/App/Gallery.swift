#if DEBUG && targetEnvironment(simulator)
  import SwiftUI
  import WidgetKit

  /// Every widget and card with made-up news, to look at them all at once. Only `SWOOP_TEST_LOOK=widgets` or `cards` asks for it.
  struct Gallery: View {
    let look: String
    private static func sample(_ edit: (inout Glance) -> Void = { _ in }) -> Glance {
      var new = Glance()
      (new.mac, new.battery) = ("Studio Mac", 82)
      new.rule = AwakeRule(until: .now.addingTimeInterval(5400))
      (new.windows, new.jobs) = (Example.usage.windows, Example.usage.jobs)
      edit(&new)
      return new
    }
    private let awake = Look(glance: Gallery.sample())
    private let rests = Look(glance: Gallery.sample { ($0.rule, $0.battery, $0.at) = (nil, 14, .now.addingTimeInterval(-7200)) })
    private func card(_ family: WidgetFamily, _ mood: Mood = .ready, @ViewBuilder _ content: () -> some View) -> some View {
      content().padding(14).frame(width: family == .systemMedium ? 338 : 160, height: 160).background { Sky(mood: mood) }.clipShape(.rect(cornerRadius: 24))
    }
    private func lock(_ family: WidgetFamily, @ViewBuilder _ content: () -> some View) -> some View {
      content().frame(width: family == .accessoryCircular ? 66 : 160, height: 66)
    }
    var body: some View {
      ScrollView {
        VStack(spacing: 12) {
          if look == "cards" {
            let start = Date.now.addingTimeInterval(-42)
            let states: [RequestActivity.ContentState] = [
              .init(line: "Finding a table for two", isOpen: true), .init(line: "Finding a table for two"),
              .init(doing: .asking, question: UUID(), asks: "Send this message?", isYesNo: true, isOpen: true),
              .init(doing: .asking, question: UUID(), asks: "Send this message?", isYesNo: true), .init(isOver: true), .init(isOver: true, hasFailed: true),
            ]
            ForEach(states.indices, id: \.self) { n in
              RequestCard(mac: "Studio Mac", started: start, state: states[n], isStale: false).background(.thinMaterial, in: .rect(cornerRadius: 24))
            }
            let rule = AwakeRule(until: .now.addingTimeInterval(5400))
            AwakeCard(mac: "Studio Mac", state: .init(since: .now, until: rule.until, story: "Until 5:30 PM"), isStale: false).background(.thinMaterial, in: .rect(cornerRadius: 24))
            AwakeCard(mac: "Studio Mac", state: .init(since: .now, story: "Until Claude and Codex are done"), isStale: false).background(.thinMaterial, in: .rect(cornerRadius: 24))
          } else {
            HStack {
              card(.systemSmall) { MacGlance(look: awake, family: .systemSmall) }
              card(.systemSmall, .asleep) { MacGlance(look: rests, family: .systemSmall) }
            }
            card(.systemMedium) { MacGlance(look: awake, family: .systemMedium) }
            HStack {
              card(.systemSmall) { LimitsGlance(look: awake, family: .systemSmall, plans: AwakeRule.Plan.allCases) }
              card(.systemSmall) { ChatsGlance(look: awake, family: .systemSmall) }
            }
            card(.systemMedium) { LimitsGlance(look: rests, family: .systemMedium, plans: AwakeRule.Plan.allCases) }
            HStack {
              card(.systemMedium) { ChatsGlance(look: awake, family: .systemMedium) }.scaleEffect(0.62).frame(width: 210, height: 100)
              card(.systemSmall) { AskGlance(family: .systemSmall) }.scaleEffect(0.62).frame(width: 100, height: 100)
            }
            HStack {
              lock(.accessoryCircular) { MacGlance(look: awake, family: .accessoryCircular) }
              lock(.accessoryCircular) { LimitsGlance(look: awake, family: .accessoryCircular, plans: [.claude]) }
              lock(.accessoryCircular) { ChatsGlance(look: awake, family: .accessoryCircular) }
              lock(.accessoryCircular) { AskGlance(family: .accessoryCircular) }
            }
            HStack {
              lock(.accessoryRectangular) { MacGlance(look: awake, family: .accessoryRectangular) }
              lock(.accessoryRectangular) { LimitsGlance(look: awake, family: .accessoryRectangular, plans: AwakeRule.Plan.allCases) }
            }
          }
        }
        .padding(8)
      }
    }
  }
#endif
