import SwiftUI
import AppKit

enum SiteCategoryFilter: String, CaseIterable, Identifiable {
    case all
    case iranian
    case global
    case custom

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.all, .persian): return "همه"
        case (.all, .english): return "All"
        case (.iranian, .persian): return "ایرانی"
        case (.iranian, .english): return "Iranian"
        case (.global, .persian): return "بین‌المللی"
        case (.global, .english): return "Global"
        case (.custom, .persian): return "سفارشی"
        case (.custom, .english): return "Custom"
        }
    }
}

final class SitePingViewState: ObservableObject {
    @Published var selectedFilter: SiteCategoryFilter = .all
    @Published var newSiteName: String = ""
    @Published var newSiteURL: String = ""
    @Published var newSiteCategory: SiteCategory = .iranian
}

struct SitePingView: View {
    @ObservedObject var coordinator: AppCoordinator
    @StateObject private var ui = SitePingViewState()

    private var l10n: L10n { coordinator.l10n }

    private var filteredSites: [PingSiteTarget] {
        switch ui.selectedFilter {
        case .all:
            return coordinator.settings.pingSites
        case .iranian:
            return coordinator.settings.pingSites.filter { $0.category == .iranian }
        case .global:
            return coordinator.settings.pingSites.filter { $0.category == .global }
        case .custom:
            return coordinator.settings.pingSites.filter { $0.category == .custom }
        }
    }

    private var reachableCount: Int {
        coordinator.settings.pingSites.filter {
            coordinator.sitePingResults[$0.id]?.status.isReachable == true
        }.count
    }

    private var blockedCount: Int {
        coordinator.settings.pingSites.filter {
            coordinator.sitePingResults[$0.id]?.status.isBlocked == true
        }.count
    }

