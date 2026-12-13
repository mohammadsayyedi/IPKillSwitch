import Foundation
import SwiftUI
import AppKit

@MainActor
final class ActivityTraceViewModel: ObservableObject {
    @Published var processes: [MonitoredProcess] = []
    @Published var selectedPID: Int32? = nil
    @Published var targetNodes: [ActivityTargetNode] = []
    @Published var events: [ActivityEvent] = []

    // Filters & Controls
    @Published var processSearchText: String = ""
    @Published var onlyNetworkOrGUI: Bool = false
    @Published var scopeFilter: ActivityScope = .all
    @Published var categoryFilter: ActivityCategory = .all
    @Published var eventSearchText: String = ""
    @Published var includeSystemLibs: Bool = false {
        didSet {
            if let pid = selectedPID {
                Task {
                    await service.resetHistory(for: pid)
                    await refreshNow()
                }
            }
        }
    }
    @Published var isPaused: Bool = false
    @Published var isRefreshing: Bool = false
    @Published var selectedNodeID: String? = nil
    @Published var lastUpdated: Date? = nil
    @Published var internetNodeCount: Int = 0
    @Published var systemNodeCount: Int = 0
    @Published var childProcessCount: Int = 0

    private let service = ProcessActivityService()
    private var pollTimer: Timer?
    private var iconCache: [String: NSImage] = [:]
    private weak var appStateRef: AppState?

    var selectedProcess: MonitoredProcess? {
        guard let pid = selectedPID else { return nil }
        return processes.first(where: { $0.pid == pid })
    }

    var filteredProcesses: [MonitoredProcess] {
        processes.filter { proc in
            if onlyNetworkOrGUI && !proc.hasNetworkActivity && !proc.isGUIApp {
                return false
            }
            let query = processSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !query.isEmpty {
                let matchesName = proc.name.localizedCaseInsensitiveContains(query)
                let matchesPID = "\(proc.pid)".contains(query)
                let matchesPath = proc.executablePath.localizedCaseInsensitiveContains(query)
                if !matchesName && !matchesPID && !matchesPath {
                    return false
                }
            }
            return true
        }
    }

    var filteredNodes: [ActivityTargetNode] {
        let query = eventSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return targetNodes.filter { node in
            switch scopeFilter {
            case .all: break
            case .internet:
                if !node.isInternet { return false }
            case .system:
                if node.isInternet { return false }
            }

            if categoryFilter != .all {
                if categoryFilter == .dns {
                    if node.hostname == nil || node.hostname?.isEmpty == true {
                        return false
                    }
                } else if node.category != categoryFilter {
                    return false
                }
            }

            if !query.isEmpty {
                let matches = node.title.localizedCaseInsensitiveContains(query) ||
                    node.pathOrDestination.localizedCaseInsensitiveContains(query) ||
                    node.operation.rawValue.localizedCaseInsensitiveContains(query) ||
                    (node.hostname?.localizedCaseInsensitiveContains(query) ?? false)
                if !matches { return false }
            }
            return true
        }
    }

    var filteredEvents: [ActivityEvent] {
        let query = eventSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return events.filter { event in
            if let pid = selectedPID, event.pid != pid {
                return false
            }
            switch scopeFilter {
            case .all: break
            case .internet:
                if !event.isInternet { return false }
            case .system:
                if event.isInternet { return false }
            }
            if categoryFilter != .all && event.category != categoryFilter {
                return false
            }
            if !query.isEmpty {
                let matches = event.pathOrDestination.localizedCaseInsensitiveContains(query) ||
                    event.operation.rawValue.localizedCaseInsensitiveContains(query) ||
                    event.processName.localizedCaseInsensitiveContains(query) ||
                    event.result.localizedCaseInsensitiveContains(query)
                if !matches { return false }
            }
            return true
        }
    }

    var selectedNode: ActivityTargetNode? {
        guard let id = selectedNodeID else { return nil }
        return targetNodes.first(where: { $0.id == id })
    }

