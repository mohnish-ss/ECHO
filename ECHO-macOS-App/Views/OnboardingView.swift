import SwiftUI
import CoreGraphics
import AppKit

/// First-run walkthrough: what ECHO captures, Screen Recording permission, then start tracking.
struct OnboardingView: View {
    let activityManager: ActivityManager
    let onFinish: () -> Void

    private enum Step: Int, CaseIterable { case privacy, permission, start }

    @State private var step: Step = .privacy
    @State private var hasScreenAccess = CGPreflightScreenCaptureAccess()

    private static let screenRecordingSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                // Step dots
                HStack(spacing: 6) {
                    ForEach(Step.allCases, id: \.self) { item in
                        Capsule()
                            .fill(item == step ? Color.blue : Color.white.opacity(0.2))
                            .frame(width: item == step ? 18 : 6, height: 6)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
                Spacer()
                Button("Skip") { onFinish() }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.mutedGray)
            }
            .padding(24)

            Group {
                switch step {
                case .privacy: privacyStep
                case .permission: permissionStep
                case .start: startStep
                }
            }
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack {
                if step != .privacy {
                    Button("Back") { withAnimation { step = Step(rawValue: step.rawValue - 1) ?? .privacy } }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.mutedGray)
                }
                Spacer()
                switch step {
                case .privacy, .permission:
                    Button("Continue") { withAnimation { step = Step(rawValue: step.rawValue + 1) ?? .start } }
                        .buttonStyle(PrimaryCapsuleButtonStyle())
                        .keyboardShortcut(.defaultAction)
                case .start:
                    Button("Start Tracking") {
                        activityManager.startTracking()
                        onFinish()
                    }
                    .buttonStyle(PrimaryCapsuleButtonStyle())
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
        }
        .frame(width: 540, height: 460)
        .background(Color.contentBackground)
        .preferredColorScheme(.dark)
        .task {
            // Pick up a permission granted in System Settings while this sheet is open
            while !Task.isCancelled {
                hasScreenAccess = CGPreflightScreenCaptureAccess()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var privacyStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "lock.shield")
                .font(.largeTitle)
                .foregroundStyle(.cyan)
            Text("Welcome to ECHO")
                .font(.title)
                .fontWeight(.bold)
            Text("ECHO reads the text on your screen every few seconds and turns it into a timeline of what you worked on.")
                .foregroundStyle(Color.mutedGray)
            VStack(alignment: .leading, spacing: 10) {
                Label("Everything stays on this Mac. Text recognition and summaries run on-device.", systemImage: "desktopcomputer")
                Label("ECHO never captures itself, and skips captures while you're idle or the screen is locked.", systemImage: "eye.slash")
                Label("Excluded by default: \(PrivacySettings.defaultExcludedApps.joined(separator: ", ")). Change this in Settings.", systemImage: "hand.raised")
            }
            .font(.callout)
            .foregroundStyle(.white.opacity(0.9))
        }
    }

    private var permissionStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "rectangle.dashed.badge.record")
                .font(.largeTitle)
                .foregroundStyle(.cyan)
            Text("Allow Screen Recording")
                .font(.title)
                .fontWeight(.bold)
            Text("macOS needs your permission before ECHO can read what's on screen. After you turn it on, macOS may ask you to reopen ECHO.")
                .foregroundStyle(Color.mutedGray)

            HStack(spacing: 8) {
                Image(systemName: hasScreenAccess ? "checkmark.circle.fill" : "xmark.circle")
                    .foregroundStyle(hasScreenAccess ? .green : .orange)
                Text(hasScreenAccess ? "Screen Recording is allowed" : "Screen Recording is not allowed yet")
                    .fontWeight(.medium)
            }

            if !hasScreenAccess {
                HStack(spacing: 12) {
                    Button("Request Access") {
                        hasScreenAccess = CGRequestScreenCaptureAccess()
                    }
                    .buttonStyle(PrimaryCapsuleButtonStyle())
                    Link("Open System Settings", destination: Self.screenRecordingSettings)
                }
            }
        }
    }

    private var startStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "record.circle")
                .font(.largeTitle)
                .foregroundStyle(.green)
            Text("You're ready")
                .font(.title)
                .fontWeight(.bold)
            Text("Start tracking now. Your first events show up on the Dashboard within about 2 minutes. You can pause any time from the sidebar or the ECHO icon in the menu bar.")
                .foregroundStyle(Color.mutedGray)
            if !hasScreenAccess {
                Label("Screen Recording isn't allowed yet, so tracking won't start until it is.", systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }
}

/// The blue capsule used for primary actions across ECHO.
struct PrimaryCapsuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.blue.opacity(configuration.isPressed ? 0.4 : 0.6)))
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Capsule())
    }
}
