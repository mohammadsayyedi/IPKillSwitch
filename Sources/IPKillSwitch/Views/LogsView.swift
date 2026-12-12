import SwiftUI
import AppKit
import UniformTypeIdentifiers

private final class LogsViewModel: ObservableObject {
    @Published var severityFilter: LogSeverity? = nil
    @Published var searchText: String = ""
}

struct LogsView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var vm = LogsViewModel()

    private var filteredLogs: [SecurityLogEntry] {
        appState.logs.filter { entry in
            if let filter = vm.severityFilter, entry.severity != filter {
                return false
            }
            let q = vm.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !q.isEmpty {
                return entry.message.lowercased().contains(q) || entry.category.lowercased().contains(q)
            }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Severity", selection: $vm.severityFilter) {
                    Text("All").tag(LogSeverity?.none)
                    ForEach(LogSeverity.allCases, id: \.self) { sev in
                        Text(sev.rawValue).tag(LogSeverity?.some(sev))
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)

                TextField("Filter logs...", text: $vm.searchText)
                    .textFieldStyle(.roundedBorder)

                Spacer()

                Menu {
                    Button("Export as TXT...") { exportLogs(format: .txt) }
                    Button("Export as CSV...") { exportLogs(format: .csv) }
                    Button("Export as JSON...") { exportLogs(format: .json) }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .controlSize(.small)

                Button(role: .destructive) {
                    appState.clearLogs()
                } label: {
                    Label("Clear", systemImage: "trash")
                }
                .controlSize(.small)
            }
            .padding(14)

            Divider()

            if filteredLogs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 32))
                        .foregroundColor(.secondary)
                    Text("No Security Logs")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredLogs) { entry in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: entry.severity.icon)
                            .foregroundColor(entry.severity.color)
                            .frame(width: 18)

                        Text(entry.timestamp, style: .time)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundColor(.secondary)
                            .frame(width: 72, alignment: .leading)

                        Text(entry.category)
                            .font(.caption.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(entry.severity.color.opacity(0.15))
                            .foregroundColor(entry.severity.color)
                            .clipShape(Capsule())

                        Text(entry.message)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)

                        Spacer()
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
    }

    private enum LogExportFormat {
        case txt, csv, json
    }

    private func exportLogs(format: LogExportFormat) {
        let panel = NSSavePanel()
        switch format {
        case .txt:
            panel.allowedContentTypes = [.plainText]
            panel.nameFieldStringValue = "IPKillSwitch-SecurityLogs.txt"
        case .csv:
            panel.allowedContentTypes = [.commaSeparatedText]
            panel.nameFieldStringValue = "IPKillSwitch-SecurityLogs.csv"
        case .json:
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "IPKillSwitch-SecurityLogs.json"
        }

        if panel.runModal() == .OK, let url = panel.url {
            switch format {
            case .txt:
                try? appState.exportLogsAsText().write(to: url, atomically: true, encoding: .utf8)
            case .csv:
                try? appState.exportLogsAsCSV().write(to: url, atomically: true, encoding: .utf8)
            case .json:
                if let data = appState.exportLogsAsJSON() {
                    try? data.write(to: url, options: .atomic)
                }
            }
        }
    }
}
