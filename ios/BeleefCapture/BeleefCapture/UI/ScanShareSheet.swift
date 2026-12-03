import SwiftUI

/// "Share scan file": one `.beleefscan` file with everything the home was built from, to keep, send
/// to support, or open again in a newer version of the app.
struct ScanShareSheet: View {
    let project: Project
    @Environment(\.dismiss) private var dismiss
    @State private var includeVideo = false
    @State private var file: URL?
    @State private var working = false
    @State private var failed = false

    private var folder: URL { ProjectStore.folder(project.id) }
    private var hasVideo: Bool { FileManager.default.fileExists(atPath: ProjectStore.videoURL(project.id).path) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("One file with everything this home was built from. Open it in Beleef Capture, now or after an update, to make the plan again without rescanning.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                if hasVideo {
                    Toggle("Include video", isOn: $includeVideo)
                        .onChange(of: includeVideo) { _, _ in file = nil }
                }
                Text("About \(ByteCountFormatter.string(fromByteCount: ScanPackage.size(of: folder, includeVideo: includeVideo), countStyle: .file))")
                    .font(.footnote).foregroundStyle(Theme.muted)
                if failed {
                    Text("The file couldn't be made. Free up some space on this iPhone and try again.")
                        .font(.footnote).foregroundStyle(Color.red).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if let file {
                    ShareLink(item: file) {
                        Text("Share").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButton())
                } else {
                    Button(working ? "Making the file…" : "Make the file") { make() }
                        .buttonStyle(PrimaryButton())
                        .disabled(working)
                }
            }
            .padding(20)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Share scan file")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }

    private func make() {
        working = true
        failed = false
        let folder = folder, video = includeVideo
        let name = project.addressLine1.isEmpty ? "Beleef scan" : project.addressLine1
        Task.detached(priority: .userInitiated) {
            let url = try? ScanPackage.write(folder: folder, fileName: name, includeVideo: video)
            await MainActor.run {
                working = false
                if let url { file = url } else { failed = true }
            }
        }
    }
}

/// A quiet line for a home built by an older version: rebuild it with this one.
struct OlderVersionLine: View {
    let project: Project
    var rebuild: () -> Void
    var rebuildCopy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Made with an older version of the app")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
            Text("Rebuild makes the plan again from the scan with this version. Your edits on this plan are replaced; Rebuild as a copy keeps this one as it is.")
                .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Rebuild", action: rebuild).buttonStyle(SecondaryButton())
                Button("Rebuild as a copy", action: rebuildCopy).buttonStyle(SecondaryButton())
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
