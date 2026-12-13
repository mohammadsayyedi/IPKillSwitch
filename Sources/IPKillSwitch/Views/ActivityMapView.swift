import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ActivityMapView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var vm = ActivityTraceViewModel()

    // Trace-inspired dark palette
    private let bgCanvas = Color(red: 0.047, green: 0.063, blue: 0.094)
    private let bgPanel = Color(red: 0.067, green: 0.086, blue: 0.122)
    private let bgCard = Color(red: 0.094, green: 0.122, blue: 0.173)
    private let borderSubtle = Color.white.opacity(0.09)

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            topHeaderBar
            Divider().background(borderSubtle)

            HStack(spacing: 0) {
                processesSidebar
                    .frame(width: 248)
                    .background(bgPanel)

                Rectangle()
                    .fill(borderSubtle)
                    .frame(width: 1)

                VStack(spacing: 0) {
                    activityMapSection
                        .frame(minHeight: 280, maxHeight: .infinity)

                    Rectangle()
                        .fill(borderSubtle)
                        .frame(height: 1)

                    eventLogSection
                        .frame(minHeight: 210, maxHeight: 300)
                }
                .background(bgCanvas)
            }

            Rectangle()
                .fill(borderSubtle)
                .frame(height: 1)

            bottomStatusBar
        }
        .background(bgCanvas)
        .preferredColorScheme(.dark)
        .onAppear {
            vm.start(with: appState)
            if let pid = appState.requestedActivityPID {
                vm.selectProcess(pid)
                appState.requestedActivityPID = nil
            }
        }
        .onChange(of: appState.requestedActivityPID) { newPID in
            if let pid = newPID {
                vm.selectProcess(pid)
                appState.requestedActivityPID = nil
            }
        }
        .onDisappear {
            vm.stop()
        }
    }

    // MARK: - Top Header Bar

    private var topHeaderBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Color(red: 0.22, green: 0.74, blue: 0.97))
                Text("Trace")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)

                HStack(spacing: 5) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 7, height: 7)
                    Text(statusBadgeText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(statusDotColor)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(statusDotColor.opacity(0.12))
                .cornerRadius(6)
            }

            Spacer()

            // Scope Segmented Switch (All / Internet / System)
            HStack(spacing: 2) {
                ForEach(ActivityScope.allCases) { scope in
                    Button {
                        vm.scopeFilter = scope
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: scope.icon)
                                .font(.system(size: 10))
                            Text(scope.rawValue)
                                .font(.system(size: 11, weight: .medium))
                            if scope == .internet {
                                Text("\(vm.internetNodeCount)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundColor(Color(red: 0.22, green: 0.74, blue: 0.97))
                            } else if scope == .system {
                                Text("\(vm.systemNodeCount)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundColor(Color(red: 0.96, green: 0.68, blue: 0.24))
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(vm.scopeFilter == scope ? Color(red: 0.16, green: 0.25, blue: 0.38) : Color.clear)
                        .foregroundColor(vm.scopeFilter == scope ? .white : .secondary)
                        .cornerRadius(5)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(Color.white.opacity(0.05))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(borderSubtle, lineWidth: 1))
            .cornerRadius(7)

            // System Libraries Toggle
            Button {
                vm.includeSystemLibs.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: vm.includeSystemLibs ? "checkmark.square.fill" : "square")
                        .font(.system(size: 11))
                        .foregroundColor(vm.includeSystemLibs ? Color(red: 0.22, green: 0.74, blue: 0.97) : .secondary)
                    Text("System libs")
                        .font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.05))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(borderSubtle, lineWidth: 1))
                .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help("Include read-only macOS system frameworks and dylibs in the diagram")

            // Pause View
            Button {
                vm.isPaused.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: vm.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10))
                    Text(vm.isPaused ? "Resume" : "Pause view")
                        .font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(vm.isPaused ? Color.orange.opacity(0.22) : Color.white.opacity(0.06))
                .foregroundColor(vm.isPaused ? .orange : .white)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(vm.isPaused ? Color.orange.opacity(0.5) : borderSubtle, lineWidth: 1))
                .cornerRadius(6)
            }
            .buttonStyle(.plain)

            // Refresh
            Button {
                Task { await vm.refreshNow() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.06))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(borderSubtle, lineWidth: 1))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help("Refresh process list and activity diagram")

            // Export
            Button {
                exportEvents()
            } label: {
                Text("Export")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.06))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(borderSubtle, lineWidth: 1))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color(red: 0.055, green: 0.072, blue: 0.105))
    }

    private var statusDotColor: Color {
        if appState.killSwitchActive { return .red }
        if vm.isPaused { return .orange }
        return Color(red: 0.25, green: 0.85, blue: 0.55)
    }

    private var statusBadgeText: String {
        if appState.killSwitchActive { return "Kill Switch Active" }
        if vm.isPaused { return "Paused" }
        return "Live • macOS Activity Monitor"
    }

    // MARK: - Left Sidebar: Processes

    private var processesSidebar: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Processes")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Toggle(isOn: $vm.onlyNetworkOrGUI) {
                        Text("Apps & Net")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    .toggleStyle(.checkbox)
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    TextField("Search process or PID...", text: $vm.processSearchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !vm.processSearchText.isEmpty {
                        Button {
                            vm.processSearchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.32))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(borderSubtle, lineWidth: 1))
                .cornerRadius(6)

                HStack {
                    Text("All processes (\(vm.filteredProcesses.count))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                    Spacer()
                    if vm.isRefreshing {
                        ProgressView()
                            .scaleEffect(0.45)
                            .frame(width: 12, height: 12)
                    }
                }
                .padding(.top, 2)
            }
            .padding(10)

            Divider().background(borderSubtle)

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(vm.filteredProcesses) { proc in
                        ProcessSidebarRow(
                            process: proc,
                            icon: vm.icon(for: proc),
                            isSelected: vm.selectedPID == proc.pid
                        )
                        .onTapGesture {
                            vm.selectProcess(proc.pid)
                        }
                    }
                }
                .padding(8)
            }
        }
    }

    // MARK: - Top-Right: Activity Map Diagram

    private var activityMapSection: some View {
        VStack(spacing: 0) {
            // Section header
            HStack(spacing: 10) {
                Text("Activity map")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)

                if let proc = vm.selectedProcess {
                    Text("•  \(proc.name) (PID \(proc.pid))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    TextField("Filter path, IP, host, op...", text: $vm.eventSearchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .frame(width: 170)
                    if !vm.eventSearchText.isEmpty {
                        Button {
                            vm.eventSearchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.32))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(borderSubtle, lineWidth: 1))
                .cornerRadius(6)

                Button {
                    vm.clearEventsForSelected()
                } label: {
                    Text("Clear log")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.05))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(borderSubtle, lineWidth: 1))
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(red: 0.055, green: 0.072, blue: 0.105))

            Divider().background(borderSubtle)

            // Main Diagram Canvas
            ZStack(alignment: .bottom) {
                if let proc = vm.selectedProcess {
                    ActivityDiagramCanvas(
                        process: proc,
                        processIcon: vm.icon(for: proc),
                        nodes: vm.filteredNodes,
                        selectedNodeID: $vm.selectedNodeID,
                        isPaused: vm.isPaused,
                        onRevealProcess: { appState.revealInFinder(path: proc.executablePath) },
                        onKillProcess: {
                            Task { await appState.killProcess(pid: proc.pid, name: proc.name) }
                        },
                        onBlockIP: { ip in
                            Task { await appState.blockIP(ip) }
                        },
                        onRevealPath: { path in
                            appState.revealInFinder(path: path)
                        }
                    )
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 32))
                            .foregroundColor(.secondary.opacity(0.6))
                        Text("Select a process on the left to inspect its live system & internet activity")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                // Selected Node Inspector Strip
                if let node = vm.selectedNode {
                    selectedNodeInspector(node)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }

    private func selectedNodeInspector(_ node: ActivityTargetNode) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(node.operation.color)
                .frame(width: 9, height: 9)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(node.operation.rawValue)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(node.operation.color)
                    Text(node.isInternet ? "• Internet / Network" : "• Local System")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                    if let host = node.hostname, !host.isEmpty {
                        Text("• \(host)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(Color(red: 0.65, green: 0.55, blue: 0.98))
                    }
                }
                Text(node.pathOrDestination)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !node.detail.isEmpty {
                    Text(node.detail.replacingOccurrences(of: "\n", with: " • "))
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            if let ip = node.remoteIP, !ThreatAnalyzer.isPrivateOrLocalIP(ip) {
                Button {
                    Task { await appState.blockIP(ip) }
                } label: {
                    Label(node.isBlocked ? "Blocked" : "Block IP", systemImage: "hand.raised.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.red.opacity(0.2))
                        .foregroundColor(.red)
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)
                .disabled(node.isBlocked)
            }

            if !node.isInternet && node.pathOrDestination.hasPrefix("/") {
                Button {
                    appState.revealInFinder(path: node.pathOrDestination)
                } label: {
                    Label("Reveal", systemImage: "folder")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.08))
                        .foregroundColor(.white)
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)
            }

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(node.pathOrDestination, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11))
                    .padding(6)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help("Copy path or destination")

            Button {
                vm.selectedNodeID = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.secondary)
                    .padding(6)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color(red: 0.08, green: 0.105, blue: 0.155).opacity(0.96))
        .overlay(
            Rectangle()
                .fill(node.operation.color.opacity(0.45))
                .frame(height: 1),
            alignment: .top
        )
    }

    // MARK: - Bottom-Right: Event Log

    private var eventLogSection: some View {
        VStack(spacing: 0) {
            // Event log header + Category filter pills
            HStack(spacing: 8) {
                Text("Event log")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                Text("\(vm.filteredEvents.count)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(.secondary)

                Spacer()

                HStack(spacing: 4) {
                    ForEach(ActivityCategory.allCases) { cat in
                        let isSelected = vm.categoryFilter == cat
                        Button {
                            vm.categoryFilter = cat
                        } label: {
                            Text(cat.rawValue)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(isSelected ? cat.color.opacity(0.22) : Color.clear)
                                .foregroundColor(isSelected ? cat.color : cat.color.opacity(0.8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5)
                                        .stroke(isSelected ? cat.color.opacity(0.6) : Color.clear, lineWidth: 1)
                                )
                                .cornerRadius(5)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(red: 0.055, green: 0.072, blue: 0.105))

            Divider().background(borderSubtle)

            // Table column headers
            HStack(spacing: 8) {
                Text("Time")
                    .frame(width: 88, alignment: .leading)
                Text("Process")
                    .frame(width: 110, alignment: .leading)
                Text("Operation")
                    .frame(width: 110, alignment: .leading)
                Text("Path / Destination")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Result")
                    .frame(width: 96, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.2))

            Divider().background(borderSubtle)

            if vm.filteredEvents.isEmpty {
                VStack(spacing: 6) {
                    Text("No events captured for this filter yet.")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(vm.filteredEvents.prefix(400)) { event in
                            let isHighlighted = vm.selectedNodeID == event.targetNodeID
                            HStack(spacing: 8) {
                                Text(Self.timeFormatter.string(from: event.timestamp))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .frame(width: 88, alignment: .leading)

                                Text(event.processName)
                                    .font(.system(size: 11))
                                    .foregroundColor(.white.opacity(0.9))
                                    .lineLimit(1)
                                    .frame(width: 110, alignment: .leading)

                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(event.operation.color)
                                        .frame(width: 6, height: 6)
                                    Text(event.operation.rawValue)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(event.operation.color)
                                        .lineLimit(1)
                                }
                                .frame(width: 110, alignment: .leading)

                                Text(event.pathOrDestination)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.white.opacity(0.85))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Text(event.result)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(resultColor(for: event))
                                    .frame(width: 96, alignment: .trailing)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 5)
                            .background(isHighlighted ? event.operation.color.opacity(0.12) : Color.clear)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                vm.selectedNodeID = event.targetNodeID
                            }
                            .contextMenu {
                                Button("Copy Path / Destination") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(event.pathOrDestination, forType: .string)
                                }
                                if !event.isInternet && event.pathOrDestination.hasPrefix("/") {
                                    Button("Reveal in Finder") {
                                        appState.revealInFinder(path: event.pathOrDestination)
                                    }
                                }
                                if let ip = event.remoteIP, !ThreatAnalyzer.isPrivateOrLocalIP(ip) {
                                    Button("Block IP \(ip)") {
                                        Task { await appState.blockIP(ip) }
                                    }
                                }
                            }

                            Divider().background(Color.white.opacity(0.04))
                        }
                    }
                }
            }
        }
    }

    private func resultColor(for event: ActivityEvent) -> Color {
        if event.result.localizedCaseInsensitiveContains("Blocked") || event.result.localizedCaseInsensitiveContains("Suspicious") {
            return .red
        }
        if event.result.localizedCaseInsensitiveContains("Established") || event.result.localizedCaseInsensitiveContains("Resolved") {
            return Color(red: 0.22, green: 0.74, blue: 0.97)
        }
        return .secondary
    }

    // MARK: - Bottom Status Bar

    private var bottomStatusBar: some View {
        HStack(spacing: 14) {
            Text("TCP/UDP + Files + IPC + Processes")
                .font(.system(size: 11))
                .foregroundColor(.secondary)

            Text(vm.isPaused ? "Capture paused" : "macOS lsof + nettop active")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(vm.isPaused ? .orange : Color(red: 0.25, green: 0.85, blue: 0.55))

            Spacer()

            HStack(spacing: 12) {
                Label("Internet: \(vm.internetNodeCount)", systemImage: "globe")
                    .foregroundColor(Color(red: 0.22, green: 0.74, blue: 0.97))
                Label("System: \(vm.systemNodeCount)", systemImage: "internaldrive")
                    .foregroundColor(Color(red: 0.96, green: 0.68, blue: 0.24))
                Label("Children: \(vm.childProcessCount)", systemImage: "arrow.triangle.branch")
                    .foregroundColor(Color(red: 0.50, green: 0.84, blue: 0.44))
            }
            .font(.system(size: 11, weight: .medium))

            if let updated = vm.lastUpdated {
                Text("Updated \(updated, style: .time)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color(red: 0.055, green: 0.072, blue: 0.105))
    }

    // MARK: - Export

    private func exportEvents() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        let procName = vm.selectedProcess?.name.replacingOccurrences(of: " ", with: "_") ?? "activity"
        panel.nameFieldStringValue = "trace_\(procName).tsv"
        if panel.runModal() == .OK, let url = panel.url {
            let content = vm.exportCurrentEventsText()
            try? content.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - Process Sidebar Row + Mini Sparkline

private struct ProcessSidebarRow: View {
    let process: MonitoredProcess
    let icon: NSImage
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 24, height: 24)
                .cornerRadius(5)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(process.name)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    if process.threatLevel >= .suspicious {
                        Circle()
                            .fill(process.threatLevel.color)
                            .frame(width: 6, height: 6)
                    }
                }
                HStack(spacing: 6) {
                    Text("PID \(process.pid)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary)
                    if process.networkConnectionCount > 0 {
                        Text("🌐 \(process.networkConnectionCount)")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color(red: 0.22, green: 0.74, blue: 0.97))
                    }
                }
            }

            Spacer(minLength: 4)

            MiniSparklineView(
                samples: process.sparkline,
                color: process.threatLevel >= .suspicious ? .red : Color(red: 0.22, green: 0.74, blue: 0.97)
            )
            .frame(width: 42, height: 18)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(isSelected ? Color(red: 0.13, green: 0.22, blue: 0.34) : Color.white.opacity(0.025))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(isSelected ? Color(red: 0.25, green: 0.62, blue: 0.95).opacity(0.65) : Color.white.opacity(0.05), lineWidth: 1)
        )
        .contentShape(Rectangle())
    }
}

