import SwiftUI

// MARK: - Color Theme
extension Color {
    static let sidebarBackground = Color(red: 0.06, green: 0.06, blue: 0.07)
    static let cardBackground = Color(red: 0.10, green: 0.10, blue: 0.12)
    static let contentBackground = Color(red: 0.08, green: 0.08, blue: 0.09)
    static let mutedGray = Color(red: 0.60, green: 0.60, blue: 0.65)
    static let subtleBorder = Color.white.opacity(0.12)
    static let glassFill = Color.white.opacity(0.08)
    static let glassStroke = Color.white.opacity(0.15)
}

enum NavigationItem: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case timeline = "Timeline"
    case ask = "Ask"
    case projects = "Projects"
    case settings = "Settings"
    case profile = "Profile"
    
    var id: String { rawValue }
    
    var icon: String {
        switch self {
        case .dashboard: return "house"
        case .timeline: return "chart.xyaxis.line"
        case .ask: return "magnifyingglass"
        case .projects: return "folder"
        case .settings: return "gearshape"
        case .profile: return "person"
        }
    }
}

struct SidebarView: View {
    @Bindable var activityManager: ActivityManager
    @Binding var selection: NavigationItem?
    
    var body: some View {
        VStack(spacing: 0) {
            // Scrollable Content Region
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    // Logo from Assets
                    Image("ECHOLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(height: 36)
                        .opacity(0.9)
                        .padding(.top, 24)
                        .padding(.bottom, 36)
                    
                    // Navigation
                    VStack(spacing: 8) {
                        ForEach(NavigationItem.allCases) { item in
                            SidebarRow(item: item, isSelected: selection == item) {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    selection = item
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            
            Spacer()
            
            // Status card: tracking state and one Pause/Resume button
            SwiftUI.TimelineView(.periodic(from: .now, by: 5)) { context in
                VStack(spacing: 12) {
                    VStack(spacing: 6) {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(activityManager.isAutoCapturing ? Color.green.opacity(0.9) : Color.yellow.opacity(0.8))
                                .frame(width: 10, height: 10)
                                .shadow(color: activityManager.isAutoCapturing ? Color.green.opacity(0.5) : .clear, radius: 4)
                            Text(activityManager.isAutoCapturing ? "Tracking" : "Paused")
                                .font(.subheadline)
                                .fontWeight(.medium)
                                .foregroundStyle(.white.opacity(0.9))
                        }

                        Text(activityManager.isAutoCapturing
                             ? DisplayFormat.captureStatus(lastCaptureAt: activityManager.lastCaptureAt, now: context.date)
                             : "Resume to keep recording activity")
                            .font(.caption)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(Color.mutedGray)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity)
                    }

                    Button {
                        if activityManager.isAutoCapturing {
                            activityManager.stopTracking()
                        } else {
                            activityManager.startTracking()
                        }
                    } label: {
                        Label(activityManager.isAutoCapturing ? "Pause" : "Resume",
                              systemImage: activityManager.isAutoCapturing ? "pause.fill" : "play.fill")
                            .font(.caption)
                            .fontWeight(.medium)
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background {
                                Color.clear
                                    .glassEffect()
                                    .clipShape(Capsule())
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: 18)
                    .fill(Color.cardBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18)
                            .stroke(Color.subtleBorder, lineWidth: 1)
                    )
            )
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.sidebarBackground.ignoresSafeArea())
    }
}

// MARK: - Sidebar Row Component
struct SidebarRow: View {
    let item: NavigationItem
    let isSelected: Bool
    let action: () -> Void
    
    @State private var isHovered = false
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: item.icon)
                    .font(.body)
                    .frame(width: 22)
                Text(item.rawValue)
                    .font(.body)
                    .fontWeight(.medium)
                Spacer()
            }
            .padding(.vertical, 11)
            .padding(.horizontal, 14)
            .foregroundStyle(isSelected ? .white : (isHovered ? .white : Color.mutedGray))
            .background {
                if isSelected || isHovered {
                    Color.clear
                        .glassEffect()
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }
            }
            .scaleEffect(isHovered ? 1.01 : 1.0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }
}