    private var unreachableCount: Int {
        coordinator.settings.pingSites.filter {
            coordinator.sitePingResults[$0.id]?.status.isUnreachable == true
        }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top Summary & Controls
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    // Current IP Context
                    HStack(spacing: 8) {
                        if !coordinator.snapshot.countryFlag.isEmpty {
                            Text(coordinator.snapshot.countryFlag)
                                .font(.title2)
                        } else {
                            Image(systemName: "globe")
                                .font(.title3)
                                .foregroundColor(.accentColor)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.t("بررسی دسترسی سایت‌ها با IP فعلی", "Site Reachability with Current IP"))
                                .font(.headline)
                            HStack(spacing: 6) {
                                Text(coordinator.snapshot.publicIP)
                                    .font(.caption.monospaced().weight(.semibold))
                                if !coordinator.snapshot.locationSummary.isEmpty {
                                    Text("• \(coordinator.snapshot.locationSummary)")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }

                    Spacer()

                    // Summary Badges
                    HStack(spacing: 8) {
                        summaryBadge(
                            count: reachableCount,
                            label: l10n.t("باز", "Open"),
                            color: .green,
                            icon: "checkmark.circle.fill"
                        )
                        summaryBadge(
                            count: blockedCount,
                            label: l10n.t("مسدود", "Blocked"),
                            color: .orange,
                            icon: "hand.raised.fill"
                        )
                        summaryBadge(
                            count: unreachableCount,
                            label: l10n.t("قطع", "Down"),
                            color: .red,
                            icon: "xmark.circle.fill"
                        )
                    }

                    Button {
                        coordinator.checkAllSites()
                    } label: {
                        HStack(spacing: 6) {
                            if coordinator.isCheckingSites {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "antenna.radiowaves.left.and.right")
                            }
                            Text(coordinator.isCheckingSites
                                 ? l10n.t("در حال تست...", "Checking...")
                                 : l10n.t("تست همه", "Check All"))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(coordinator.isCheckingSites)
                }

                HStack(spacing: 12) {
                    Picker("", selection: $ui.selectedFilter) {
                        ForEach(SiteCategoryFilter.allCases) { filter in
                            Text(filter.title(lang: coordinator.settings.language)).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 320)

                    Spacer()

                    Toggle(
                        l10n.t("تست خودکار با تغییر IP", "Auto-check on IP change"),
                        isOn: $coordinator.settings.autoCheckSitesOnIPChange
                    )
                    .toggleStyle(.checkbox)
                    .font(.caption)

                    Button(l10n.t("بازگردانی پیش‌فرض‌ها", "Reset Defaults")) {
                        coordinator.resetDefaultPingSites()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(16)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))

            Divider()

            // Main Scrollable Content: External DNS Leak Test + Site List
            ScrollView {
                VStack(spacing: 14) {
                    dnsLeakCard

                    LazyVStack(spacing: 8) {
                        ForEach(filteredSites) { site in
                            siteRow(site)
                        }
                    }
                }
                .padding(16)
            }

            Divider()

            // Add Custom Site Bar
            HStack(spacing: 10) {
                TextField(l10n.t("نام سایت (مثلاً باما)", "Site name (e.g. Digikala)"), text: $ui.newSiteName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)

                TextField(l10n.t("آدرس سایت (مثلاً digikala.com)", "Domain or URL (e.g. digikala.com)"), text: $ui.newSiteURL)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { addSiteAction() }

                Picker("", selection: $ui.newSiteCategory) {
                    ForEach(SiteCategory.allCases) { cat in
                        Text(cat.title(lang: coordinator.settings.language)).tag(cat)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 115)

                Button {
                    addSiteAction()
                } label: {
                    Label(l10n.t("افزودن سایت", "Add Site"), systemImage: "plus.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(ui.newSiteURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .onAppear {
            if coordinator.sitePingResults.isEmpty && !coordinator.isCheckingSites {
                coordinator.checkAllSites()
            }
            if coordinator.dnsLeakReport.verdict == .idle && !coordinator.isTestingDNSLeak {
                coordinator.runDNSLeakTest()
            }
        }
    }

    @ViewBuilder
    private var dnsLeakCard: some View {
        let report = coordinator.dnsLeakReport
        let accent = dnsVerdictColor(report.verdict)

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: dnsVerdictIcon(report.verdict))
                    .font(.title3)
                    .foregroundColor(accent)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(l10n.t("تست واقعی نشتی DNS (خارجی)", "Real External DNS Leak Test"))
                            .font(.headline)
                        Text(dnsVerdictBadge(report.verdict))
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(accent.opacity(0.16))
                            .foregroundColor(accent)
                            .cornerRadius(6)
                    }

                    let summary = coordinator.settings.language == .persian ? report.summaryFA : report.summaryEN
                    if !summary.isEmpty {
                        Text(summary)
                            .font(.caption)
                            .foregroundColor(report.verdict == .leaking ? .red : .secondary)
                    } else if case .error(let msg) = report.verdict {
                        Text(msg)
                            .font(.caption)
                            .foregroundColor(.red)
                    } else {
                        Text(l10n.t("بررسی می‌کند درخواست‌های DNS مک دقیقاً از کدام سرور و کشور پاسخ می‌گیرند.", "Checks which external DNS resolvers and countries actually handle your macOS DNS queries."))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

                Button {
                    coordinator.runDNSLeakTest()
                } label: {
                    HStack(spacing: 6) {
                        if coordinator.isTestingDNSLeak {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                        }
                        Text(coordinator.isTestingDNSLeak
                             ? l10n.t("در حال تست...", "Testing...")
                             : l10n.t("تست نشتی DNS", "Test DNS Leak"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(report.verdict == .leaking ? .red : .accentColor)
                .disabled(coordinator.isTestingDNSLeak)
            }

            if !report.resolvers.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.t("سرورهای DNS خروجی شناسایی‌شده (\(report.resolvers.count)):", "Detected External DNS Resolvers (\(report.resolvers.count)):"))
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)

                    ForEach(report.resolvers) { res in
                        HStack(spacing: 8) {
                            Text(res.flag.isEmpty ? "🌐" : res.flag)
                            Text(res.ip)
                                .font(.caption.monospaced().weight(.semibold))
                            if !res.countryName.isEmpty {
                                Text("• \(res.countryName)")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            if !res.org.isEmpty {
                                Text(res.org)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(nsColor: .windowBackgroundColor).opacity(0.7))
                        .cornerRadius(6)
                    }
                }
            }

            HStack(spacing: 16) {
                Toggle(
                    l10n.t("تست خودکار نشتی DNS با تغییر IP", "Auto-test DNS leak on IP change"),
                    isOn: $coordinator.settings.autoCheckDNSLeakOnIPChange
                )
                .toggleStyle(.checkbox)
                .font(.caption)

                Toggle(
                    l10n.t("اجرای کیل سوییچ در صورت نشتی قطعی DNS", "Trigger Kill Switch on confirmed DNS leak"),
                    isOn: $coordinator.settings.triggerOnExternalDNSLeak
                )
                .toggleStyle(.checkbox)
                .font(.caption)

                Spacer()
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(accent.opacity(report.verdict == .leaking ? 0.7 : 0.3), lineWidth: report.verdict == .leaking ? 1.5 : 1)
        )
    }

    private func dnsVerdictColor(_ verdict: DNSLeakVerdict) -> Color {
        switch verdict {
        case .idle: return .gray
        case .testing: return .blue
        case .safe: return .green
        case .warning: return .orange
        case .leaking, .error: return .red
        }
    }

    private func dnsVerdictIcon(_ verdict: DNSLeakVerdict) -> String {
        switch verdict {
        case .idle: return "shield"
        case .testing: return "arrow.triangle.2.circlepath"
        case .safe: return "checkmark.shield.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .leaking: return "exclamationmark.shield.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private func dnsVerdictBadge(_ verdict: DNSLeakVerdict) -> String {
        switch verdict {
        case .idle: return l10n.t("تست نشده", "Not Tested")
        case .testing: return l10n.t("در حال بررسی...", "Testing...")
        case .safe: return l10n.t("امن — بدون نشتی", "Safe — No Leak")
        case .warning: return l10n.t("احتمال نشتی", "Possible Leak")
        case .leaking: return l10n.t("نشتی DNS!", "DNS LEAK!")
        case .error: return l10n.t("خطا", "Error")
        }
    }

    private func addSiteAction() {
        let trimmedURL = ui.newSiteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty else { return }
        let trimmedName = ui.newSiteName.trimmingCharacters(in: .whitespacesAndNewlines)
        coordinator.addPingSite(
            name: trimmedName.isEmpty ? trimmedURL : trimmedName,
            urlString: trimmedURL,
            category: ui.newSiteCategory
        )
        ui.newSiteName = ""
        ui.newSiteURL = ""
    }

    @ViewBuilder
    private func summaryBadge(count: Int, label: String, color: Color, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundColor(color)
            Text("\(count)")
                .font(.caption.monospacedDigit().bold())
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.12))
        .cornerRadius(6)
    }

    @ViewBuilder
    private func siteRow(_ site: PingSiteTarget) -> some View {
        let result = coordinator.sitePingResults[site.id]
        let status = result?.status ?? .idle

        HStack(spacing: 12) {
            // Status Indicator Dot
            Circle()
                .fill(statusColor(for: status))
                .frame(width: 10, height: 10)

            // Site Info
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(site.name)
                        .font(.subheadline.weight(.semibold))
                    Text(site.category.title(lang: coordinator.settings.language))
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(categoryColor(site.category).opacity(0.15))
                        .foregroundColor(categoryColor(site.category))
                        .cornerRadius(4)
                }
                Text(site.displayHost)
                    .font(.caption.monospaced())
                    .foregroundColor(.secondary)
            }

            Spacer()

            // Status & Latency
            statusBadgeView(status: status)

            // Actions
            HStack(spacing: 4) {
                Button {
                    coordinator.checkSingleSite(site)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(l10n.t("تست مجدد این سایت", "Re-check this site"))

                Button {
                    let normalized = site.urlString.hasPrefix("http") ? site.urlString : "https://\(site.urlString)"
                    if let url = URL(string: normalized) {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Image(systemName: "safari")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(l10n.t("باز کردن در مرورگر", "Open in browser"))

                Button {
                    coordinator.removePingSite(site)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundColor(.red.opacity(0.8))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(l10n.t("حذف سایت", "Remove site"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(statusColor(for: status).opacity(0.25), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func statusBadgeView(status: SitePingStatus) -> some View {
        switch status {
        case .idle:
            Text(l10n.t("بررسی نشده", "Not checked"))
                .font(.caption)
                .foregroundColor(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.secondary.opacity(0.12))
                .cornerRadius(6)

        case .checking:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text(l10n.t("در حال بررسی...", "Checking..."))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)

        case .reachable(let code, let latencyMs):
            HStack(spacing: 6) {
                Label(
                    l10n.t("باز می‌شود (\(code))", "Open (\(code))"),
                    systemImage: "checkmark.circle.fill"
                )
                .font(.caption.weight(.semibold))
                .foregroundColor(.green)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.green.opacity(0.14))
                .cornerRadius(6)

                Text("\(latencyMs) ms")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundColor(latencyColor(latencyMs))
                    .frame(minWidth: 58, alignment: .trailing)
            }

        case .blocked(let code, let latencyMs, let reason):
            HStack(spacing: 6) {
                Label(
                    l10n.t("مسدود / تحریم (\(code))", "Blocked (\(code))"),
                    systemImage: "hand.raised.fill"
                )
                .font(.caption.weight(.semibold))
                .foregroundColor(.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.16))
                .cornerRadius(6)
                .help(reason)

                Text("\(latencyMs) ms")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
                    .frame(minWidth: 58, alignment: .trailing)
            }

        case .unreachable(let reason):
            Label(
                l10n.t("در دسترس نیست (\(reason))", "Unreachable (\(reason))"),
                systemImage: "xmark.circle.fill"
            )
            .font(.caption.weight(.semibold))
            .foregroundColor(.red)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.red.opacity(0.14))
            .cornerRadius(6)
        }
    }

    private func statusColor(for status: SitePingStatus) -> Color {
        switch status {
        case .idle: return .gray
        case .checking: return .blue
        case .reachable: return .green
        case .blocked: return .orange
        case .unreachable: return .red
        }
    }

    private func latencyColor(_ ms: Int) -> Color {
        if ms < 300 { return .green }
        if ms < 900 { return .orange }
        return .red
    }

    private func categoryColor(_ category: SiteCategory) -> Color {
        switch category {
        case .iranian: return .teal
        case .global: return .blue
        case .custom: return .purple
        }
    }
}
