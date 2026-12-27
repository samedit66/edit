import SwiftUI

struct BottomPanel<Content: View>: View {
  let title: String
  let close: () -> Void
  @ViewBuilder var content: () -> Content
  @AppStorage("bottomPanelHeight", store: Preferences.shared) private var height = 200.0
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text(title).fontWeight(.semibold)
        Spacer()
        Button(action: close) { Image(systemName: "xmark") }.help("Close Panel (Esc)")
          .keyboardShortcut(.cancelAction)
      }.padding(.horizontal, 12).padding(.vertical, 6)
      Divider()
      content().frame(maxWidth: .infinity, maxHeight: .infinity)
    }.frame(minHeight: 120, idealHeight: height)
      .background(
        GeometryReader { proxy in
          Color.clear.onChange(of: proxy.size.height) { _, value in
            if value >= 120 { height = value }
          }
        })
  }
}
