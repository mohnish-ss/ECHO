import SwiftUI

/// A centered icon, title, message and optional action, used wherever a list has nothing to show.
struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.largeTitle)
                .imageScale(.large)
                .foregroundStyle(Color.mutedGray)
                .padding(.bottom, 4)
            Text(title)
                .font(.title3)
                .fontWeight(.medium)
                .foregroundStyle(.white)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Color.mutedGray)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(PrimaryCapsuleButtonStyle())
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }
}

/// The right empty state for "no events yet today", depending on whether tracking is on.
struct NoActivityTodayView: View {
    let activityManager: ActivityManager

    var body: some View {
        if activityManager.isAutoCapturing {
            EmptyStateView(
                icon: "clock.arrow.circlepath",
                title: "Tracking is on",
                message: "Nothing recorded yet. Your first events appear within about 2 minutes."
            )
        } else {
            EmptyStateView(
                icon: "pause.circle",
                title: "Tracking is paused",
                message: "Start tracking and ECHO will build your timeline from what's on screen. Everything stays on this Mac.",
                actionTitle: "Start Tracking",
                action: { activityManager.startTracking() }
            )
        }
    }
}
