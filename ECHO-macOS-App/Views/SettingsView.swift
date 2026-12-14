import SwiftUI

struct SettingsView: View {
    @Bindable var activityManager: ActivityManager
    
    @State private var showDeleteConfirmation = false
    /// Slider position while dragging; the capture loop only restarts when the drag ends
    @State private var sliderInterval: TimeInterval = 5
    @State private var excludedAppsText = PrivacySettings.excludedAppsText
    @State private var retentionDays = PrivacySettings.retentionDays
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                // Header
                VStack(alignment: .leading, spacing: 8) {
                    Text("Settings")
                        .font(.largeTitle)
                        .fontWeight(.bold)
                    Text("Customize your ECHO experience and tracking preferences")
                        .foregroundStyle(.secondary)
                }
                
                SettingSection(title: "Capture Settings", description: "Configure automatic screenshot and activity tracking") {
                    HStack(spacing: 16) {
                        Image(systemName: "camera.aperture")
                            .font(.title3)
                            .frame(width: 32, height: 32)
                            .background(Color.gray.opacity(0.2))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(.secondary)
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Enable Tracking").fontWeight(.medium)
                            Text("Automatically capture screenshots at regular intervals").font(.caption).foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                        
                        Toggle("", isOn: Binding(
                            get: { activityManager.isAutoCapturing },
                            set: { newValue in
                                if newValue {
                                    activityManager.startTracking()
                                } else {
                                    activityManager.stopTracking()
                                }
                            }
                        ))
                        .toggleStyle(.switch)
                    }
                    .padding(.vertical, 8)
                    
                    Divider().opacity(0.5)
                    
                    VStack(spacing: 12) {
                        HStack(spacing: 16) {
                            Image(systemName: "timer")
                                .font(.title3)
                                .frame(width: 32, height: 32)
                                .background(Color.gray.opacity(0.2))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .foregroundStyle(.secondary)
                            
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Capture Interval").fontWeight(.medium)
                                Text("How often to capture screenshots").font(.caption).foregroundStyle(.secondary)
                            }
                            
                            Spacer()
                            
                            Text(formatInterval(sliderInterval))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        
                        Slider(value: $sliderInterval, in: 5...60, step: 5, onEditingChanged: { editing in
                            if !editing {
                                activityManager.updateCaptureInterval(sliderInterval)
                            }
                        })
                    }
                    .padding(.vertical, 8)
                    
                    Divider().opacity(0.5)
                    
                    ToggleRow(
                        icon: "doc.text.magnifyingglass",
                        title: "Auto-Generate Events",
                        subtitle: "Create events from captured screenshots",
                        isOn: Binding(
                            get: { activityManager.autoGenerateEvents },
                            set: { activityManager.autoGenerateEvents = $0 }
                        )
                    )
                }
                
                SettingSection(title: "Privacy", description: "Control what ECHO captures and how long it keeps it") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 16) {
                            Image(systemName: "eye.slash")
                                .font(.title3)
                                .frame(width: 32, height: 32)
                                .background(Color.gray.opacity(0.2))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .foregroundStyle(.secondary)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Excluded Apps").fontWeight(.medium)
                                Text("One app name or bundle ID per line. These apps are hidden from every screenshot.").font(.caption).foregroundStyle(.secondary)
                            }
                        }

                        TextEditor(text: $excludedAppsText)
                            .font(.system(.body, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 110)
                            .padding(8)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(Color.contentBackground)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(Color.subtleBorder, lineWidth: 1)
                                    )
                            )
                            .onChange(of: excludedAppsText) { _, newValue in
                                PrivacySettings.excludedAppsText = newValue
                            }
                    }
                    .padding(.vertical, 8)

                    Divider().opacity(0.5)

                    HStack(spacing: 16) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.title3)
                            .frame(width: 32, height: 32)
                            .background(Color.gray.opacity(0.2))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(.secondary)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Keep Activity For").fontWeight(.medium)
                            Text("Older events, including their screen text, are deleted automatically").font(.caption).foregroundStyle(.secondary)
                        }

                        Spacer()

                        Picker("", selection: $retentionDays) {
                            ForEach(PrivacySettings.retentionOptions, id: \.self) { days in
                                Text(retentionLabel(days)).tag(days)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 130)
                        .onChange(of: retentionDays) { _, newValue in
                            PrivacySettings.retentionDays = newValue
                            activityManager.applyRetentionPolicy()
                            activityManager.fetchTodayEvents()
                        }
                    }
                    .padding(.vertical, 8)
                }

                SettingSection(title: "Data Management", description: "Manage your tracked activity data") {
                    HStack(spacing: 16) {
                        Image(systemName: "trash")
                            .font(.title3)
                            .frame(width: 32, height: 32)
                            .background(Color.red.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(.red)
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Delete All Data").fontWeight(.medium)
                            Text("Permanently remove all tracked events, projects and Ask ECHO chat history").font(.caption).foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                        
                        Button("Delete") {
                            showDeleteConfirmation = true
                        }
                        .foregroundStyle(.red)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.red.opacity(0.1))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(Color.red.opacity(0.3), lineWidth: 1)
                                )
                        )
                        .buttonStyle(.plain)
                        .confirmationDialog("Delete All Data?", isPresented: $showDeleteConfirmation) {
                            Button("Delete All Data", role: .destructive) {
                                activityManager.clearAllEvents()
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("This permanently deletes all tracked events, projects, pending captures and chat history. This can't be undone.")
                        }
                    }
                    .padding(.vertical, 8)
                }
                
            }
            .padding(30)
        }
        .onAppear {
            sliderInterval = activityManager.captureInterval
        }
    }

    private func retentionLabel(_ days: Int) -> String {
        switch days {
        case 0: return "Forever"
        case 365: return "1 year"
        default: return "\(days) days"
        }
    }
    
    private func formatInterval(_ seconds: TimeInterval) -> String {
        if seconds < 60 {
            return "\(Int(seconds))s"
        } else {
            let minutes = Int(seconds / 60)
            return "\(minutes)m"
        }
    }
}

struct SettingSection<Content: View>: View {
    let title: String
    let description: String
    let content: Content
    
    init(title: String, description: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.description = description
        self.content = content()
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            
            VStack(spacing: 0) {
                content
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.cardBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.subtleBorder, lineWidth: 1)
                    )
            )
        }
    }
}

struct ToggleRow: View {
    let icon: String
    let title: String
    let subtitle: String
    @Binding var isOn: Bool
    
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.title3)
                .frame(width: 32, height: 32)
                .background(Color.gray.opacity(0.2))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(.secondary)
            
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            
            Spacer()
            
            Toggle("", isOn: $isOn)
                .toggleStyle(.switch)
        }
        .padding(.vertical, 8)
    }
}
