import SwiftUI

private final class FirewallRulesViewModel: ObservableObject {
    @Published var newBlockedIP: String = ""
    @Published var newTrustedProcess: String = ""
    @Published var newThreatIP: String = ""
}

struct FirewallRulesView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var vm = FirewallRulesViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                // Blocked IPs Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Blocked Remote IPs (Active PF Firewall)", systemImage: "hand.raised.fill")
                            .font(.headline)
                        Spacer()
                        Button("Apply PF Rules") {
                            Task { await appState.applyCurrentFirewallRules() }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(appState.isApplyingFirewall)
                    }

                    HStack {
                        TextField("Enter IPv4 or IPv6 to block (e.g. 203.0.113.50)", text: $vm.newBlockedIP)
                            .textFieldStyle(.roundedBorder)
                        Button("Block IP") {
                            let ip = vm.newBlockedIP
                            vm.newBlockedIP = ""
                            Task { await appState.blockIP(ip) }
                        }
                        .disabled(!FirewallManager.isValidIP(vm.newBlockedIP))
                    }

                    if appState.blockedIPs.isEmpty {
                        Text("No individual IPs blocked yet. You can block any suspicious IP directly from the Threat Monitor tab.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(appState.blockedIPs.sorted(), id: \.self) { ip in
                            HStack {
                                Image(systemName: "nosign")
                                    .foregroundColor(.red)
                                Text(ip)
                                    .font(.system(.body, design: .monospaced))
                                Spacer()
                                Button("Unblock") {
                                    Task { await appState.unblockIP(ip) }
                                }
                                .controlSize(.small)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                HStack(alignment: .top, spacing: 16) {
                    // Trusted Processes (Allowlist)
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Trusted Processes (Allowlist)", systemImage: "checkmark.shield.fill")
                            .font(.headline)

                        HStack {
                            TextField("Process name or path", text: $vm.newTrustedProcess)
                                .textFieldStyle(.roundedBorder)
                            Button("Add") {
                                let name = vm.newTrustedProcess.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !name.isEmpty else { return }
                                vm.newTrustedProcess = ""
                                Task { await appState.trustProcess(name) }
                            }
                            .disabled(vm.newTrustedProcess.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if appState.trustedProcesses.isEmpty {
                            Text("No custom trusted processes.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(appState.trustedProcesses.sorted(), id: \.self) { proc in
                                HStack {
                                    Text(proc)
                                        .font(.system(.caption, design: .monospaced))
                                    Spacer()
                                    Button {
                                        Task { await appState.untrustProcess(proc) }
                                    } label: {
                                        Image(systemName: "trash")
                                            .foregroundColor(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                    // Threat Intelligence Watchlist
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Threat Intelligence Watchlist", systemImage: "exclamationmark.triangle.fill")
                            .font(.headline)

                        HStack {
                            TextField("Malicious / C2 IP", text: $vm.newThreatIP)
                                .textFieldStyle(.roundedBorder)
                            Button("Add") {
                                let ip = vm.newThreatIP
                                vm.newThreatIP = ""
                                appState.addThreatFeedIP(ip)
                            }
                            .disabled(!FirewallManager.isValidIP(vm.newThreatIP))
                        }

                        if appState.threatFeedIPs.isEmpty {
                            Text("Watchlist is empty.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(appState.threatFeedIPs.sorted(), id: \.self) { ip in
                                HStack {
                                    Text(ip)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundColor(.orange)
                                    Spacer()
                                    Button {
                                        appState.removeThreatFeedIP(ip)
                                    } label: {
                                        Image(systemName: "trash")
                                            .foregroundColor(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
                }

                // Live PF Rules Preview
                VStack(alignment: .leading, spacing: 8) {
                    Label("Generated macOS Packet Filter (pf) Rules — Anchor: \(FirewallManager.anchorName)", systemImage: "terminal")
                        .font(.headline)
                    Text(appState.generatedPFRules)
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                        .textSelection(.enabled)
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
            }
            .padding(20)
        }
    }
}
