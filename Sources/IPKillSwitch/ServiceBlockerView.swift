import SwiftUI
import AppKit

private enum BlockerCategoryFilter: String, CaseIterable, Identifiable {
    case all
    case ai
    case aiAgents
    case gaming

    var id: String { rawValue }

    func title(l10n: L10n) -> String {
        switch self {
        case .all: return l10n.t("همه", "All")
        case .ai: return l10n.t("هوش مصنوعی", "AI Services")
        case .aiAgents: return l10n.t("ایجنت‌های AI", "AI Agents")
        case .gaming: return l10n.t("بازی‌سازی", "Gaming")
        }
    }
}

private final class ServiceBlockerUIState: ObservableObject {
    @Published var filter: BlockerCategoryFilter = .all
    @Published var searchText: String = ""
    @Published var expandedIDs: Set<String> = []
    @Published var newDomain: String = ""
    @Published var newCIDR: String = ""

    func toggleExpanded(_ id: String) {
        if expandedIDs.contains(id) {
            expandedIDs.remove(id)
        } else {
            expandedIDs.insert(id)
        }
    }
}

struct ServiceBlockerView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var blocker: ServiceBlockerController
    @StateObject private var ui = ServiceBlockerUIState()

    private var l10n: L10n { coordinator.l10n }

    private var filteredProfiles: [ServiceBlockProfile] {
        let base: [ServiceBlockProfile]
        switch ui.filter {
        case .all: base = ServiceBlockCatalog.allProfiles
        case .ai: base = ServiceBlockCatalog.aiProfiles
        case .aiAgents: base = ServiceBlockCatalog.aiAgentProfiles
        case .gaming: base = ServiceBlockCatalog.gamingProfiles
        }
        let q = ui.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { p in
            p.name.lowercased().contains(q) ||
            p.subtitleFA.lowercased().contains(q) ||
            p.subtitleEN.lowercased().contains(q) ||
            p.domains.contains(where: { $0.lowercased().contains(q) }) ||
            blocker.effectiveCIDRs(for: p).contains(where: { $0.lowercased().contains(q) })
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                antiTunnelCard
                quickAIAndGamingCard
                blockingModeCard
                providersCatalogCard
                customRulesCard
            }
            .padding(18)
        }
    }

    // MARK: - 1. Anti-Tunnel & VPN Bypass Guard Card

    private var antiTunnelCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Label(
                            l10n.t("محافظ ضد تونل و جلوگیری از دور زدن VPN", "Anti-Tunnel & VPN Bypass Guard"),
                            systemImage: "lock.trianglebadge.exclamationmark.fill"
                        )
                        .font(.headline)

                        if blocker.antiTunnelLockdownActive {
                            Text(l10n.t("فعال", "ACTIVE"))
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.blue.opacity(0.18))
                                .foregroundColor(.blue)
                                .clipShape(Capsule())
                        }
                    }
                    Text(l10n.t(
                        "جلوی تونل‌زنی خودسرانه اپلیکیشن‌ها، دور زدن VPN از کارت شبکه فیزیکی (en0/en1) و نشت DNS از طریق DoH/DoT را می‌گیرد.",
                        "Prevents apps from bypassing your VPN via en0/en1, opening covert proxy/VPN tunnels, or leaking DNS via DoH/DoT."
                    ))
                    .font(.caption)
                    .foregroundColor(.secondary)
                }

                Spacer()

                Button {
                    Task {
                        await blocker.toggleFullAntiTunnelLockdown(
                            vpnInterfaces: coordinator.snapshot.vpnInterfaces,
                            allowLAN: coordinator.settings.allowLANInFirewall,
                            l10n: l10n
                        )
                    }
                } label: {
                    Label(
                        blocker.fullAntiTunnelEnabled
                            ? l10n.t("غیرفعال‌سازی قفل ضد تونل", "Disable Lockdown")
                            : l10n.t("قفل کامل ضد تونل", "Enable Full Lockdown"),
                        systemImage: blocker.fullAntiTunnelEnabled ? "lock.open.fill" : "lock.shield.fill"
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(blocker.fullAntiTunnelEnabled ? .green : .blue)
                .controlSize(.small)
                .disabled(blocker.isApplying)

                Button(l10n.t("پاکسازی اضطراری", "Flush All")) {
                    Task { await blocker.emergencyFlushAll(l10n: l10n) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(blocker.isApplying)
            }

            Divider()

            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 9) {
                    Toggle(isOn: Binding(
                        get: { blocker.strictVPNOnlyGuard },
                        set: { blocker.strictVPNOnlyGuard = $0; blocker.hasPendingChanges = true }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.t("مسیریابی اجباری فقط از VPN (بلاک en0/en1)", "Strict VPN-Only Routing (Block en0/en1 Bypass)"))
                                .font(.subheadline.weight(.medium))
                            Text(l10n.t("در کرنل pf تمام ترافیک مستقیم خارج از تونل VPN را مسدود می‌کند.", "Drops all outbound traffic except active VPN tunnel interface(s), LAN & VPN server."))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }

                    Toggle(isOn: Binding(
                        get: { blocker.blockSelfTunnelingProtocols },
                        set: { blocker.blockSelfTunnelingProtocols = $0; blocker.hasPendingChanges = true }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.t("بلاک پورت‌های تونل‌زنی، پروکسی و VPN داخلی", "Block Self-Tunneling, Proxy & Nested-VPN Ports"))
                                .font(.subheadline.weight(.medium))
                            Text(l10n.t("بلاک SOCKS (1080)، Tor (9050/9150)، V2Ray/Clash/Shadowsocks، WARP (2408)، WireGuard (51820)، OpenVPN (1194)، IPsec/L2TP.", "Blocks SOCKS (1080), Tor (9050/9150), V2Ray/Clash/Shadowsocks, WARP (2408), WireGuard (51820), OpenVPN (1194), IPsec/L2TP."))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }

                    Toggle(isOn: Binding(
                        get: { blocker.blockSSHTunneling },
                        set: { blocker.blockSSHTunneling = $0; blocker.hasPendingChanges = true }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.t("بلاک تونل SSH خروجی (پورت TCP 22)", "Block Outbound SSH Tunneling (TCP Port 22)"))
                                .font(.subheadline.weight(.medium))
                            Text(l10n.t("اختیاری: جلوی SSH Port Forwarding را می‌گیرد.", "Optional: blocks SSH/SOCKS port forwarding (also blocks git over SSH)."))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 9) {
                    Toggle(isOn: Binding(
                        get: { blocker.blockDoHAndDoT },
                        set: { blocker.blockDoHAndDoT = $0; blocker.hasPendingChanges = true }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.t("بلاک DNS-over-HTTPS (DoH) و DoT (پورت 853)", "Block DNS-over-HTTPS (DoH) & DoT (Port 853)"))
                                .font(.subheadline.weight(.medium))
                            Text(l10n.t("اجازه نمی‌دهد مرورگرها و اپ‌ها با 1.1.1.1 یا 8.8.8.8 سیستم DNS و /etc/hosts را دور بزنند.", "Stops browsers & apps from bypassing system DNS and /etc/hosts via 1.1.1.1, 8.8.8.8, etc."))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }

                    Toggle(isOn: $blocker.antiTunnelProcessGuard) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.t("تشخیص زنده ابزارهای تونل‌زنی در Threat Monitor", "Live Self-Tunnel Process Detection"))
                                .font(.subheadline.weight(.medium))
                            Text(l10n.t("ابزارهای ngrok، cloudflared، tor، v2ray، xray، clash، sing-box، chisel، frpc، warp-svc و... را فوری شناسایی می‌کند.", "Flags ngrok, cloudflared, tor, v2ray, xray, clash, sing-box, chisel, frpc, warp-svc, etc. as Critical."))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }

                    Toggle(isOn: $blocker.autoKillTunnelProcesses) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.t("بستن خودکار پروسه‌های تونل‌زن غیرمجاز", "Auto-Terminate Unauthorized Tunnel Processes"))
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(blocker.autoKillTunnelProcesses ? .red : .primary)
                            Text(l10n.t("پروسه‌های تونل‌زن خارج از لیست مورد اعتماد را خودکار متوقف می‌کند.", "Automatically kills non-trusted self-tunneling binaries immediately on detection."))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                    .disabled(!blocker.antiTunnelProcessGuard)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 10) {
                Text(l10n.t("IP سرور VPN مجاز (اختیاری):", "Allowed VPN Server IP (Optional):"))
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
                TextField("e.g. 198.51.100.5", text: $blocker.allowedVPNServerIP)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 210)
                    .environment(\.layoutDirection, .leftToRight)
                Text(l10n.t("برای اینکه VPN اصلی شما هنگام بلاک پورت‌های تونل قطع نشود.", "Keeps your own VPN server reachable when blocking nested tunnel ports."))
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Spacer()
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(blocker.antiTunnelLockdownActive ? Color.blue.opacity(0.4) : Color.secondary.opacity(0.15), lineWidth: 1)
        )
    }

    // MARK: - 2. Quick AI & Gaming One-Click Blocker

    private var quickAIAndGamingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Label(
                        l10n.t("مسدودساز سریع هوش مصنوعی، ایجنت‌ها و شرکت‌های بازی", "One-Click AI, AI Agents & Gaming Blocker"),
                        systemImage: "hand.raised.shield.fill"
                    )
                    .font(.headline)
                    Text(l10n.t(
                        "مسدودسازی فوری بر اساس رنج IP شرکت‌ها (آپدیت خودکار فایروال pf) و نام دامنه (/etc/hosts + پاکسازی کش DNS).",
                        "Instantly block AI services, AI agents & gaming companies by auto-updated CIDR IP ranges (pf) and domains (/etc/hosts)."
                    ))
                    .font(.caption)
                    .foregroundColor(.secondary)
                }

                Spacer()

                Button {
                    Task {
                        _ = await blocker.refreshCompanyIPFeeds(
                            vpnInterfaces: coordinator.snapshot.vpnInterfaces,
                            allowLAN: coordinator.settings.allowLANInFirewall,
                            l10n: l10n,
                            autoApplyIfPasswordless: true,
                            isPasswordlessReady: coordinator.isPasswordlessFirewallReady
                        )
                    }
                } label: {
                    if blocker.isUpdatingIPFeeds {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(l10n.t("آپدیت IP...", "Updating IPs..."))
                        }
                    } else {
                        Label(l10n.t("آپدیت خودکار IP شرکت‌ها", "Update Company IPs"), systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(blocker.isUpdatingIPFeeds || blocker.isApplying)

                Button {
                    Task {
                        await blocker.applyAllRules(
                            vpnInterfaces: coordinator.snapshot.vpnInterfaces,
                            allowLAN: coordinator.settings.allowLANInFirewall,
                            l10n: l10n
                        )
                    }
                } label: {
                    if blocker.isApplying || blocker.isResolving {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(blocker.isResolving ? l10n.t("در حال Resolve...", "Resolving...") : l10n.t("در حال اعمال...", "Applying..."))
                        }
                    } else {
                        Label(
                            blocker.hasPendingChanges ? l10n.t("اعمال تغییرات الان", "Apply Changes Now") : l10n.t("اعمال قوانین", "Apply Rules"),
                            systemImage: "checkmark.shield.fill"
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(blocker.hasPendingChanges ? .orange : .accentColor)
                .disabled(blocker.isApplying || blocker.isResolving)
            }

            HStack(spacing: 12) {
                Button {
                    Task {
                        await blocker.setAllBlocked(
                            category: .ai,
                            blocked: !blocker.allAIBlocked,
                            vpnInterfaces: coordinator.snapshot.vpnInterfaces,
                            allowLAN: coordinator.settings.allowLANInFirewall,
                            l10n: l10n
                        )
                    }
                } label: {
                    HStack {
                        Image(systemName: blocker.allAIBlocked ? "checkmark.circle.fill" : "cpu.fill")
                        Text(blocker.allAIBlocked
                             ? l10n.t("رفع مسدودیت کل هوش مصنوعی‌ها", "Unblock All AI Services")
                             : l10n.t("بلاک کردن کل سرویس‌های هوش مصنوعی", "Block All AI Services"))
                            .fontWeight(.semibold)
                        Spacer()
                        Text("\(blocker.blockedAICount)/\(ServiceBlockCatalog.aiProfiles.count)")
                            .font(.caption.monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.22))
                            .clipShape(Capsule())
                    }
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(blocker.allAIBlocked ? .green : .red)
                .disabled(blocker.isApplying || blocker.isResolving)

                Button {
                    Task {
                        await blocker.setAllBlocked(
                            category: .aiAgents,
                            blocked: !blocker.allAIAgentsBlocked,
                            vpnInterfaces: coordinator.snapshot.vpnInterfaces,
                            allowLAN: coordinator.settings.allowLANInFirewall,
                            l10n: l10n
                        )
                    }
                } label: {
                    HStack {
                        Image(systemName: blocker.allAIAgentsBlocked ? "checkmark.circle.fill" : "brain")
                        Text(blocker.allAIAgentsBlocked
                             ? l10n.t("رفع مسدودیت ایجنت‌های AI", "Unblock All AI Agents")
                             : l10n.t("بلاک کل ایجنت‌های هوش مصنوعی", "Block All AI Agents"))
                            .fontWeight(.semibold)
                        Spacer()
                        Text("\(blocker.blockedAIAgentsCount)/\(ServiceBlockCatalog.aiAgentProfiles.count)")
                            .font(.caption.monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.22))
                            .clipShape(Capsule())
                    }
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(blocker.allAIAgentsBlocked ? .green : .orange)
                .disabled(blocker.isApplying || blocker.isResolving)

                Button {
                    Task {
                        await blocker.setAllBlocked(
                            category: .gaming,
                            blocked: !blocker.allGamingBlocked,
                            vpnInterfaces: coordinator.snapshot.vpnInterfaces,
                            allowLAN: coordinator.settings.allowLANInFirewall,
                            l10n: l10n
                        )
                    }
                } label: {
                    HStack {
                        Image(systemName: blocker.allGamingBlocked ? "checkmark.circle.fill" : "gamecontroller.fill")
                        Text(blocker.allGamingBlocked
                             ? l10n.t("رفع مسدودیت شرکت‌های بازی", "Unblock All Gaming")
                             : l10n.t("بلاک کردن کل شرکت‌های بازی", "Block All Gaming Companies"))
                            .fontWeight(.semibold)
                        Spacer()
                        Text("\(blocker.blockedGamingCount)/\(ServiceBlockCatalog.gamingProfiles.count)")
                            .font(.caption.monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.22))
                            .clipShape(Capsule())
                    }
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(blocker.allGamingBlocked ? .green : .purple)
                .disabled(blocker.isApplying || blocker.isResolving)
            }

            HStack(spacing: 16) {
                Label("\(l10n.t("دامنه‌های فعال:", "Active Domains:")) \(blocker.activeBlockedDomains.count)", systemImage: "globe")
                    .font(.caption.bold())
                    .foregroundColor(blocker.activeBlockedDomains.isEmpty ? .secondary : .blue)

                Label("\(l10n.t("رنج‌های IP فعال:", "Active IP/CIDRs:")) \(blocker.activeBlockedCIDRs.count)", systemImage: "network.badge.shield.half.filled")
                    .font(.caption.bold())
                    .foregroundColor(blocker.activeBlockedCIDRs.isEmpty ? .secondary : .red)

                if blocker.hasPendingChanges {
                    Label(l10n.t("تغییرات اعمال‌نشده — روی «اعمال تغییرات الان» کلیک کنید", "Unsaved changes — click 'Apply Changes Now'"), systemImage: "exclamationmark.circle.fill")
                        .font(.caption.bold())
                        .foregroundColor(.orange)
                } else if let msg = blocker.lastStatusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                } else if let feedMsg = blocker.lastIPFeedSummary {
                    Text(feedMsg)
                        .font(.caption)
                        .foregroundColor(.teal)
                        .lineLimit(1)
                }
                Spacer()
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    // MARK: - 3. Blocking Engine Options

    private var blockingModeCard: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(l10n.t("مسدودسازی با نام دامنه (/etc/hosts + DNS)", "Block by Domain Name (/etc/hosts + DNS flush)"), isOn: Binding(
                    get: { blocker.blockDomainsEnabled },
                    set: { blocker.blockDomainsEnabled = $0; blocker.hasPendingChanges = true }
                ))
                Toggle(l10n.t("مسدودسازی با رنج IP / CIDR (فایروال pf)", "Block Dedicated IP / CIDR Ranges (pf Firewall)"), isOn: Binding(
                    get: { blocker.blockCIDRsEnabled },
                    set: { blocker.blockCIDRsEnabled = $0; blocker.hasPendingChanges = true }
                ))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 8) {
                Toggle(l10n.t("شامل رنج IP مشترک گوگل (Gmail/YouTube هم بسته می‌شود)", "Include Google Shared Core IP Ranges (blocks Gmail/YouTube too)"), isOn: Binding(
                    get: { blocker.includeGoogleSharedCIDRs },
                    set: { blocker.includeGoogleSharedCIDRs = $0; blocker.hasPendingChanges = true }
                ))
                .foregroundColor(blocker.includeGoogleSharedCIDRs ? .orange : .primary)

                Toggle(l10n.t("تبدیل خودکار دامنه‌ها به IP واقعی در فایروال pf (Auto-Resolve)", "Auto-Resolve Blocked Domain IPs into pf Firewall"), isOn: Binding(
                    get: { blocker.resolveDomainsToPFEnabled },
                    set: { blocker.resolveDomainsToPFEnabled = $0; blocker.hasPendingChanges = true }
                ))

                Toggle(l10n.t("بروزرسانی خودکار رنج IP شرکت‌ها از فیدهای رسمی (هر ۲۴ ساعت)", "Auto-Update Company IP Ranges from Official Feeds (24h)"), isOn: $blocker.autoUpdateCompanyIPs)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.caption)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    // MARK: - 4. Providers Catalog

    private var providersCatalogCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Picker("", selection: $ui.filter) {
                    ForEach(BlockerCategoryFilter.allCases) { item in
                        Text(item.title(l10n: l10n)).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 360)

                Spacer()

                HStack {
                    Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                    TextField(l10n.t("جستجوی شرکت، دامنه یا رنج IP...", "Search provider, domain, or CIDR..."), text: $ui.searchText)
                        .textFieldStyle(.plain)
                    if !ui.searchText.isEmpty {
                        Button { ui.searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                .frame(width: 260)
            }

            LazyVStack(spacing: 8) {
                ForEach(filteredProfiles) { profile in
                    providerRow(profile)
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func providerRow(_ profile: ServiceBlockProfile) -> some View {
        let isBlocked = blocker.blockedServiceIDs.contains(profile.id)
        let isExpanded = ui.expandedIDs.contains(profile.id)
        let effectiveCIDRs = blocker.effectiveCIDRs(for: profile)
        let dynamicAdded = blocker.dynamicOnlyCIDRCount(for: profile)
        let categoryColor: Color = {
            switch profile.category {
            case .ai: return .blue
            case .aiAgents: return .orange
            case .gaming: return .purple
            }
        }()
        let categoryBadge: String = {
            switch profile.category {
            case .ai: return "AI"
            case .aiAgents: return "AI Agent"
            case .gaming: return "Gaming"
            }
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: profile.icon)
                    .font(.title3)
                    .foregroundColor(isBlocked ? .red : categoryColor)
                    .frame(width: 26)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(profile.name).font(.subheadline.bold())
                        Text(categoryBadge)
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(categoryColor.opacity(0.15))
                            .foregroundColor(categoryColor)
                            .clipShape(Capsule())
                        if !effectiveCIDRs.isEmpty {
                            Text("\(effectiveCIDRs.count) CIDRs")
                                .font(.caption2.monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.red.opacity(0.14))
                                .foregroundColor(.red)
                                .clipShape(Capsule())
                        }
                        if !profile.officialFeedURLs.isEmpty {
                            Text(dynamicAdded > 0
                                 ? l10n.t("آپدیت خودکار (+\(dynamicAdded))", "Auto-IP (+\(dynamicAdded))")
                                 : l10n.t("آپدیت خودکار IP", "Auto-IP"))
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.teal.opacity(0.15))
                                .foregroundColor(.teal)
                                .clipShape(Capsule())
                        }
                        Text("\(profile.domains.count) \(l10n.t("دامنه", "domains"))")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Text(l10n.t(profile.subtitleFA, profile.subtitleEN))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer()

                Button {
                    ui.toggleExpanded(profile.id)
                } label: {
                    Label(
                        isExpanded ? l10n.t("بستن", "Hide") : l10n.t("IP و دامنه‌ها", "IPs & Domains"),
                        systemImage: isExpanded ? "chevron.up" : "chevron.down"
                    )
                    .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Toggle("", isOn: Binding(
                    get: { isBlocked },
                    set: { _ in blocker.toggleService(profile.id) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            if isExpanded {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    if let warnFA = profile.sharedCIDRWarningFA, let warnEN = profile.sharedCIDRWarningEN {
                        Label(l10n.t(warnFA, warnEN), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }

                    if !effectiveCIDRs.isEmpty {
                        HStack {
                            Text(l10n.t("رنج‌های IP رسمی و بروزرسانی‌شده (CIDR):", "Official & Auto-Updated IP / CIDR Ranges:"))
                                .font(.caption.bold())
                            Spacer()
                            Button(l10n.t("کپی IPها", "Copy CIDRs")) {
                                coordinator.copyToClipboard(effectiveCIDRs.joined(separator: "\n"))
                            }
                            .buttonStyle(.borderless)
                            .font(.caption2)
                        }
                        Text(effectiveCIDRs.joined(separator: ", "))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundColor(.red)
                            .textSelection(.enabled)
                            .environment(\.layoutDirection, .leftToRight)
                    }

                    HStack {
                        Text(l10n.t("دامنه‌ها:", "Domains:"))
                            .font(.caption.bold())
                        Spacer()
                        Button(l10n.t("کپی دامنه‌ها", "Copy Domains")) {
                            coordinator.copyToClipboard(profile.domains.joined(separator: "\n"))
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                    }
                    Text(profile.domains.joined(separator: ", "))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(.secondary)
                        .textSelection(.enabled)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 10).fill(isBlocked ? Color.red.opacity(0.06) : Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(isBlocked ? Color.red.opacity(0.35) : Color.secondary.opacity(0.15), lineWidth: 1))
    }

    // MARK: - 5. Custom Domains & Custom CIDR Ranges

    private var customRulesCard: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Label(l10n.t("دامنه‌های مسدود دلخواه", "Custom Blocked Domains"), systemImage: "globe.badge.chevron.backward")
                    .font(.headline)

                HStack {
                    TextField("e.g. claude.ai", text: $ui.newDomain)
                        .textFieldStyle(.roundedBorder)
                        .environment(\.layoutDirection, .leftToRight)
                    Button(l10n.t("افزودن", "Add")) {
                        let raw = ui.newDomain
                        ui.newDomain = ""
                        blocker.addCustomDomain(raw)
                    }
                    .disabled(HostsBlockerHelper.normalizeDomain(ui.newDomain) == nil)
                }

                if blocker.customBlockedDomains.isEmpty {
                    Text(l10n.t("دامنه دلخواهی اضافه نشده است.", "No custom domains added."))
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    ForEach(blocker.customBlockedDomains.sorted(), id: \.self) { d in
                        HStack {
                            Text(d).font(.system(.caption, design: .monospaced))
                            Spacer()
                            Button { blocker.removeCustomDomain(d) } label: {
                                Image(systemName: "trash").foregroundColor(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

            VStack(alignment: .leading, spacing: 8) {
                Label(l10n.t("رنج‌های IP / CIDR دلخواه", "Custom Blocked IP / CIDR Ranges"), systemImage: "network.slash")
                    .font(.headline)

                HStack {
                    TextField("e.g. 160.79.104.0/21", text: $ui.newCIDR)
                        .textFieldStyle(.roundedBorder)
                        .environment(\.layoutDirection, .leftToRight)
                    Button(l10n.t("افزودن", "Add")) {
                        let raw = ui.newCIDR
                        ui.newCIDR = ""
                        blocker.addCustomCIDR(raw)
                    }
                    .disabled(!HostsBlockerHelper.isValidIPOrCIDR(ui.newCIDR))
                }

                if blocker.customBlockedCIDRs.isEmpty {
                    Text(l10n.t("رنج IP دلخواهی اضافه نشده است.", "No custom CIDR ranges added."))
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    ForEach(blocker.customBlockedCIDRs.sorted(), id: \.self) { c in
                        HStack {
                            Text(c).font(.system(.caption, design: .monospaced)).foregroundColor(.red)
                            Spacer()
                            Button { blocker.removeCustomCIDR(c) } label: {
                                Image(systemName: "trash").foregroundColor(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }
}