private struct MiniSparklineView: View {
    let samples: [Double]
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            guard samples.count >= 2 else { return }
            let maxVal = max(samples.max() ?? 10.0, 10.0)
            let stepX = size.width / CGFloat(samples.count - 1)

            var path = Path()
            for (idx, val) in samples.enumerated() {
                let x = CGFloat(idx) * stepX
                let normalized = min(1.0, max(0.0, val / maxVal))
                let y = size.height - 2 - (normalized * (size.height - 4))
                if idx == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            ctx.stroke(path, with: .color(color.opacity(0.85)), lineWidth: 1.3)
        }
    }
}

// MARK: - Interactive Activity Diagram Canvas

private struct ActivityDiagramCanvas: View {
    let process: MonitoredProcess
    let processIcon: NSImage
    let nodes: [ActivityTargetNode]
    @Binding var selectedNodeID: String?
    let isPaused: Bool
    let onRevealProcess: () -> Void
    let onKillProcess: () -> Void
    let onBlockIP: (String) -> Void
    let onRevealPath: (String) -> Void

    private let sourceWidth: CGFloat = 215
    private let sourceHeight: CGFloat = 86
    private let targetHeight: CGFloat = 56
    private let targetSpacing: CGFloat = 12
    private let verticalPadding: CGFloat = 28

