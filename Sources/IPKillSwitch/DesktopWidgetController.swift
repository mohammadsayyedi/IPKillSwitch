import AppKit
import SwiftUI

final class DraggableWidgetPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class DesktopWidgetController: NSObject, NSWindowDelegate {
    private var panel: DraggableWidgetPanel?
    private weak var coordinator: AppCoordinator?

    func attach(to coordinator: AppCoordinator) {
        self.coordinator = coordinator
        syncWithSettings()
    }

    func syncWithSettings() {
        guard let coordinator else { return }
        if coordinator.settings.showDesktopWidget {
            show(coordinator: coordinator)
        } else {
            hide()
        }
    }

    private func show(coordinator: AppCoordinator) {
        if panel == nil {
            let contentSize = NSSize(width: 310, height: 210)
            let p = DraggableWidgetPanel(
                contentRect: NSRect(origin: defaultOrigin(size: contentSize), size: contentSize),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.isMovable = true
            p.isMovableByWindowBackground = true
            p.ignoresMouseEvents = false
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            p.delegate = self

            let hosting = NSHostingView(rootView: DesktopWidgetView(coordinator: coordinator))
            hosting.frame = NSRect(origin: .zero, size: contentSize)
            p.contentView = hosting

            if let x = coordinator.settings.widgetPosX, let y = coordinator.settings.widgetPosY {
                p.setFrameOrigin(NSPoint(x: x, y: y))
            }

            self.panel = p
        }

        if let p = panel {
            applyLayerMode(coordinator.settings.widgetLayerMode, to: p)
            p.orderFront(nil)
        }
    }

    private func hide() {
        panel?.orderOut(nil)
    }

    private func applyLayerMode(_ mode: WidgetLayerMode, to panel: NSPanel) {
        switch mode {
        case .desktop:
            // Sits directly on the macOS Desktop wallpaper layer, behind regular app windows
            let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
            panel.level = NSWindow.Level(rawValue: desktopLevel)
        case .floating:
            panel.level = .floating
        }
    }

    private func defaultOrigin(size: NSSize) -> NSPoint {
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            return NSPoint(
                x: visible.maxX - size.width - 24,
                y: visible.maxY - size.height - 24
            )
        }
        return NSPoint(x: 100, y: 100)
    }

    func windowDidMove(_ notification: Notification) {
        guard let p = panel, let coordinator else { return }
        let origin = p.frame.origin
        coordinator.updateWidgetPosition(x: Double(origin.x), y: Double(origin.y))
    }
}
