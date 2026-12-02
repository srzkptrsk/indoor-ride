import SwiftUI
import AppKit
import Observation

@MainActor
@Observable
final class AppWindowManager {
    @ObservationIgnored private weak var mainWindow: NSWindow?
    @ObservationIgnored private var windowDelegate: MainWindowDelegate?
    @ObservationIgnored private var hasFittedInitialHeight = false
    @ObservationIgnored private var lastMeasuredContentHeight: CGFloat = 0

    private(set) var isWindowVisible = true

    func attach(window: NSWindow) {
        if mainWindow === window { return }
        mainWindow = window
        window.isReleasedWhenClosed = false

        let delegate = MainWindowDelegate(manager: self)
        windowDelegate = delegate
        window.delegate = delegate
        isWindowVisible = window.isVisible

        if lastMeasuredContentHeight > 0 {
            applyFitHeight(contentHeight: lastMeasuredContentHeight, animated: false)
        }
    }

    func updateWorkoutContentHeight(_ contentHeight: CGFloat) {
        guard contentHeight > 100 else { return }
        let previous = lastMeasuredContentHeight
        lastMeasuredContentHeight = contentHeight

        guard let window = mainWindow, !window.inLiveResize else { return }

        if !hasFittedInitialHeight {
            applyFitHeight(contentHeight: contentHeight, animated: false)
        } else if abs(contentHeight - previous) > 4,
                  requiredWindowHeight(for: contentHeight, in: window) > window.frame.height + 2
        {
            applyFitHeight(contentHeight: contentHeight, animated: true)
        }
    }

    func hideMainWindowToTray() {
        mainWindow?.orderOut(nil)
        isWindowVisible = false
        NSApp.setActivationPolicy(.accessory)
    }

    func showMainWindow() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            NSApp.activate(ignoringOtherApps: true)
            if let window = self.mainWindow {
                if window.isMiniaturized {
                    window.deminiaturize(nil)
                }
                window.makeKeyAndOrderFront(nil)
                self.isWindowVisible = true
                if !self.hasFittedInitialHeight, self.lastMeasuredContentHeight > 0 {
                    self.applyFitHeight(contentHeight: self.lastMeasuredContentHeight, animated: false)
                }
            }
        }
    }

    func toggleMainWindow() {
        if isWindowVisible, mainWindow?.isVisible == true {
            hideMainWindowToTray()
        } else {
            showMainWindow()
        }
    }

    func quitApp() {
        NSApp.terminate(nil)
    }

    fileprivate func handleWindowDidBecomeKey() {
        isWindowVisible = true
    }

    private func requiredWindowHeight(for contentHeight: CGFloat, in window: NSWindow) -> CGFloat {
        let chromeHeight = max(32, window.frame.height - window.contentLayoutRect.height)
        return ceil(contentHeight + chromeHeight)
    }

    private func applyFitHeight(contentHeight: CGFloat, animated: Bool) {
        guard let window = mainWindow else { return }

        let desiredHeight = requiredWindowHeight(for: contentHeight, in: window)
        let visibleFrame = (window.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let maxHeight = max(window.minSize.height, visibleFrame.height - 24)
        let clampedHeight = min(max(desiredHeight, window.minSize.height), maxHeight)

        var frame = window.frame
        if abs(frame.height - clampedHeight) > 2 {
            let topEdge = frame.maxY
            frame.size.height = clampedHeight
            frame.origin.y = topEdge - clampedHeight

            // Keep the resized window cleanly inside the visible screen bounds.
            if frame.minY < visibleFrame.minY + 12 {
                frame.origin.y = visibleFrame.minY + 12
            }
            if frame.maxY > visibleFrame.maxY - 12 {
                frame.origin.y = visibleFrame.maxY - 12 - frame.height
            }

            window.setFrame(frame, display: true, animate: animated)
        }

        hasFittedInitialHeight = true
    }
}

private final class MainWindowDelegate: NSObject, NSWindowDelegate {
    private weak var manager: AppWindowManager?

    init(manager: AppWindowManager) {
        self.manager = manager
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        MainActor.assumeIsolated {
            manager?.hideMainWindowToTray()
        }
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        MainActor.assumeIsolated {
            manager?.handleWindowDidBecomeKey()
        }
    }
}

struct WindowConfigurator: NSViewRepresentable {
    let windowManager: AppWindowManager

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                windowManager.attach(window: window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                windowManager.attach(window: window)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var windowManager: AppWindowManager?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            MainActor.assumeIsolated {
                windowManager?.showMainWindow()
            }
        }
        return true
    }
}
