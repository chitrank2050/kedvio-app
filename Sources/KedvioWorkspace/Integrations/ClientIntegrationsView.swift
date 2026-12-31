import SwiftUI

/// Read-only client registrations, grouped by the page that manages them.
struct ClientIntegrationsView: View {
    let report: ClientIntegrations
    var open: (WorkspaceSection) -> Void

    nonisolated static func groups(_ report: ClientIntegrations)
        -> (optimizer: [ClientIntegrations.Registration], mcp: [ClientIntegrations.Registration])
    {
        (
            report.integrations.filter { $0.mechanism != "scoped_mcp" },
            report.integrations.filter { $0.mechanism == "scoped_mcp" }
        )
    }

    var body: some View {
        let groups = Self.groups(report)
        VStack(alignment: .leading, spacing: KedvioTheme.Metric.gap) {
            table("Optimizer", rows: groups.optimizer, destination: .optimizer, preference: report.optimizerStatus)
            table("Kedvio server", rows: groups.mcp, destination: .mcp)
        }
    }

    private func table(
        _ title: String, rows: [ClientIntegrations.Registration],
        destination: WorkspaceSection, preference: String? = nil
    ) -> some View {
        KedvioCard(title, flush: true, headerBottomPadding: KedvioTheme.Space.m) {
            VStack(spacing: 0) {
                Hairline()
                if let preference {
                    CardRow(first: true) {
                        Text("Shared optimizer preference").font(KedvioFont.bodyMedium)
                        Spacer(minLength: 8)
                        StatusPill(preference == "On" ? .ok : preference == "Off" ? .neutral : .warn, preference)
                    }
                }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, registration in
                    row(registration, first: index == 0 && preference == nil)
                }
                CardRow(first: rows.isEmpty && preference == nil) {
                    Text("Change these on").foregroundStyle(KedvioTheme.inkSecondary)
                    Button(destination.rawValue) { open(destination) }.buttonStyle(.link)
                    Spacer(minLength: 0)
                }
                .font(KedvioFont.caption)
                .background(KedvioTheme.surfaceSunken.opacity(0.55))
            }
        }
    }

    private func row(_ registration: ClientIntegrations.Registration, first: Bool) -> some View {
        CardRow(first: first) {
            VStack(alignment: .leading, spacing: 2) {
                Text(registration.clientName).font(KedvioFont.bodyMedium).lineLimit(1)
                // The CLI's reason is precise but technical: kept for hover, not read aloud on every row.
                Text(registration.mechanismName).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                    .lineLimit(1)
            }
            .help(registration.reason)
            Spacer(minLength: 8)
            StatusPill(statusKind(registration.status), registration.statusLabel)
        }
        .accessibilityElement(children: .combine)
    }

    private func statusKind(_ status: String) -> StatusPill.Kind {
        switch status {
        case "configured": .ok
        case "not_configured": .neutral
        default: .warn
        }
    }
}
