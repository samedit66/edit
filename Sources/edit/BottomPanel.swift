import SwiftUI

struct BottomPanel<Content: View>: View {
  let title: String
  let close: () -> Void
  let available: CGFloat
  @ViewBuilder var content: () -> Content
  @AppStorage("bottomPanelHeight", store: Preferences.shared) private var height = 220.0
  @GestureState private var offset = 0.0

  private func clamped(_ value: CGFloat) -> CGFloat {
    max(150, min(max(150, available - 155), value))
  }

  var body: some View {
    VStack(spacing: 0) {
      Divider().frame(height: 7).contentShape(Rectangle())
        .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
        .gesture(
          DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .updating($offset) { value, state, _ in state = value.translation.height }
            .onEnded { height = clamped(clamped(height) - $0.translation.height) }
        )
        .accessibilityLabel("Panel height")
        .accessibilityAdjustableAction { direction in
          height = clamped(height + (direction == .increment ? 20 : -20))
        }
      HStack {
        Text(title).fontWeight(.semibold)
        Spacer()
        Button(action: close) { Image(systemName: "xmark") }.help("Close Panel (Esc)")
          .keyboardShortcut(.cancelAction)
      }.padding(.horizontal, 12).padding(.bottom, 5)
      Divider()
      content().frame(maxWidth: .infinity, maxHeight: .infinity)
    }.frame(height: clamped(clamped(height) - offset))
  }
}
