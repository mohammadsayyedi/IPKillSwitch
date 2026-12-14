import SwiftUI

private final class FirewallRulesViewModel: ObservableObject {
    @Published var newBlockedIP: String = ""
    @Published var newTrustedProcess: String = ""
    @Published var newThreatIP: String = ""
    @Published var newAppRuleName: String = ""
    @Published var newAppRuleAction: AppFirewallAction = .block
    @Published var newAppAutoKill: Bool = true
}

struct FirewallRulesView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var vm = FirewallRulesViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                // Blocked IPs & CIDRs Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Blocked Remote IPs & CIDR Subnets (Active PF Firewall)", systemImage: "hand.raised.fill")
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
                        TextField("Enter IPv4, IPv6, or CIDR subnet (e.g. 203.0.113.50 or 185.220.0.0/16)", text: $vm.newBlockedIP)
                            .textFieldStyle(.roundedBorder)
                        Button("Block IP / CIDR") {
                            let ip = vm.newBlockedIP
                            vm.newBlockedIP = ""
                            Task { await appState.blockIP(ip) }
                        }
                        .disabled(!FirewallManager.isValidIPOrCIDR(vm.newBlockedIP))
                    }

                    if appState.blockedIPs.isEmpty {
                        Text("No individual IPs or CIDRs blocked yet. You can block any suspicious IP directly from Threat Monitor.")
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
                            .padding(.vertical, 2)
                        }
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                // Per-App Firewall Rules Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Per-App Firewall Policies", systemImage: "app.badge.checkmark")
                            .font(.headline)
                        Spacer()
                        Toggle("Interactive New-App Alerts", isOn: $appState.interactiveAlertMode)
                            .font(.caption)
                            .toggleStyle(.checkbox)
                    }

                    HStack {
                        TextField("Process name (e.g. curl, python3, MyApp)", text: $vm.newAppRuleName)
                            .textFieldStyle(.roundedBorder)
                        Picker("Action", selection: $vm.newAppRuleAction) {
                            ForEach(AppFirewallAction.allCases) { act in
                                Text(act.rawValue).tag(act)
                            }
                        }
                        .frame(width: 90)
                        if vm.newAppRuleAction == .block {
                            Toggle("Auto-Kill", isOn: $vm.newAppAutoKill)
                                .toggleStyle(.checkbox)
                                .font(.caption)
                        }
                        Button("Add Rule") {
                            let name = vm.newAppRuleName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !name.isEmpty else { return }
                            vm.newAppRuleName = ""
                            Task {
                                await appState.setAppRule(
                                    processName: name,
                                    action: vm.newAppRuleAction,
                                    autoKill: vm.newAppRuleAction == .block ? vm.newAppAutoKill : false
                                )
                            }
                        }
                        .disabled(vm.newAppRuleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if appState.appFirewallRules.isEmpty {
                        Text("No Per-App rules defined yet. Add a rule above or right-click any process in Threat Monitor.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(appState.appFirewallRules.values.sorted(by: { $0.processName < $1.processName })) { rule in
                            HStack {
                                Text(rule.action.rawValue.uppercased())
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(rule.action.color.opacity(0.18))
                                    .foregroundColor(rule.action.color)
                                    .clipShape(Capsule())
                                Text(rule.processName)
                                    .font(.system(.subheadline, design: .monospaced).bold())
                                if rule.action == .block && rule.autoKillOnViolation {
                                    Text("AUTO-KILL")
                                        .font(.system(size: 9, weight: .bold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.orange.opacity(0.2))
                                        .foregroundColor(.orange)
                                        .clipShape(Capsule())
                                }
                                Spacer()
                                Button {
                                    Task { await appState.removeAppRule(processName: rule.processName) }
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundColor(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                // Live Threat Intelligence Feeds Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Live Threat Intelligence Feeds (\(appState.combinedThreatIndicators.count) Indicators)", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.headline)
                        Spacer()
                        Button {
                            Task { await appState.syncThreatFeeds() }
                        } label: {
                            HStack(spacing: 4) {
                                if appState.isSyncingThreatFeeds {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                }
                                Text("Sync Live Feeds")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(appState.isSyncingThreatFeeds)
                    }

                    ForEach(appState.threatFeedSources) { source in
                        HStack {
                            Toggle("", isOn: Binding(
                                get: { source.enabled },
                                set: { _ in appState.toggleFeedSource(id: source.id) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.checkbox)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.name)
                                    .font(.subheadline.weight(.medium))
                                Text(source.url)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            if source.entryCount > 0 {
                                Text("\(source.entryCount) entries")
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.orange)
                            }
                            if let synced = source.lastSynced {
                                Text(synced, style: .time)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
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

                    // Custom Threat Watchlist
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Custom Threat Watchlist (IP / CIDR)", systemImage: "exclamationmark.triangle.fill")
                            .font(.headline)

                        HStack {
                            TextField("Malicious IP or CIDR", text: $vm.newThreatIP)
                                .textFieldStyle(.roundedBorder)
                            Button("Add") {
                                let ip = vm.newThreatIP
                                vm.newThreatIP = ""
                                appState.addThreatFeedIP(ip)
                            }
                            .disabled(!FirewallManager.isValidIPOrCIDR(vm.newThreatIP))
                        }

                        if appState.threatFeedIPs.isEmpty {
                            Text("Custom watchlist is empty.")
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
