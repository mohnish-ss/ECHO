import SwiftUI

struct ProfileView: View {
    // Persistent profile data (empty until the user fills it in)
    @AppStorage("userName") private var userName = ""
    @AppStorage("userTitle") private var userTitle = ""
    @AppStorage("userEmail") private var userEmail = ""
    @State private var showingEditProfile = false
    
    // Temporary state for editing
    @State private var editName = ""
    @State private var editTitle = ""
    @State private var editEmail = ""
    
    // Activity manager for real stats
    @Bindable var activityManager: ActivityManager
    
    private var stats: ProfileStats { activityManager.profileStats }
    private let dayLabels = ActivityStats.weekdayLabels()
    
    var totalHoursTracked: String {
        ActivityStats.formatHours(stats.totalHours)
    }
    
    var activeStreak: String {
        let days = stats.streakDays
        return "\(days) day\(days == 1 ? "" : "s")"
    }
    
    var weeklyHours: String {
        ActivityStats.formatHours(stats.weeklyHours)
    }
    
    var dailyHours: [Double] {
        stats.dailyHours
    }
    
    var displayName: String {
        userName.trimmingCharacters(in: .whitespaces).isEmpty ? "Your Name" : userName
    }
    
    var userInitials: String {
        let components = userName.split(separator: " ")
        if components.count >= 2 {
            return "\(components[0].prefix(1))\(components[1].prefix(1))".uppercased()
        } else if let first = components.first {
            return String(first.prefix(2)).uppercased()
        }
        return "?"
    }
    
    /// Which weekday index is today, in the calendar's week order
    var todayIndex: Int {
        ActivityStats.weekdayIndex(for: Date())
    }
    
    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                // Header Card
                HStack(spacing: 20) {
                    Circle()
                        .fill(Color.blue)
                        .frame(width: 80, height: 80)
                        .overlay(
                            Text(userInitials)
                                .font(.title)
                                .fontWeight(.bold)
                                .foregroundStyle(.white)
                        )
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text(displayName)
                            .font(.title)
                            .fontWeight(.bold)
                            .foregroundStyle(userName.isEmpty ? Color.secondary : Color.primary)
                        if !userTitle.isEmpty {
                            Text(userTitle)
                                .foregroundStyle(.secondary)
                        }
                        
                        if !userEmail.isEmpty {
                            HStack(spacing: 16) {
                                Label(userEmail, systemImage: "envelope")
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                        }
                    }
                    
                    Spacer()
                    
                    Button("Edit Profile") {
                        editName = userName
                        editTitle = userTitle
                        editEmail = userEmail
                        showingEditProfile = true
                    }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.cardBackground)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(Color.subtleBorder, lineWidth: 1)
                                )
                        )
                        .buttonStyle(.plain)
                }
                .padding(24)
                .background(
                    RoundedRectangle(cornerRadius: 16)
                        .fill(Color.cardBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(Color.subtleBorder, lineWidth: 1)
                        )
                )
                
                // Stats Row
                HStack(spacing: 20) {
                    ProfileStatCard(icon: "clock", value: totalHoursTracked, label: "Total Time Tracked", color: .blue)
                    ProfileStatCard(icon: "flame", value: activeStreak, label: "Active Streak", color: .orange)
                }
                
                // Weekly Graph — real data
                VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        Text("This Week")
                            .font(.title3)
                            .fontWeight(.semibold)
                        
                        Spacer()
                        
                        Text("\(weeklyHours) total")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    
                    let maxHours = max(dailyHours.max() ?? 1, 1)
                    
                    HStack(alignment: .bottom, spacing: 12) {
                        ForEach(0..<7, id: \.self) { index in
                            let hours = dailyHours[index]
                            let barHeight = max(hours / maxHours * 100, hours > 0 ? 8 : 4)
                            let isToday = index == todayIndex
                            let isPast = index <= todayIndex
                            
                            VStack(spacing: 8) {
                                // Hours label
                                if hours > 0 {
                                    Text(hours >= 1 ? String(format: "%.1fh", hours) : String(format: "%.0fm", hours * 60))
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(isToday ? .blue : .secondary)
                                }
                                
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(isToday ? Color.blue : (isPast && hours > 0 ? Color.blue.opacity(0.5) : Color.gray.opacity(0.15)))
                                    .frame(height: barHeight)
                                
                                Text(dayLabels[index])
                                    .font(.caption)
                                    .fontWeight(isToday ? .semibold : .regular)
                                    .foregroundStyle(isToday ? .blue : .secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(height: 140)
                    .padding(.top, 10)
                }
                .padding(24)
                .background(
                    RoundedRectangle(cornerRadius: 16)
                        .fill(Color.cardBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(Color.subtleBorder, lineWidth: 1)
                        )
                )
                
                // Top Apps This Week
                VStack(alignment: .leading, spacing: 16) {
                    Text("Top Apps This Week")
                        .font(.title3)
                        .fontWeight(.semibold)
                    
                    let topApps = stats.topApps
                    
                    if topApps.isEmpty {
                        HStack {
                            Spacer()
                            VStack(spacing: 8) {
                                Image(systemName: "app.dashed")
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                                Text("No app usage recorded this week")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 20)
                            Spacer()
                        }
                    } else {
                        let maxHours = max(topApps.first?.hours ?? 1, 0.01)
                        
                        ForEach(topApps, id: \.name) { app in
                            HStack(spacing: 12) {
                                Text(app.name)
                                    .font(.subheadline)
                                    .fontWeight(.medium)
                                    .frame(width: 120, alignment: .leading)
                                
                                GeometryReader { geo in
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(Color.blue.opacity(0.5))
                                        .frame(width: max(geo.size.width * CGFloat(app.hours / maxHours), 4))
                                }
                                .frame(height: 20)
                                
                                Text(ActivityStats.formatHours(app.hours))
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: 60, alignment: .trailing)
                            }
                        }
                    }
                }
                .padding(24)
                .background(
                    RoundedRectangle(cornerRadius: 16)
                        .fill(Color.cardBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(Color.subtleBorder, lineWidth: 1)
                        )
                )
            }
            .padding(30)
        }
        .sheet(isPresented: $showingEditProfile) {
            EditProfileSheet(
                name: $editName,
                title: $editTitle,
                email: $editEmail,
                onSave: {
                    userName = editName
                    userTitle = editTitle
                    userEmail = editEmail
                    showingEditProfile = false
                },
                onCancel: {
                    showingEditProfile = false
                }
            )
        }
    }
}

struct ProfileStatCard: View {
    let icon: String
    let value: String
    let label: String
    let color: Color
    
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.title2)
                .frame(width: 48, height: 48)
                .background(color.opacity(0.1))
                .clipShape(Circle())
                .foregroundStyle(color)
            
            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.title2)
                    .fontWeight(.bold)
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.subtleBorder, lineWidth: 1)
                )
        )
    }
}



