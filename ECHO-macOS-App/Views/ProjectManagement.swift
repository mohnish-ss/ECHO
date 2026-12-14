import SwiftUI
import SwiftData

/// Rename / Merge into… / Confirm / Delete for one project. Used in the project row's
/// context menu and in the project detail view's actions menu.
struct ProjectActionButtons: View {
    let project: Project
    let allProjects: [Project]
    let activityManager: ActivityManager
    let onRename: (Project) -> Void
    let onDelete: (Project) -> Void
    /// Called just before `project` is merged away, so callers can stop showing it
    let onWillRemove: (Project) -> Void

    private var mergeTargets: [Project] {
        allProjects.filter { $0.persistentModelID != project.persistentModelID }
    }

    var body: some View {
        Button("Rename…", systemImage: "pencil") { onRename(project) }

        if !mergeTargets.isEmpty {
            Menu("Merge into…", systemImage: "arrow.triangle.merge") {
                ForEach(mergeTargets) { target in
                    Button(target.displayName) {
                        onWillRemove(project)
                        activityManager.mergeProject(project, into: target)
                    }
                }
            }
        }

        if project.isAutoCreated {
            Button("Keep Project", systemImage: "checkmark.seal") {
                activityManager.confirmProject(project)
            }
        }

        Divider()

        Button("Delete…", systemImage: "trash", role: .destructive) { onDelete(project) }
    }
}

/// Attaches the rename sheet and delete confirmation that `ProjectActionButtons` opens.
struct ProjectManagementModifier: ViewModifier {
    let activityManager: ActivityManager
    @Binding var renameTarget: Project?
    @Binding var deleteTarget: Project?
    let onWillRemove: (Project) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(item: $renameTarget) { project in
                RenameProjectSheet(currentName: project.name) { newName in
                    activityManager.renameProject(project, to: newName)
                }
            }
            .confirmationDialog(
                "Delete \"\(deleteTarget?.displayName ?? "project")\"?",
                isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
                titleVisibility: .visible,
                presenting: deleteTarget
            ) { project in
                Button("Delete Project", role: .destructive) {
                    onWillRemove(project)
                    deleteTarget = nil
                    activityManager.deleteProject(project)
                }
                Button("Cancel", role: .cancel) { deleteTarget = nil }
            } message: { _ in
                Text("Its events stay on your timeline but won't belong to any project. This can't be undone.")
            }
    }
}

extension View {
    func projectManagement(activityManager: ActivityManager, renameTarget: Binding<Project?>,
                           deleteTarget: Binding<Project?>, onWillRemove: @escaping (Project) -> Void) -> some View {
        modifier(ProjectManagementModifier(activityManager: activityManager, renameTarget: renameTarget,
                                           deleteTarget: deleteTarget, onWillRemove: onWillRemove))
    }
}

/// Edits a project's name. `onSave` returns false when the name can't be used.
struct RenameProjectSheet: View {
    let currentName: String
    let onSave: (String) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var showError = false

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Rename Project")
                .font(.title2)
                .fontWeight(.bold)
            TextField("Project name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            if showError {
                Text("Another project already uses that name.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Text("Every event in this project moves to the new name.")
                .font(.caption)
                .foregroundStyle(Color.mutedGray)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 380)
        .background(Color.contentBackground)
        .onAppear { name = currentName }
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        if onSave(trimmed) {
            dismiss()
        } else {
            showError = true
        }
    }
}
