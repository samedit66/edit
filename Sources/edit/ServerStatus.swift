import SwiftUI

struct ServerStatus: View {
  @ObservedObject var model: Workspace
  @AppStorage("theme", store: Preferences.shared) private var theme: Theme = .icy

  var showCheckTime = false

  var body: some View {
    let service = model.languageService
    let checking = model.checkingTools
    let server = service.selected ?? service.configuredServer
    HStack(spacing: 8) {
      if checking || [.starting, .restarting].contains(service.state) {
        ProgressView().controlSize(.small)
      } else if server == nil {
        Image(systemName: "server.rack").foregroundStyle(theme.muted)
      } else if service.ready {
        Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.atom)
      } else {
        Image(
          systemName: service.state == .restricted ? "lock.fill" : "exclamationmark.triangle.fill"
        )
        .foregroundStyle(theme.warning)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(server.map(service.registry.displayName) ?? "No LSP").fontWeight(.medium)
          .foregroundStyle(theme.text)
        if checking || server != nil {
          Text(checking ? "Checking tools…" : service.status).font(.callout)
            .foregroundStyle(theme.muted)
        }
      }
      if showCheckTime, !checking, service.state == .unavailable, let date = model.toolsCheckedAt {
        Spacer()
        Text("Checked \(date.formatted(date: .omitted, time: .standard))")
          .font(.caption).foregroundStyle(.secondary)
      }
    }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
  }
}

struct ServerAction: View {
  @ObservedObject var model: Workspace
  @AppStorage("theme", store: Preferences.shared) private var theme: Theme = .icy

  var body: some View {
    let service = model.languageService
    if service.selected != nil {
      let refresh = service.state == .unavailable
      let busy = model.checkingTools || [.starting, .restarting].contains(service.state)
      Button(refresh ? "Refresh Tools" : "Restart Server") {
        if refresh { model.updateTools() } else { service.restart() }
      }.buttonStyle(AccentButton(theme: theme)).disabled(busy)
    }
  }
}
