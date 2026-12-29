import SwiftUI

extension View {
  /// Rows on the same cards as on the phone. Before macOS 15 they get the system’s own gray ones.
  @ViewBuilder func cardForm() -> some View {
    if #available(macOS 15, *) { formStyle(CardForm()) } else { formStyle(.grouped) }
  }
}

/// The Mac’s grouped form doesn’t let anyone change what is behind its rows, so this one lays them out itself.
@available(macOS 15, *)
private struct CardForm: FormStyle {
  func makeBody(configuration: Configuration) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        ForEach(sections: configuration.content) { section in
          VStack(alignment: .leading, spacing: 8) {
            if !section.header.isEmpty { section.header.font(.headline).padding(.horizontal, 14) }
            if !section.content.isEmpty {
              // Lazy, because there can be hundreds of chats.
              LazyVStack(spacing: 0) {
                ForEach(section.content) { row in
                  row.padding(.horizontal, 14).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
                  if row.id != section.content.last?.id { Divider().padding(.horizontal, 14) }
                }
              }
              .card()
            }
            if !section.footer.isEmpty { section.footer.font(.callout).foregroundStyle(Color.onSky).padding(.horizontal, 14) }
          }
        }
      }
      .padding(24)
      .frame(maxWidth: 820, alignment: .leading)
      .frame(maxWidth: .infinity)
    }
    .toggleStyle(CardSwitch()).labeledContentStyle(CardLine())
  }
}
@available(macOS 15, *)
private struct CardSwitch: ToggleStyle {
  func makeBody(configuration: Configuration) -> some View {
    LabeledContent {
      Toggle(isOn: configuration.$isOn) { configuration.label }.labelsHidden().toggleStyle(.switch).controlSize(.mini)
    } label: {
      // The switch says it too.
      configuration.label.accessibilityHidden(true)
    }
  }
}
/// Words at the start, the control at the end. A second line of words is a detail.
@available(macOS 15, *)
private struct CardLine: LabeledContentStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Group(subviews: configuration.label) { lines in
          ForEach(lines) { line in
            if line.id == lines.first?.id { line } else { line.font(.callout).foregroundStyle(Color.onCard) }
          }
        }
        .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      configuration.content.foregroundStyle(Color.onCard)
    }
  }
}