    private static let nodeTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    var body: some View {
        GeometryReader { geo in
            let displayedNodes = Array(nodes.prefix(40))
            let totalRightHeight = CGFloat(max(displayedNodes.count, 1)) * targetHeight
                + CGFloat(max(displayedNodes.count - 1, 0)) * targetSpacing
                + verticalPadding * 2
            let canvasHeight = max(geo.size.height, totalRightHeight)
            let canvasWidth = max(geo.size.width, 680)

            let sourceX: CGFloat = 28
            let sourceCenterY = canvasHeight / 2.0
            let sourceAnchor = CGPoint(x: sourceX + sourceWidth, y: sourceCenterY)

            let targetWidth = min(430, max(260, canvasWidth - sourceWidth - 210))
            let targetX = canvasWidth - targetWidth - 28

            let startY = (canvasHeight - (CGFloat(max(displayedNodes.count, 1)) * targetHeight + CGFloat(max(displayedNodes.count - 1, 0)) * targetSpacing)) / 2.0

            ScrollView([.vertical]) {
                ZStack(alignment: .topLeading) {
                    // 1. Dot grid + animated curved Bézier edges
                    TimelineView(.animation(minimumInterval: isPaused ? 1.0 : 1.0 / 30.0, paused: isPaused)) { timeline in
                        let phase = isPaused ? 0.5 : (timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4)

                        Canvas { ctx, size in
                            // Subtle dot-grid pattern
                            let spacing: CGFloat = 20
                            let dotColor = Color.white.opacity(0.08)
                            var y: CGFloat = 10
                            while y < size.height {
                                var x: CGFloat = 10
                                while x < size.width {
                                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.5, height: 1.5)), with: .color(dotColor))
                                    x += spacing
                                }
                                y += spacing
                            }

                            // Curved Bézier connections
                            for (idx, node) in displayedNodes.enumerated() {
                                let targetY = startY + CGFloat(idx) * (targetHeight + targetSpacing) + targetHeight / 2.0
                                let endPt = CGPoint(x: targetX, y: targetY)

                                let dx = (endPt.x - sourceAnchor.x) * 0.48
                                let c1 = CGPoint(x: sourceAnchor.x + dx, y: sourceAnchor.y)
                                let c2 = CGPoint(x: endPt.x - dx, y: endPt.y)

                                var curve = Path()
                                curve.move(to: sourceAnchor)
                                curve.addCurve(to: endPt, control1: c1, control2: c2)

                                let isSelected = selectedNodeID == node.id
                                let baseColor = node.operation.color
                                let strokeOpacity = (selectedNodeID == nil || isSelected) ? (isSelected ? 0.95 : 0.65) : 0.20

                                // Soft outer glow for active/selected curve
                                if isSelected {
                                    ctx.stroke(curve, with: .color(baseColor.opacity(0.28)), lineWidth: 6.0)
                                }
                                ctx.stroke(curve, with: .color(baseColor.opacity(strokeOpacity)), lineWidth: isSelected ? 2.4 : 1.5)

                                // Animated packet/activity pulse along the curve
                                if !isPaused && (selectedNodeID == nil || isSelected) {
                                    let t = (phase + Double(idx) * 0.17).truncatingRemainder(dividingBy: 1.0)
                                    let pt = cubicBezierPoint(t: t, p0: sourceAnchor, p1: c1, p2: c2, p3: endPt)
                                    ctx.fill(
                                        Path(ellipseIn: CGRect(x: pt.x - 3.2, y: pt.y - 3.2, width: 6.4, height: 6.4)),
                                        with: .color(baseColor)
                                    )
                                    ctx.fill(
                                        Path(ellipseIn: CGRect(x: pt.x - 1.4, y: pt.y - 1.4, width: 2.8, height: 2.8)),
                                        with: .color(.white)
                                    )
                                }

                                // Endpoint anchor dot
                                ctx.fill(
                                    Path(ellipseIn: CGRect(x: endPt.x - 3.5, y: endPt.y - 3.5, width: 7, height: 7)),
                                    with: .color(baseColor.opacity(strokeOpacity))
                                )
                            }
                        }
                        .frame(width: canvasWidth, height: canvasHeight)
                    }

                    // 2. Pill Labels on each curve
                    ForEach(Array(displayedNodes.enumerated()), id: \.element.id) { idx, node in
                        let targetY = startY + CGFloat(idx) * (targetHeight + targetSpacing) + targetHeight / 2.0
                        let endPt = CGPoint(x: targetX, y: targetY)
                        let dx = (endPt.x - sourceAnchor.x) * 0.48
                        let c1 = CGPoint(x: sourceAnchor.x + dx, y: sourceAnchor.y)
                        let c2 = CGPoint(x: endPt.x - dx, y: endPt.y)
                        let labelPt = cubicBezierPoint(t: 0.44, p0: sourceAnchor, p1: c1, p2: c2, p3: endPt)
                        let isDimmed = selectedNodeID != nil && selectedNodeID != node.id

                        Text(node.operation.rawValue)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(node.operation.color)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color(red: 0.055, green: 0.075, blue: 0.115))
                            .overlay(
                                Capsule().stroke(node.operation.color.opacity(0.65), lineWidth: 1)
                            )
                            .clipShape(Capsule())
                            .opacity(isDimmed ? 0.3 : 1.0)
                            .position(labelPt)
                            .onTapGesture {
                                selectedNodeID = (selectedNodeID == node.id) ? nil : node.id
                            }
                    }