    func start(with appState: AppState) {
        self.appStateRef = appState
        pollTimer?.invalidate()
        Task { await refreshNow() }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isPaused else { return }
                await self.refreshNow()
            }
        }
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func selectProcess(_ pid: Int32) {
        guard selectedPID != pid else { return }
        selectedPID = pid
        selectedNodeID = nil
        targetNodes = []
        Task {
            await service.resetHistory(for: pid)
            await inspectSelectedProcess()
        }
    }

    func clearEventsForSelected() {
        if let pid = selectedPID {
            events.removeAll { $0.pid == pid }
        } else {
            events.removeAll()
        }
    }

    func refreshNow() async {
        guard !isRefreshing, let appState = appStateRef else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        // Collect NSWorkspace GUI app metadata on MainActor
        var metaByPID: [Int32: RunningAppMetadata] = [:]
        for app in NSWorkspace.shared.runningApplications {
            let name = app.localizedName ?? ""
            metaByPID[app.processIdentifier] = RunningAppMetadata(
                localizedName: name,
                bundleIdentifier: app.bundleIdentifier,
                isRegularApp: app.activationPolicy == .regular
            )
        }

        let fetched = await service.fetchRunningProcesses(
            appMetadataByPID: metaByPID,
            connections: appState.connections
        )
        self.processes = fetched

        // Auto-select first interesting process if none selected yet or selected process exited
        if let current = selectedPID, !fetched.contains(where: { $0.pid == current }) {
            selectedPID = nil
        }
        if selectedPID == nil, let first = fetched.first(where: { $0.hasNetworkActivity }) ?? fetched.first {
            selectedPID = first.pid
        }

        await inspectSelectedProcess()
    }

    func inspectSelectedProcess() async {
        guard let appState = appStateRef, let proc = selectedProcess else { return }
        let snapshot = await service.inspectProcess(
            process: proc,
            allProcesses: processes,
            connections: appState.connections,
            blockedIPs: appState.blockedIPs,
            killSwitchActive: appState.killSwitchActive,
            includeSystemLibs: includeSystemLibs
        )

        // Ensure user didn't switch process mid-await
        guard selectedPID == snapshot.pid else { return }

        targetNodes = snapshot.nodes
        internetNodeCount = snapshot.internetNodeCount
        systemNodeCount = snapshot.systemNodeCount
        childProcessCount = snapshot.childProcessCount
        lastUpdated = snapshot.capturedAt

        if !snapshot.events.isEmpty {
            events.insert(contentsOf: snapshot.events.reversed(), at: 0)
            if events.count > 1500 {
                events.removeLast(events.count - 1500)
            }
        }
    }

    func icon(for process: MonitoredProcess) -> NSImage {
        let key = process.executablePath
        if let cached = iconCache[key] {
            return cached
        }
        // Try to resolve .app bundle root for crisp application icon
        var iconPath = key
        if let appRange = key.range(of: ".app/") {
            iconPath = String(key[..<appRange.upperBound].dropLast())
        }
        let img: NSImage
        if FileManager.default.fileExists(atPath: iconPath) {
            img = NSWorkspace.shared.icon(forFile: iconPath)
        } else {
            img = NSImage(systemSymbolName: "terminal.fill", accessibilityDescription: nil) ?? NSImage()
        }
        iconCache[key] = img
        return img
    }

    func exportCurrentEventsText() -> String {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        var lines: [String] = [
            "Time\tProcess\tPID\tCategory\tOperation\tScope\tPath / Destination\tResult"
        ]
        for ev in filteredEvents {
            let scope = ev.isInternet ? "Internet" : "System"
            lines.append("\(df.string(from: ev.timestamp))\t\(ev.processName)\t\(ev.pid)\t\(ev.category.rawValue)\t\(ev.operation.rawValue)\t\(scope)\t\(ev.pathOrDestination)\t\(ev.result)")
        }
        return lines.joined(separator: "\n")
    }
}
