//
//  ContentView.swift
//  ECHO-macOS-App
//
//  Created by Mohnish on 2026-01-27.
//

import SwiftUI
import SwiftData

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    let activityManager: ActivityManager
    @Bindable var navigation: AppNavigation
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(activityManager: activityManager, selection: $navigation.selection)
                .navigationSplitViewColumnWidth(min: 260, ideal: 260, max: 300)
        } detail: {
            ZStack {
                Color.contentBackground
                    .ignoresSafeArea()
                
                switch navigation.selection {
                case .dashboard:
                    DashboardView(activityManager: activityManager)
                case .timeline:
                    TimelineView(activityManager: activityManager)
                case .ask:
                    AskView(activityManager: activityManager)
                case .projects:
                    ProjectsView(activityManager: activityManager)
                case .settings:
                    SettingsView(activityManager: activityManager)
                case .profile:
                    ProfileView(activityManager: activityManager)
                case .none:
                    Text("Select an item")
                }
            }
        }
        // The custom palette is designed for dark mode only
        .preferredColorScheme(.dark)
        .onAppear {
            activityManager.configure(with: modelContext)
        }
        .sheet(isPresented: Binding(
            get: { !hasCompletedOnboarding },
            set: { if !$0 { hasCompletedOnboarding = true } }
        )) {
            OnboardingView(activityManager: activityManager) {
                hasCompletedOnboarding = true
            }
            .interactiveDismissDisabled()
        }
    }
}

#Preview {
    ContentView(activityManager: ActivityManager(), navigation: AppNavigation())
        .modelContainer(for: [Event.self, Project.self], inMemory: true)
}
