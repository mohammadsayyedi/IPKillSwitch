import SwiftUI
import AppKit
import UniformTypeIdentifiers

private final class FirewallRulesViewModel: ObservableObject {
    @Published var newBlockedIP: String = ""
    @Published var newBlockedDomain: String = ""
    @Published var newTrustedProcess: String = ""
    @Published var newThreatIP: String = ""
}

struct FirewallRulesView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var vm = FirewallRulesViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                // Top Action Bar: Backup Import / Export + Apply PF
                HStack {
                    Label("Firewall Rules, Domains & Threat Intelligence", systemImage: "shield.lefthalf.filled")
                        .font(.headline)
                    Spacer()
                    Button {
                        importRulesJSON()
                    } label: {
                        Label("Import JSON", systemImage: "square.and.arrow.down")
                    }
                    .controlSize(.small)

                    Button {
                        exportRulesJSON()
                    } label: {
                        Label("Export JSON", systemImage: "square.and.arrow.up")
                    }
                    .controlSize(.small)

                    Button("Apply PF Rules") {
                        Task { await appState.applyCurrentFirewallRules() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(appState.isApplyingFirewall)
                }

                // Blocked IPs/CIDRs & Blocked Domains Split
                HStack(alignment: .top, spacing: 16) {
                    // Blocked IPs & CIDRs Card
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Blocked IPs & CIDR Ranges", systemImage: "hand.raised.fill")
                            .font(.headline)

                        HStack {
                            TextField("IP or CIDR (e.g. 203.0.113.0/24)", text: $vm.newBlockedIP)
                                .textFieldStyle(.roundedBorder)
                            Button("Block") {
                                let ip = vm.newBlockedIP
                                vm.newBlockedIP = ""
                                Task { await appState.blockIP(ip) }
                            }
                            .disabled(!FirewallManager.isValidIPOrCIDR(vm.newBlockedIP))
                        }

                        if appState.blockedIPs.isEmpty {
                            Text("No individual IPs or CIDR blocks added yet.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(appState.blockedIPs.sorted(), id: \.self) { ip in
                                HStack {
                                    Image(systemName: "nosign")
                                        .foregroundColor(.red)
                                    Text(ip)
                                        .font(.system(.caption, design: .monospaced))
                                    Spacer()
                                    Button("Unblock") {
                                        Task { await appState.unblockIP(ip) }
                                    }
                                    .controlSize(.mini)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                    // Blocked Domains Card
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Blocked Domains (DNS → PF Table)", systemImage: "globe.badge.chevron.backward")
                            .font(.headline)

                        HStack {
                            TextField("Domain (e.g. tracker.example.com)", text: $vm.newBlockedDomain)
                                .textFieldStyle(.roundedBorder)
                            Button("Block") {
                                let dom = vm.newBlockedDomain
                                vm.newBlockedDomain = ""
                                Task { await appState.blockDomain(dom) }
                            }
                            .disabled(!FirewallManager.isValidDomain(vm.newBlockedDomain))
                        }

                        if appState.blockedDomains.isEmpty {
                            Text("Domains are resolved to IPv4/IPv6 addresses and added directly to the PF blocklist table.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(appState.blockedDomains.sorted(), id: \.self) { domain in
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Image(systemName: "nosign")
                                            .foregroundColor(.red)
                                        Text(domain)
                                            .font(.system(.caption, design: .monospaced).bold())
                                        Spacer()
                                        Button("Remove") {
                                            Task { await appState.unblockDomain(domain) }
                                        }
                                        .controlSize(.mini)
                                    }
                                    if let ips = appState.resolvedDomainIPs[domain], !ips.isEmpty {
                                        Text("Resolved: \(ips.joined(separator: ", "))")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundColor(.secondary)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
                }

                // Auto-Updating Threat Intelligence Feeds Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Auto-Updating Threat Intelligence Feeds", systemImage: "antenna.radiowaves.left.and.right")
                                .font(.headline)
                            Text("\(appState.downloadedFeedEntries.count) active C2 / malware indicators loaded from enabled feeds.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Toggle("Auto-Block Feed IPs in PF", isOn: $appState.enforceFeedsInFirewall)
                            .toggleStyle(.checkbox)
                            .font(.caption)
                            .onChange(of: appState.enforceFeedsInFirewall) { _ in
                                Task { await appState.applyCurrentFirewallRules() }
                            }

                        Button {
                            Task { await appState.updateThreatFeeds() }
                        } label: {
                            HStack(spacing: 4) {
                                if appState.isUpdatingFeeds {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                }
                                Text("Update Feeds Now")
                            }
                        }
                        .controlSize(.small)
                        .disabled(appState.isUpdatingFeeds)
                    }

                    Divider()

                    ForEach(appState.threatFeeds) { feed in
                        HStack(spacing: 12) {
                            Toggle("", isOn: Binding(
                                get: { feed.isEnabled },
                                set: { appState.toggleThreatFeed(id: feed.id, enabled: $0) }
                            ))
                            .labelsHidden()

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(feed.name)
                                        .font(.subheadline.bold())
                                    if feed.entryCount > 0 {
                                        Text("\(feed.entryCount) entries")
                                            .font(.caption2.monospaced())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Color.orange.opacity(0.15))
                                            .foregroundColor(.orange)
                                            .clipShape(Capsule())
                                    }
                                }
                                Text(feed.description)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                if let err = feed.lastError {
                                    Text("Error: \(err)")
                                        .font(.caption2)
                                        .foregroundColor(.red)
                                }
                            }

                            Spacer()

                            if let updated = feed.lastUpdated {
                                Text(updated, style: .relative)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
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

                    // Custom Threat Watchlist
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Custom Threat Watchlist", systemImage: "exclamationmark.triangle.fill")
                            .font(.headline)

                        HStack {
                            TextField("Malicious / C2 IP or CIDR", text: $vm.newThreatIP)
                                .textFieldStyle(.roundedBorder)
                            Button("Add") {
                                let ip = vm.newThreatIP
                                vm.newThreatIP = ""
                                appState.addThreatFeedIP(ip)
                            }
                            .disabled(!FirewallManager.isValidIPOrCIDR(vm.newThreatIP))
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

    private func exportRulesJSON() {
        guard let data = appState.exportRulesJSON() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "IPKillSwitch-RulesBackup.json"
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func importRulesJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            Task { _ = await appState.importRulesJSON(data: data) }
        }
    }
}
