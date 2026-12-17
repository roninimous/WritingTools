import SwiftUI
import AppKit

private let logger = AppLogger.logger("WindowManager")

@MainActor
class WindowManager: NSObject, NSWindowDelegate {
    static let shared = WindowManager()

    private var onboardingWindow: NSWindow?
    private var settingsWindow: NSWindow?

    // Track a single PopupWindow
    private weak var popupWindow: PopupWindow?

    enum PopupDismissSuppressionReason: Hashable {
        case commandEditorSheet
        case commandsManagerSheet
    }

    private var popupDismissSuppressionReasons: Set<PopupDismissSuppressionReason> = []
    private var popupDismissSuppressionResetTask: Task<Void, Never>?
    private let popupDismissSuppressionFailsafeDelay: Duration = .seconds(2)

    var isPopupDismissSuppressed: Bool {
        !popupDismissSuppressionReasons.isEmpty
    }

    private var responseWindows = NSHashTable<ResponseWindow>.weakObjects()

    // MARK: - Response Windows

    func addResponseWindow(_ window: ResponseWindow) {
        guard !window.isReleasedWhenClosed else {
            logger.error("Attempted to add a released window.")
            return
        }
        if !responseWindows.contains(window) {
            responseWindows.add(window)
            window.delegate = self
        }
        bringWindowToFront(window)
    }

