import SwiftUI

/// Settings › Backup: choose a folder once (iCloud Drive or Google Drive in Files); after that every
/// scan and report is copied there by itself. See ReportBackup.swift.
struct BackupSection: View {
    @EnvironmentObject private var store: ProjectStore
    @EnvironmentObject private var inspections: InspectionStore
    @ObservedObject private var backup = BackupCenter.shared
    @State private var picking = false
    @State private var restoring = false
    @State private var restoredNote: String?

    private var homes: [(id: UUID, name: String)] {
        store.projects.filter { $0.sample != true }.map { (id: $0.id, name: $0.addressLine1) }
    }

    var body: some View {
        Section {
            if let name = backup.folderName {
                LabeledContent("Backup folder", value: name)
                Text(backup.running ? "Backing up…" : backup.statusLine)
                    .font(.footnote).foregroundStyle(Theme.muted)
                if let problem = backup.problem {
                    Text(problem).font(.footnote).foregroundStyle(Theme.muted)
                }
                Toggle("Only on Wi-Fi", isOn: $backup.wifiOnly).tint(Theme.ink)
                Button("Back up now") { backup.backUpNow(reports: inspections.reports, homes: homes) }
                    .foregroundStyle(Theme.ink)
                    .disabled(backup.running)
                Button(restoring ? "Restoring…" : "Restore from backup") { restore() }
                    .foregroundStyle(Theme.ink)
                    .disabled(restoring)
                if let restoredNote {
                    Text(restoredNote).font(.footnote).foregroundStyle(Theme.muted)
                }
                Button("Choose another folder") { picking = true }.foregroundStyle(Theme.ink)
            } else {
                Button("Choose a backup folder") { picking = true }.foregroundStyle(Theme.ink)
                if let problem = backup.problem {
                    Text(problem).font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            HStack {
                LabeledContent("Scan copies on this iPhone", value: ScanBackup.lastPlace?.text ?? "After your first scan")
                HelpDot(text: "Every scan is also kept as a .beleefscan file (without video) on this iPhone. Open one in the app to get the home back.")
            }
        } header: {
            Text("Backup")
        } footer: {
            Text(backup.folderName == nil
                 ? "Pick a folder in iCloud Drive or Google Drive (in Files). Every scan and report, with its photos, is copied there after each change, so a lost phone loses nothing."
                 : "Scans and reports, with photos and signatures, are copied after each change. Videos stay on this iPhone.")
        }
        .sheet(isPresented: $picking) {
            BackupFolderPicker { url in
                backup.choose(url, reports: inspections.reports, homes: homes)
            }
            .ignoresSafeArea()
        }
    }

    private func restore() {
        restoring = true
        restoredNote = nil
        Task { @MainActor in
            let n = await backup.restore(inspections: inspections, projects: store)
            restoring = false
            if let n {
                restoredNote = n == 0 ? "Everything in the backup is already on this iPhone." : "Brought back \(n) item\(n == 1 ? "" : "s")."
            } else {
                restoredNote = "The backup folder couldn't be read. Choose it again."
            }
        }
    }
}
