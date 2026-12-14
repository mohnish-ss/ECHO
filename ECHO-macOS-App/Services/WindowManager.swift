import Foundation
import AppKit
import ScreenCaptureKit
import CoreGraphics

/// One screenshot of the capture display plus the windows visible on it.
struct ScreenCapture {
    let image: CGImage
    /// Display size in points; OCR bounds and window frames share this coordinate space.
    let size: CGSize
    /// Visible app windows on the captured display, ordered front to back,
    /// with frames relative to the display's top-left corner.
    let windows: [WindowInfo]
}

/// Captures the screen and discovers which windows are visible on it.
/// Requires the Screen Recording permission.
@MainActor
final class WindowManager {
    private var didRequestScreenRecordingAccess = false

    /// Request screen-recording permission at most once per app run.
    /// Repeatedly invoking ScreenCaptureKit APIs while access is denied can trigger
    /// repeated system prompts, so we gate calls behind this preflight check.
    func ensureScreenRecordingAccess() -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }

        guard !didRequestScreenRecordingAccess else {
            return false
        }

        didRequestScreenRecordingAccess = true
        return CGRequestScreenCaptureAccess()
    }

    /// Captures the main display, leaving out ECHO itself and every app on the
    /// user's exclusion list, and returns the visible windows in z-order.
    func captureMainScreen(excludedApps: Set<String>) async -> ScreenCapture? {
        guard ensureScreenRecordingAccess() else {
            print("⚠️ Screen Recording permission not granted.")
            return nil
        }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        } catch {
            print("⚠️ Unable to fetch shareable content: \(error)")
            return nil
        }

        guard let display = mainDisplay(in: content) else {
            print("⚠️ No displays available for capture.")
            return nil
        }

        // Never capture ECHO's own window (it would feed its own timeline back into itself),
        // nor any app the user excluded.
        let ownBundleID = Bundle.main.bundleIdentifier
        let excludedApplications = content.applications.filter { app in
            app.bundleIdentifier == ownBundleID || isExcluded(app, excludedApps: excludedApps)
        }
        let excludedPIDs = Set(excludedApplications.map(\.processID))

        let filter = SCContentFilter(display: display, excludingApplications: excludedApplications, exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.width = display.width
        configuration.height = display.height
        configuration.showsCursor = false
        configuration.scalesToFit = true

        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            print("⚠️ Screenshot failed: \(error)")
            return nil
        }

        let windows = visibleWindows(in: content, on: display, excludingPIDs: excludedPIDs)
        return ScreenCapture(
            image: image,
            size: CGSize(width: display.width, height: display.height),
            windows: windows
        )
    }

    // MARK: - Helpers

    private func mainDisplay(in content: SCShareableContent) -> SCDisplay? {
        if let screen = NSScreen.main,
           let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
           let match = content.displays.first(where: { $0.displayID == CGDirectDisplayID(number.uint32Value) }) {
            return match
        }
        return content.displays.first
    }

    private func isExcluded(_ app: SCRunningApplication, excludedApps: Set<String>) -> Bool {
        excludedApps.contains(app.applicationName.lowercased()) ||
            excludedApps.contains(app.bundleIdentifier.lowercased())
    }

    /// Normal app windows (layer 0) on `display`, sorted front to back.
    /// ScreenCaptureKit doesn't document its window order, so z-order comes from
    /// CGWindowList, which does list on-screen windows front to back.
    private func visibleWindows(in content: SCShareableContent, on display: SCDisplay, excludingPIDs: Set<pid_t>) -> [WindowInfo] {
        let zOrder = frontToBackWindowIDs()
        let displayFrame = display.frame

        return content.windows
            .filter { window in
                guard window.isOnScreen,
                      window.windowLayer == 0,            // skips menu bar, Dock, wallpaper, overlays
                      window.frame.width > 50, window.frame.height > 50,
                      window.frame.intersects(displayFrame),
                      let app = window.owningApplication,
                      !excludingPIDs.contains(app.processID) else { return false }
                return true
            }
            .sorted { (zOrder[$0.windowID] ?? .max) < (zOrder[$1.windowID] ?? .max) }
            .map { window in
                WindowInfo(
                    ownerName: window.owningApplication?.applicationName ?? "Unknown",
                    windowTitle: window.title ?? "",
                    // Global coordinates → coordinates relative to the captured display
                    frame: AppRect(
                        x: window.frame.origin.x - displayFrame.origin.x,
                        y: window.frame.origin.y - displayFrame.origin.y,
                        width: window.frame.width,
                        height: window.frame.height
                    )
                )
            }
    }

    private func frontToBackWindowIDs() -> [CGWindowID: Int] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return [:]
        }
        var order: [CGWindowID: Int] = [:]
        for (index, info) in list.enumerated() {
            if let number = info[kCGWindowNumber as String] as? NSNumber {
                order[CGWindowID(number.uint32Value)] = index
            }
        }
        return order
    }
}