    /// Activates the app and brings the given window to the front.
    ///
    /// Accessory apps (`NSApp.activationPolicy == .accessory`) don't appear in the
    /// Dock, so `NSApp.activate()` alone may not suffice. `orderFrontRegardless()`
    /// ensures the window appears above other apps even if activation is delayed.
    func bringWindowToFront(_ window: NSWindow) {
        promoteToRegularApp(while: window)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    // MARK: - Temporary Regular Activation

    /// Windows that currently need the app to be a regular (Dock) app.
    private var foregroundWindows = NSHashTable<NSWindow>.weakObjects()
    private var foregroundWindowCloseObservers: [ObjectIdentifier: [NSObjectProtocol]] = [:]

    /// An accessory app often can't take keyboard focus on macOS 14+: the
    /// cooperative `NSApp.activate()` can be declined, so the window appears but
    /// keystrokes keep going to the previous app. That breaks typing in Settings
    /// and the shortcut recorder, which only sees key events the app receives.
    /// Become a regular app while such a window is open, then go back to accessory.
    private func promoteToRegularApp(while window: NSWindow) {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }

        let key = ObjectIdentifier(window)
        guard foregroundWindowCloseObservers[key] == nil else { return }
        foregroundWindows.add(window)
        let closed = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let closing = note.object as? NSWindow else { return }
                self.foregroundWindowDidClose(closing)
            }
        }
        // Some windows (like the SwiftUI Settings window) can be hidden rather than closed.
        let occlusion = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window,
            queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let changed = note.object as? NSWindow,
                      !changed.isVisible, !changed.isMiniaturized else { return }
                self.foregroundWindowDidClose(changed)
            }
        }
        foregroundWindowCloseObservers[key] = [closed, occlusion]
    }

    private func foregroundWindowDidClose(_ window: NSWindow) {
        let key = ObjectIdentifier(window)
        for observer in foregroundWindowCloseObservers.removeValue(forKey: key) ?? [] {
            NotificationCenter.default.removeObserver(observer)
        }
        foregroundWindows.remove(window)

        let othersVisible = foregroundWindows.allObjects.contains {
            $0 !== window && ($0.isVisible || $0.isMiniaturized)
        }
        guard !othersVisible else { return }

        // Defer so the closing window finishes ordering out first.
        DispatchQueue.main.async {
            guard NSApp.activationPolicy() == .regular else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func removeResponseWindow(_ window: ResponseWindow) {
        responseWindows.remove(window)
    }

    // MARK: - Popup Window

    func registerPopupWindow(_ window: PopupWindow) {
        popupWindow = window
        window.delegate = self
    }

    func setPopupDismissSuppressed(
        _ isSuppressed: Bool,
        reason: PopupDismissSuppressionReason
    ) {
        if isSuppressed {
            popupDismissSuppressionReasons.insert(reason)
            schedulePopupDismissSuppressionFailsafe()
        } else {
            popupDismissSuppressionReasons.remove(reason)
            if popupDismissSuppressionReasons.isEmpty {
                popupDismissSuppressionResetTask?.cancel()
                popupDismissSuppressionResetTask = nil
            }
        }
    }

    func dismissPopup(clearImages: Bool = true) {
        clearPopupDismissSuppressionState()
        if let window = self.popupWindow {
            window.close()
            self.popupWindow = nil
        }

        if clearImages {
            AppState.shared.selectedImages = []
        }
    }

    // MARK: - Onboarding & Settings

    func transitionFromOnboardingToSettings(appState: AppState) {
        if let existingSettingsWindow = settingsWindow, existingSettingsWindow.isVisible {
            onboardingWindow?.close()
            onboardingWindow = nil
            bringWindowToFront(existingSettingsWindow)
            return
        }

        let currentOnboardingWindow = onboardingWindow

        let newSettingsWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )

        newSettingsWindow.title = "Complete Setup"
        newSettingsWindow.identifier = NSUserInterfaceItemIdentifier("SettingsWindow")
        newSettingsWindow.isReleasedWhenClosed = false
        newSettingsWindow.minSize = NSSize(width: 520, height: 440)

        let settingsView =
            SettingsView(appState: appState, showOnlyApiSetup: true)
        let hostingView = NSHostingView(rootView: settingsView)
        newSettingsWindow.contentView = hostingView
        newSettingsWindow.delegate = self

        settingsWindow = newSettingsWindow

        // Center window BEFORE display
        newSettingsWindow.level = .normal
        newSettingsWindow.center()
        
        currentOnboardingWindow?.close()
        onboardingWindow = nil
        
        bringWindowToFront(newSettingsWindow)
    }

    func setOnboardingWindow(
        _ window: NSWindow,
        hostingView: NSHostingView<OnboardingView>
    ) {
        onboardingWindow = window
        window.delegate = self
        window.level = .floating
        window.identifier = NSUserInterfaceItemIdentifier("OnboardingWindow")
        
        window.center()
    }

    func registerSettingsWindow(
        _ window: NSWindow,
        hostingView: NSHostingView<SettingsView>
    ) {
        settingsWindow = window
        window.delegate = self
        window.identifier = NSUserInterfaceItemIdentifier("SettingsWindow")
    }

    func closeSettingsWindow() {
        if let window = settingsWindow {
            window.close()
            settingsWindow = nil
        }
    }

    func showOnboarding(appState: AppState, title: String = "Welcome to Writing Tools") {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 560, height: 600)

        let onboardingView = OnboardingView(appState: appState)
        let hostingView = NSHostingView(rootView: onboardingView)
        window.contentView = hostingView
        window.level = .floating

        setOnboardingWindow(window, hostingView: hostingView)
        bringWindowToFront(window)
    }

    // MARK: - Window Delegate

    func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        let isOnboardingWindow = (window === onboardingWindow)
        let preferredLevel: NSWindow.Level
        if window is PopupWindow {
            preferredLevel = .popUpMenu
        } else if isOnboardingWindow {
            preferredLevel = .floating
        } else {
            preferredLevel = .normal
        }
        if window.level != preferredLevel {
            window.level = preferredLevel
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? PopupWindow else { return }
        // Auto-dismiss popup when it loses focus (e.g., user clicks elsewhere).
        // Skip if a sheet is attached OR if dismissal is temporarily suppressed
        // (e.g., a sheet is about to present but hasn't attached yet).
        if window.attachedSheet == nil && !isPopupDismissSuppressed {
            dismissPopup()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }

        if let popup = window as? PopupWindow {
            popup.cleanup()
            clearPopupDismissSuppressionState()
            if popupWindow === popup {
                popupWindow = nil
            }
        } else if let responseWindow = window as? ResponseWindow {
            removeResponseWindow(responseWindow)
        } else if window === onboardingWindow {
            onboardingWindow = nil
        } else if window === settingsWindow {
            settingsWindow = nil
        }

        window.delegate = nil
    }

    // MARK: - Cleanup

    func cleanupWindows() {
        let windowsToClose = getAllWindows()

        windowsToClose.forEach { window in
            // Set delegate to nil to prevent callbacks during close
            window.delegate = nil
            window.close()
        }
        clearAllWindows()
    }

    private func getAllWindows() -> [NSWindow] {
        var windows: [NSWindow] = []

        if let onboardingWindow {
            windows.append(onboardingWindow)
        }

        if let settingsWindow {
            windows.append(settingsWindow)
        }

        if let popup = popupWindow {
            windows.append(popup)
        }

        windows.append(contentsOf: responseWindows.allObjects)
        return windows
    }

    private func clearAllWindows() {
        onboardingWindow = nil
        settingsWindow = nil
        responseWindows.removeAllObjects()
        clearPopupDismissSuppressionState()
        popupWindow = nil
    }

    deinit {}
}

extension WindowManager {
    private func schedulePopupDismissSuppressionFailsafe() {
        popupDismissSuppressionResetTask?.cancel()
        popupDismissSuppressionResetTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: popupDismissSuppressionFailsafeDelay)
            guard !Task.isCancelled else { return }
            guard !popupDismissSuppressionReasons.isEmpty else { return }
            logger.warning("Resetting popup dismissal suppression via failsafe")
            popupDismissSuppressionReasons.removeAll()
            popupDismissSuppressionResetTask = nil
        }
    }

    private func clearPopupDismissSuppressionState() {
        popupDismissSuppressionResetTask?.cancel()
        popupDismissSuppressionResetTask = nil
        popupDismissSuppressionReasons.removeAll()
    }
}

extension WindowManager {
    enum WindowError: LocalizedError {
        case windowCreationFailed
        case invalidWindowType
        case windowNotFound

        var errorDescription: String? {
            switch self {
            case .windowCreationFailed:
                return "Failed to create window"
            case .invalidWindowType:
                return "Invalid window type"
            case .windowNotFound:
                return "Window not found"
            }
        }
    }
}