                    // 3. Left Source Process Node Card
                    sourceProcessCard
                        .frame(width: sourceWidth, height: sourceHeight)
                        .position(x: sourceX + sourceWidth / 2.0, y: sourceCenterY)

                    // 4. Right Target Node Cards
                    if displayedNodes.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "eye.slash")
                                .font(.system(size: 20))
                                .foregroundColor(.secondary)
                            Text("No active connections or open user files visible")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.secondary)
                            Text("Try switching scope to All, enabling 'System libs', or selecting an active app.")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary.opacity(0.75))
                        }
                        .frame(width: targetWidth)
                        .padding(16)
                        .background(Color.white.opacity(0.03))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.08), lineWidth: 1))
                        .cornerRadius(10)
                        .position(x: targetX + targetWidth / 2.0, y: sourceCenterY)
                    } else {
                        ForEach(Array(displayedNodes.enumerated()), id: \.element.id) { idx, node in
                            let targetY = startY + CGFloat(idx) * (targetHeight + targetSpacing) + targetHeight / 2.0
                            let isSelected = selectedNodeID == node.id
                            let isDimmed = selectedNodeID != nil && !isSelected

                            targetNodeCard(node: node, isSelected: isSelected)
                                .frame(width: targetWidth, height: targetHeight)
                                .opacity(isDimmed ? 0.45 : 1.0)
                                .position(x: targetX + targetWidth / 2.0, y: targetY)
                                .onTapGesture {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        selectedNodeID = isSelected ? nil : node.id
                                    }
                                }
                        }
                    }
                }
                .frame(width: canvasWidth, height: canvasHeight)
            }
        }
    }

    private var sourceProcessCard: some View {
        HStack(spacing: 10) {
            Image(nsImage: processIcon)
                .resizable()
                .interpolation(.high)
                .frame(width: 34, height: 34)
                .cornerRadius(7)

            VStack(alignment: .leading, spacing: 3) {
                Text(process.name)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)

                Text("PID \(process.pid)  •  CPU \(String(format: "%.1f%%", process.cpuPercent))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)

                HStack(spacing: 6) {
                    if process.bytesOut > 0 {
                        Text("↑ \(ByteCountFormatter.string(fromByteCount: Int64(process.bytesOut), countStyle: .binary))")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color(red: 0.22, green: 0.74, blue: 0.97))
                    }
                    if process.bytesIn > 0 {
                        Text("↓ \(ByteCountFormatter.string(fromByteCount: Int64(process.bytesIn), countStyle: .binary))")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color(red: 0.34, green: 0.80, blue: 0.62))
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(red: 0.085, green: 0.12, blue: 0.18))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color(red: 0.22, green: 0.74, blue: 0.97).opacity(0.65), lineWidth: 1.5)
        )
        .cornerRadius(10)
        .shadow(color: Color(red: 0.22, green: 0.74, blue: 0.97).opacity(0.18), radius: 10, x: 0, y: 0)
        .contextMenu {
            Button("Reveal Executable in Finder") { onRevealProcess() }
            Button("Copy Executable Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(process.executablePath, forType: .string)
            }
            Divider()
            Button("Kill Process (PID \(process.pid))", role: .destructive) { onKillProcess() }
        }
    }

    private func targetNodeCard(node: ActivityTargetNode, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(node.operation.color.opacity(0.15))
                    .frame(width: 28, height: 28)
                Image(systemName: node.operation.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(node.operation.color)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(node.title)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if node.isBlocked {
                        Text("BLOCKED")
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.red.opacity(0.25))
                            .foregroundColor(.red)
                            .cornerRadius(3)
                    } else if node.isSuspicious {
                        Text("THREAT")
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.25))
                            .foregroundColor(.orange)
                            .cornerRadius(3)
                    }
                }

                Text("\(node.subtitle)  •  \(Self.nodeTimeFormatter.string(from: node.timestamp))")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if node.eventCount > 1 {
                Text("×\(node.eventCount)")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.06))
                    .cornerRadius(4)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(red: 0.085, green: 0.11, blue: 0.155))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(isSelected ? node.operation.color : Color.white.opacity(0.11), lineWidth: isSelected ? 1.6 : 1)
        )
        .cornerRadius(9)
        .shadow(color: isSelected ? node.operation.color.opacity(0.22) : .clear, radius: 8)
        .contextMenu {
            Button("Copy Path / Destination") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(node.pathOrDestination, forType: .string)
            }
            if !node.isInternet && node.pathOrDestination.hasPrefix("/") {
                Button("Reveal in Finder") { onRevealPath(node.pathOrDestination) }
            }
            if let ip = node.remoteIP, !ThreatAnalyzer.isPrivateOrLocalIP(ip) {
                Button("Block IP \(ip)") { onBlockIP(ip) }
            }
        }
    }

    private func cubicBezierPoint(t: Double, p0: CGPoint, p1: CGPoint, p2: CGPoint, p3: CGPoint) -> CGPoint {
        let u = 1.0 - t
        let tt = t * t
        let uu = u * u
        let uuu = uu * u
        let ttt = tt * t

        let x = uuu * p0.x + 3 * uu * t * p1.x + 3 * u * tt * p2.x + ttt * p3.x
        let y = uuu * p0.y + 3 * uu * t * p1.y + 3 * u * tt * p2.y + ttt * p3.y
        return CGPoint(x: x, y: y)
    }
}
