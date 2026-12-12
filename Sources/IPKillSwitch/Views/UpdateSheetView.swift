import SwiftUI
import AppKit

struct UpdateSheetView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.app.fill")
                    .font(.system(size: 34))
                    .foregroundColor(.accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text("IPKillSwitch Software Update")
                        .font(.title3.bold())
                    Text("Installed version: v\(appState.currentAppVersion)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer()
            }

            Divider()

            Group {
                switch appState.updateState {
                case .idle:
                    Text("Check GitHub Releases for a newer version of IPKillSwitch.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)

                case .checking:
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Checking GitHub Releases...")
                            .font(.subheadline)
                    }
                    .padding(.vertical, 12)

                case .upToDate(let current):
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title2)
                            .foregroundColor(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("You're up to date!")
                                .font(.headline)
                            Text("IPKillSwitch v\(current) is the latest published release.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 8)

                case .available(let release):
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("New Version Available: v\(release.version)")
                                .font(.headline)
                                .foregroundColor(.green)
                            Spacer()
                            if let asset = release.zipAsset {
                                Text(ByteCountFormatter.string(fromByteCount: asset.size, countStyle: .file))
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)
                            }
                        }

                        if !release.releaseNotes.isEmpty {
                            ScrollView {
                                Text(release.releaseNotes)
                                    .font(.caption)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .frame(maxHeight: 150)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                        }

                        if release.zipAsset == nil {
                            Text("No .zip bundle attached to this release. Click 'View on GitHub' to download manually.")
                                .font(.caption)
                                .foregroundColor(.orange)
                        }
                    }

                case .downloading(let progress):
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Downloading update...")
                                .font(.subheadline.bold())
                            Spacer()
                            Text("\(Int(progress * 100))%")
                                .font(.caption.monospacedDigit())
                                .foregroundColor(.secondary)
                        }
                        ProgressView(value: progress, total: 1.0)
                    }
                    .padding(.vertical, 8)

                case .installing:
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Extracting and relaunching IPKillSwitch...")
                            .font(.subheadline)
                    }
                    .padding(.vertical, 12)

                case .failed(let message):
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title3)
                            .foregroundColor(.orange)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Update Check / Install Notice")
                                .font(.headline)
                            Text(message)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }

            Spacer(minLength: 0)

            Divider()

            HStack {
                if case .available(let release) = appState.updateState {
                    Button("View on GitHub") {
                        NSWorkspace.shared.open(release.htmlURL)
                    }
                } else {
                    Button("GitHub Releases") {
                        if let url = URL(string: "https://github.com/\(AppUpdaterService.repoOwner)/\(AppUpdaterService.repoName)/releases") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }

                Spacer()

                if case .available(let release) = appState.updateState, release.zipAsset != nil {
                    Button("Download & Install") {
                        Task { await appState.installAvailableUpdate() }
                    }
                    .buttonStyle(.borderedProminent)
                } else if !isBusy {
                    Button("Check Again") {
                        Task { await appState.checkForUpdates(silent: false) }
                    }
                }

                Button("Close") {
                    appState.showUpdateSheet = false
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isBusy)
            }
        }
        .padding(20)
        .frame(width: 440, height: 320)
    }

    private var isBusy: Bool {
        switch appState.updateState {
        case .checking, .downloading, .installing:
            return true
        default:
            return false
        }
    }
}
