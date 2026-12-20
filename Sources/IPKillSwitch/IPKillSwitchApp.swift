import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var sharedHideDockWhenClosed: Bool = true
    private var closeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        promptMoveToApplicationsIfEphemeral()
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { _ in
            guard AppDelegate.sharedHideDockWhenClosed else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                let hasVisibleNormalWindow = NSApp.windows.contains { win in
                    win.isVisible && win.level == .normal && win.styleMask.contains(.titled)
                }
                if !hasVisibleNormalWindow {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
    }

    private func promptMoveToApplicationsIfEphemeral() {
        let bundlePath = Bundle.main.bundlePath
        guard bundlePath.hasSuffix(".app"),
              UpdateChecker.isEphemeralAppPath(bundlePath) else {
            return
        }

        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Move IP Kill Switch to Applications?"
            alert.informativeText = "IP Kill Switch is running from a temporary or translocated location (\(bundlePath)). macOS can unmount this location while the app is running, causing unexpected crashes. Move it to /Applications to run safely."
            alert.addButton(withTitle: "Move to Applications")
            alert.addButton(withTitle: "Continue Anyway")

            guard alert.runModal() == .alertFirstButtonReturn else { return }

            let targetPath = "/Applications/IPKillSwitch.app"
            let pid = ProcessInfo.processInfo.processIdentifier
            let isWritable = FileManager.default.isWritableFile(atPath: "/Applications")

            func esc(_ p: String) -> String { "'\(p.replacingOccurrences(of: "'", with: "'\\''"))'" }
            let eSource = esc(bundlePath)
            let eTarget = esc(targetPath)
            let eBackup = esc("\(targetPath).backup")

            let script: String
            if isWritable {
                script = """
                while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
                rm -rf \(eBackup)
                if [ -e \(eTarget) ]; then mv \(eTarget) \(eBackup); fi
                if cp -R \(eSource) \(eTarget); then
                    xattr -dr com.apple.quarantine \(eTarget) 2>/dev/null || true
                    rm -rf \(eBackup)
                    open -n \(eTarget)
                else
                    if [ -e \(eBackup) ]; then mv \(eBackup) \(eTarget); fi
                    open -n \(eSource)
                fi
                """
            } else {
                let adminCmd = "rm -rf \(eBackup) && ( [ ! -e \(eTarget) ] || mv \(eTarget) \(eBackup) ) && cp -R \(eSource) \(eTarget) && (xattr -dr com.apple.quarantine \(eTarget) 2>/dev/null || true) && rm -rf \(eBackup)"
                let eAS = adminCmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                script = """
                while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
                /usr/bin/osascript -e 'do shell script "\(eAS)" with administrator privileges'
                open -n \(eTarget)
                """
            }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", script]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            if (try? process.run()) != nil {
                NSApp.terminate(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in the macOS Menu Bar when the dashboard window is closed
        return false
    }
}

@main
struct IPKillSwitchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var coordinator = AppCoordinator()

    var body: some Scene {
        Window("IP Kill Switch", id: "dashboard") {
            DashboardView(coordinator: coordinator)
        }
        .defaultSize(width: 820, height: 600)

        MenuBarExtra {
            MenuBarView(coordinator: coordinator)
        } label: {
            menuBarLabel
        }
        .menuBarExtraStyle(.window)
    }

    @ViewBuilder
    private var menuBarLabel: some View {
        let flag = coordinator.snapshot.countryFlag
        let ip = coordinator.snapshot.publicIP
        let style = coordinator.settings.menuBarDisplayStyle

        HStack(spacing: 4) {
            switch coordinator.protectionState {
            case .disarmed:
                Image(systemName: "shield.slash")
            case .armed:
                Image(systemName: "shield.checkered")
            case .triggered:
                Image(systemName: "exclamationmark.shield.fill")
            }

            if coordinator.protectionState == .triggered {
                Text("LOCKED")
            } else {
                switch style {
                case .iconOnly:
                    EmptyView()
                case .flagOnly:
                    if !flag.isEmpty {
                        Text(flag)
                    }
                case .ipOnly:
                    if ip != "—" {
                        Text(ip)
                    }
                case .iranCanadaTime:
                    Text(coordinator.worldStatus.menuBarTimeString())
                case .citiesWeather:
                    Text(coordinator.worldStatus.menuBarWeatherString())
                case .flagAndIP:
                    let text = [flag, ip != "—" ? ip : ""]
                        .filter { !$0.isEmpty }
                        .joined(separator: " ")
                    if !text.isEmpty {
                        Text(text)
                    }
                }
            }
        }
    }
}
