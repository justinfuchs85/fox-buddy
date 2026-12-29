import SwiftUI
import UniformTypeIdentifiers
import FoxBuddyKit

/// Settings › Backup: the iCloud copy, and a file of your own.
struct BackupView: View {
    @EnvironmentObject var den: DenModel
    @ObservedObject var backup: CloudBackup
    @State private var importing = false
    @State private var note: String?
    @State private var confirmStartOver = false
    @State private var confirmDelete = false

    var body: some View {
        List {
            Section {
                Toggle("Back up to iCloud", isOn: Binding(get: { backup.enabled }, set: { backup.enabled = $0; if $0 { den.scheduleHeadsUp() } }))
                if backup.enabled { Text(statusLine).foregroundStyle(.secondary) }
                if backup.status == .waitingForKey {
                    Button("Start a New Backup", role: .destructive) { confirmStartOver = true }
                }
                Button("Delete the iCloud Copy", role: .destructive) { confirmDelete = true }
            } footer: {
                Text("A sealed copy of the den goes to your own iCloud: your habits, what you logged, his room and the sketchbook. The key that opens it is kept in iCloud Keychain, so only your own devices can open it. Apple can't. It's kept out of sight, so it won't show up in Files or iCloud Drive; on a new iPhone signed in to the same Apple Account, the den comes back by itself.")
            }
            Section {
                ShareLink(item: DenFile(ledger: den.ledger), preview: SharePreview("Narmeset's den", image: Image(systemName: "doc"))) {
                    Label("Save a Copy", systemImage: "square.and.arrow.up")
                }
                Button { importing = true } label: { Label("Open a Saved Copy…", systemImage: "square.and.arrow.down") }
                if let note { Text(note).foregroundStyle(.secondary) }
            } header: {
                Text("A file of your own")
            } footer: {
                Text("Save a Copy makes a readable file of everything in the den, for Files or anywhere you keep things. Open a Saved Copy picks one of those files and adds it to this den; nothing here is lost.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.fgSurface)
        .navigationTitle("Backup")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url), let copy = try? DenBackup.importFile(data) {
                den.importCopy(copy)
                note = "Added. \(den.ledger.goodDays.count) good days in the den now."
            } else {
                note = "That file isn't a Fox Buddy den."
            }
        }
        .confirmationDialog("Delete the iCloud copy?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete the iCloud Copy", role: .destructive) { backup.deleteCopy() }
        } message: {
            Text("The copy and its key are removed from iCloud on all your devices, and backup turns off. The den on this iPhone stays as it is.")
        }
        .confirmationDialog("Start a new backup?", isPresented: $confirmStartOver, titleVisibility: .visible) {
            Button("Start a New Backup", role: .destructive) { backup.startOver(with: den.ledger) }
        } message: {
            Text("The copy in iCloud was sealed with a key this iPhone doesn't have yet. Keys can take a while to arrive, and won't at all if iCloud Keychain was off on your old phone. A new backup from this den replaces that copy for good.")
        }
    }

    private var statusLine: String {
        switch backup.status {
        case .off: return "Off"
        case .working: return "Getting ready…"
        case .noAccount: return "Waiting for iCloud. Check that you're signed in to an Apple Account in Settings."
        case .waitingForKey: return "There's a backup in iCloud, but its key hasn't reached this iPhone yet. Check that iCloud Keychain (Passwords) is on in Settings › Apple Account › iCloud."
        case .backedUp(let d): return "Backed up \(d.formatted(.relative(presentation: .named)))"
        }
    }
}

/// The den as a file, for the share sheet.
struct DenFile: Transferable {
    let ledger: Ledger
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { file in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Narmeset's den.json")
            try DenBackup.exportFile(file.ledger).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}
