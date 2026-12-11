import SwiftUI

struct PoolView: View {
    @Environment(Library.self) private var library
    @State private var selection = Set<Int64>()
    @State private var dropTargeted = false
    @State private var showExport = false

    private var destination: Destination? { library.destination }

    var body: some View {
        VStack(spacing: 0) {
            header
            list
            footer
        }
        .background(Theme.panel)
        .sheet(isPresented: $showExport) {
            if let destination {
                ExportSheet(tracks: library.pool, destination: destination)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Pool").font(Theme.font(22, .bold)).foregroundStyle(Theme.text)
                Text(summary).font(Theme.font(12)).foregroundStyle(Theme.dim).lineLimit(2)
            }
            Spacer()
            if !library.pool.isEmpty {
                Button("Clear") { library.clearPool(); selection.removeAll() }
                    .buttonStyle(GhostButtonStyle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private var summary: String {
        let n = library.pool.count
        guard n > 0 else { return "Drop tracks here to export them" }
        // MP3s are copied as-is (their real size); everything else is estimated as a 320 kbps encode.
        let bytes = library.pool.reduce(Int64(0)) { $0 + ($1.needsConversion ? Int64($1.duration * 320_000 / 8) : $1.size) }
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        let convert = library.pool.filter(\.needsConversion).count
        let how = convert == 0 ? "all MP3, copied as-is"
                : convert == n ? "all converted to MP3"
                : "\(convert) converted, \(n - convert) copied"
        return "\(n) track\(n == 1 ? "" : "s") · ≈\(size) · \(how)"
    }

    private var list: some View {
        List(selection: $selection) {
            ForEach(library.pool) { t in
                PoolRow(track: t, selected: selection.contains(t.id)) {
                    library.removeFromPool([t.id]); selection.remove(t.id)
                }
                .tag(t.id)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .onMove { library.movePool(from: $0, to: $1) }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 40)
        .contextMenu(forSelectionType: Int64.self) { ids in
            Button("Remove from Pool") { library.removeFromPool(ids); selection.subtract(ids) }
        }
        .onDeleteCommand {
            library.removeFromPool(selection); selection.removeAll()
        }
        .dropDestination(for: String.self) { items, _ in
            let ids = items.flatMap { DragPayload.decode($0) }
            library.addToPool(ids)
            return !ids.isEmpty
        } isTargeted: { dropTargeted = $0 }
        .overlay {
            if library.pool.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 34, weight: .light))
                    Text("Drag tracks here").font(Theme.font(15, .semibold)).foregroundStyle(Theme.muted)
                    Text("or double-click a track, or press Return").font(Theme.font(12))
                }
                .foregroundStyle(Theme.dim)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(Theme.line)
                    .padding(12))
                .allowsHitTesting(false)
            }
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.accentBright.opacity(0.08))
                    .strokeBorder(Theme.accentBright, lineWidth: 2)
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("EXPORT TO").font(Theme.font(10, .semibold)).tracking(0.6).foregroundStyle(Theme.dim)
            if let d = destination {
                HStack(spacing: 10) {
                    Image(systemName: d.isRemote ? "network" : "folder.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.accentBright)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(d.name).font(Theme.font(13, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                        Text(d.target).font(Theme.font(11)).foregroundStyle(Theme.dim)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .help(d.target)
                    Spacer(minLength: 4)
                    Button("Change…") { chooseDestination() }
                        .buttonStyle(GhostButtonStyle())
                    Button { library.clearDestination() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                        .buttonStyle(IconButtonStyle())
                        .help("Remove destination")
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.ground))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
            } else {
                Button { chooseDestination() } label: {
                    Label("Choose Folder…", systemImage: "folder.badge.plus")
                }
                .buttonStyle(SolidButtonStyle(color: Theme.hover, hoverColor: Theme.line, pressedColor: Theme.line, height: 32, fontSize: 13))
            }
            Button {
                showExport = true
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(SolidButtonStyle())
            .keyboardShortcut("e", modifiers: [.command])
            .disabled(library.pool.isEmpty || destination == nil)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private func chooseDestination() {
        if let p = chooseFolder(prompt: "Export Here") { library.setDestination(p) }
    }
}

struct PoolRow: View {
    let track: Track
    let selected: Bool
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            PlayableArt(track: track, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).font(Theme.font(13, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(track.artist.isEmpty ? track.browseArtist : track.artist)
                    .font(Theme.font(12)).foregroundStyle(Theme.dim).lineLimit(1)
            }
            Spacer(minLength: 6)
            // What export will do with this track.
            Text(track.needsConversion ? "\(track.fileExtension.uppercased()) → MP3"
                                       : (track.bitrate > 0 ? "MP3 \(track.bitrate)k" : "MP3"))
                .font(Theme.font(10, .bold))
                .foregroundStyle(track.needsConversion ? Theme.accentBright : Theme.dim)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).fill(track.needsConversion ? Theme.selectedRow : Theme.hover))
                .fixedSize()
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 16, height: 16) }
                .buttonStyle(IconButtonStyle())
                .help("Remove from pool")
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
        .background(selected ? Theme.selectedRow : (hovering ? Theme.hover : .clear))
        .overlay(alignment: .leading) {
            if selected { Rectangle().fill(Theme.accentBright).frame(width: 3) }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rowLine).frame(height: 1) }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

struct ExportSheet: View {
    let tracks: [Track]
    let destination: Destination
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var job = ExportJob()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Exporting \(tracks.count) tracks to \(destination.name)").font(.headline)
            Text(destination.target).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)

            ProgressView(value: job.fraction) {
                Text(job.phase)
            } currentValueLabel: {
                Text("\(job.done) / \(job.total)")
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(job.log.enumerated()), id: \.offset) { item in
                            Text(item.element).font(.system(.caption, design: .monospaced)).id(item.offset)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 180)
                .background(Color(nsColor: .textBackgroundColor))
                .onChange(of: job.log.count) { _, n in proxy.scrollTo(n - 1, anchor: .bottom) }
            }

            if !job.errors.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Problems (\(job.errors.count))").font(.subheadline).foregroundStyle(.red)
                    ScrollView {
                        VStack(alignment: .leading) {
                            ForEach(job.errors, id: \.self) { Text($0).font(.caption).textSelection(.enabled) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 100)
                }
            }

            HStack {
                Spacer()
                if job.isRunning {
                    Button("Cancel") { job.cancel() }
                } else {
                    if job.finished && !job.failed {
                        Button("Clear Pool & Close") { library.clearPool(); dismiss() }
                    }
                    Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 560)
        .interactiveDismissDisabled(job.isRunning)
        .onAppear { job.start(tracks: tracks, destination: destination) }
    }
}
