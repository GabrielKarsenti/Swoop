import ActivityKit
import SwiftUI
import WidgetKit

struct RequestLive: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: RequestActivity.self) { context in
      RequestCard(mac: context.attributes.mac, started: context.attributes.started, state: context.state, isStale: context.isStale)
        .activityBackgroundTint(nil).widgetURL(Place.home.link)
    } dynamicIsland: { context in
      let state = context.state
      let mood = RequestCard.mood(state)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) { MoodBadge(mood: mood, side: 36).padding(.leading, 4) }
        DynamicIslandExpandedRegion(.trailing) {
          if !state.isOver, state.question == nil, !context.isStale {
            Button(intent: StopRequest()) { Image(systemName: "stop.fill").accessibilityLabel("Stop") }.buttonBorderShape(.circle).tint(.red)
          }
        }
        DynamicIslandExpandedRegion(.center) {
          Text(RequestCard.title(state, isStale: context.isStale)).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
        }
        DynamicIslandExpandedRegion(.bottom) {
          // Only on a phone that is open, in the hand of who asked.
          VStack(spacing: 8) {
            let words = state.question == nil ? state.line : state.asks
            if !words.isEmpty { Text(words).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
            if let question = state.question, state.isYesNo { YesNo(question: question) }
          }
        }
      } compactLeading: {
        Image(systemName: mood.symbol).foregroundStyle(state.question == nil ? Color.swoop : .ask)
      } compactTrailing: {
        if state.isOver {
          Image(systemName: state.hasFailed ? "xmark" : "checkmark").foregroundStyle(state.hasFailed ? Color.red : .green)
        } else if state.question != nil {
          Text("Answer").font(.caption.weight(.semibold)).foregroundStyle(Color.ask)
        } else if !context.isStale {
          Text(context.attributes.started, style: .timer).font(.caption.monospacedDigit()).multilineTextAlignment(.trailing).frame(width: 40)
        }
      } minimal: {
        Image(systemName: mood.symbol).foregroundStyle(state.question == nil ? Color.swoop : .ask)
      }
      .widgetURL(Place.home.link)
    }
  }
}

struct AwakeLive: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: AwakeActivity.self) { context in
      AwakeCard(mac: context.attributes.mac, state: context.state, isStale: context.isStale)
        .activityBackgroundTint(nil).widgetURL(Place.mac.link)
    } dynamicIsland: { context in
      let state = context.state
      let isOver = context.isStale && state.until != nil
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) { Moon(isOn: !isOver, size: 32).padding(.leading, 4) }
        DynamicIslandExpandedRegion(.trailing) {
          if let until = state.until, !isOver {
            Text(timerInterval: state.since...max(until, state.since), countsDown: true).font(.headline.monospacedDigit()).multilineTextAlignment(.trailing).frame(width: 74)
          }
        }
        DynamicIslandExpandedRegion(.center) {
          Text(isOver ? "\(context.attributes.mac) can sleep again" : "\(context.attributes.mac) stays awake").font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        DynamicIslandExpandedRegion(.bottom) { if !isOver { HStack(spacing: 8) { AwakeButtons(hasTime: state.until != nil) } } }
      } compactLeading: {
        Moon(isOn: !isOver, size: 18)
      } compactTrailing: {
        if let until = state.until, !isOver {
          Text(timerInterval: state.since...max(until, state.since), countsDown: true).font(.caption.monospacedDigit()).multilineTextAlignment(.trailing).frame(width: 52)
        }
      } minimal: {
        Moon(isOn: !isOver, size: 18)
      }
      .widgetURL(Place.mac.link)
    }
  }
}
