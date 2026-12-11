import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            LibrarySettings().tabItem { Label("Library", systemImage: "music.note.list") }
            DestinationSettings().tabItem { Label("Destinations", systemImage: "externaldrive.connected.to.line.below") }
        }
        .frame(width: 620, height: 440)
    }
}

struct LibrarySettings: View {
    @Environment(Library.self) private var library

    var body: some View {
        Form {
            Section {
                ForEach(library.roots, id: \.self) { root in
                    HStack {
                        Image(systemName: FileManager.default.fileExists(atPath: root) ? "folder.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(FileManager.default.fileExists(atPath: root) ? Color.secondary : Color.orange)
                        Text(root).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button(role: .destructive) {
                            library.roots.removeAll { $0 == root }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                    }
                }
                Button("Add Folder…") {
                    if let p = chooseFolder(), !library.roots.contains(p) { library.roots.append(p) }
                }
            } header: {
                Text("Music folders")
            } footer: {
                Text("Mount the NAS share in Finder first; folders show up under /Volumes. A warning icon means the folder isn't reachable right now.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Index") {
                HStack {
                    Text("\(library.tracks.count) tracks indexed")
                    Spacer()
                    Button("Rescan") { library.scan() }
                        .disabled(library.isScanning || library.roots.isEmpty)
                    Button("Rebuild from Scratch") { library.scan(full: true) }
                        .disabled(library.isScanning || library.roots.isEmpty)
                }
                if !library.scanStatus.isEmpty {
                    Text(library.scanStatus).font(.caption).foregroundStyle(.secondary)
                }
                Text("Rescan only reads new or changed files. Rebuild re-reads every tag (use it after retagging lots of files in place). Tracks no longer in these folders are dropped from the index on the next scan.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Tools") {
                toolRow("ffprobe (reads tags)", Tools.ffprobe)
                toolRow("ffmpeg (converts to MP3)", Tools.ffmpeg)
                toolRow("rsync (copies to destination)", Tools.rsync)
                if Tools.ffmpeg == nil || Tools.ffprobe == nil {
                    Text("Install with Homebrew:  brew install ffmpeg").font(.caption).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func toolRow(_ name: String, _ path: String?) -> some View {
        HStack {
            Image(systemName: path == nil ? "xmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(path == nil ? Color.red : Color.green)
            Text(name)
            Spacer()
            Text(path ?? "not found").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct DestinationSettings: View {
    @Environment(Library.self) private var library
    @State private var sshTarget = ""

    var body: some View {
        Form {
            Section {
                if let d = library.destination {
                    LabeledContent {
                        HStack {
                            Button("Change…") { choose() }
                            Button("Remove", role: .destructive) { library.clearDestination() }
                        }
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.name)
                                Text(d.target).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        } icon: { Image(systemName: d.isRemote ? "network" : "folder.fill") }
                    }
                } else {
                    Button("Choose Folder…") { choose() }
                }
            } header: {
                Text("Export folder")
            } footer: {
                Text("Exported tracks go straight into this folder with their original file names. FLAC and other formats become MP3 320 with all tags and cover art; MP3s are copied as they are.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    TextField("user@host:/path", text: $sshTarget)
                        .font(.system(.body, design: .monospaced))
                        .onSubmit(useSSH)
                    Button("Use", action: useSSH).disabled(!sshTarget.contains(":"))
                }
            } header: {
                Text("Or export over SSH (e.g. the Raspberry Pi)")
            } footer: {
                Text("Needs key-based login: run  ssh-copy-id user@host  once in Terminal, and check that  ssh user@host  logs straight in.")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .onAppear { if let d = library.destination, d.isRemote { sshTarget = d.target } }
    }

    private func choose() {
        if let p = chooseFolder(prompt: "Export Here") { library.setDestination(p) }
    }

    private func useSSH() {
        let t = sshTarget.trimmingCharacters(in: .whitespaces)
        if t.contains(":") { library.setDestination(t) }
    }
}
