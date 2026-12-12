import SwiftUI

private final class PersistenceViewModel: ObservableObject {
    @Published var searchText: String = ""
    @Published var onlySuspicious: Bool = false
    @Published var selectedScope: PersistenceScope? = nil
    @Published var pendingUnloadItem: PersistenceItem? = nil
}

struct PersistenceView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var vm = PersistenceViewModel()

    private var filteredItems: [PersistenceItem] {
        appState.persistenceItems.filter { item in
            if vm.onlySuspicious && !item.isSuspicious { return false }
            if let scope = vm.selectedScope, item.scope != scope { return false }
            let q = vm.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !q.isEmpty {
                return item.label.lowercased().contains(q)
                    || item.executablePath.lowercased().contains(q)
                    || item.plistPath.lowercased().contains(q)
            }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Scope", selection: $vm.selectedScope) {
                    Text("All").tag(PersistenceScope?.none)
                    ForEach(PersistenceScope.allCases, id: \.self) { scope in
                        Text(scope.rawValue).tag(PersistenceScope?.some(scope))
                    }
                }
                .frame(maxWidth: 200)

                Toggle("Suspicious Only", isOn: $vm.onlySuspicious)
                    .toggleStyle(.checkbox)

                TextField("Search LaunchAgents, Daemons, paths...", text: $vm.searchText)
                    .textFieldStyle(.roundedBorder)

                Spacer()

                Button {
                    Task { await appState.scanPersistence() }
                } label: {
                    HStack(spacing: 4) {
                        if appState.isScanningPersistence {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text("Rescan")
                    }
                }
                .controlSize(.small)
                .disabled(appState.isScanningPersistence)
            }
            .padding(14)

            Divider()

            if filteredItems.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 34))
                        .foregroundColor(.secondary)
                    Text(vm.onlySuspicious ? "No Suspicious Persistence Items Found" : "No Matching Persistence Items")
                        .font(.headline)
                    Text("Scanned ~/Library/LaunchAgents, /Library/LaunchAgents, /Library/LaunchDaemons, and user crontab.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredItems) { item in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: item.isSuspicious ? "exclamationmark.triangle.fill" : "bolt.circle.fill")
                            .foregroundColor(item.isSuspicious ? .red : item.scope.color)
                            .font(.title3)
                            .frame(width: 24)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(item.label)
                                    .fontWeight(.semibold)
                                Text(item.scope.rawValue)
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(item.scope.color.opacity(0.16))
                                    .foregroundColor(item.scope.color)
                                    .clipShape(Capsule())
                                if item.keepAlive {
                                    Text("KeepAlive")
                                        .font(.caption2)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.orange.opacity(0.18))
                                        .foregroundColor(.orange)
                                        .clipShape(Capsule())
                                }
                                if item.isDisabled {
                                    Text("Disabled")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                            }

                            if !item.executablePath.isEmpty {
                                Text(item.executablePath)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .textSelection(.enabled)
                                    .lineLimit(2)
                            }

                            if let reason = item.suspicionReason {
                                Text(reason)
                                    .font(.caption)
                                    .foregroundColor(.red)
                            }
                        }

                        Spacer()

                        HStack(spacing: 8) {
                            if item.scope != .cronJob {
                                Button("Reveal Plist") {
                                    appState.revealInFinder(path: item.plistPath)
                                }
                                .controlSize(.small)

                                Button("Unload", role: .destructive) {
                                    vm.pendingUnloadItem = item
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
        .confirmationDialog(
            "Unload Persistence Item?",
            isPresented: Binding(
                get: { vm.pendingUnloadItem != nil },
                set: { if !$0 { vm.pendingUnloadItem = nil } }
            ),
            presenting: vm.pendingUnloadItem
        ) { item in
            Button("Unload & Disable \(item.label)", role: .destructive) {
                Task { await appState.unloadPersistenceItem(item) }
                vm.pendingUnloadItem = nil
            }
            Button("Cancel", role: .cancel) {
                vm.pendingUnloadItem = nil
            }
        } message: { item in
            Text("Runs `launchctl unload -w` on \(item.plistPath) so it will not auto-restart.")
        }
    }
}
