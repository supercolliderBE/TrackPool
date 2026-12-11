import SwiftUI
import AppKit

/// Drag payload: a list of track ids, encoded as text.
enum DragPayload {
    static let prefix = "trackpool-ids:"
    static func encode(_ ids: [Int64]) -> String { prefix + ids.map(String.init).joined(separator: ",") }
    static func decode(_ s: String) -> [Int64] {
        guard s.hasPrefix(prefix) else { return [] }
        return s.dropFirst(prefix.count).split(separator: ",").compactMap { Int64($0) }
    }
}

struct ContentView: View {
    @Environment(Library.self) private var library
    @Environment(PreviewPlayer.self) private var player
    @Environment(\.openSettings) private var openSettings
    @SceneStorage("showPool") private var showPool = true
    @AppStorage("poolWidth") private var poolWidth: Double = 360

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 360)
        } detail: {
            // Widths are computed from the space actually available, so the content can never be wider
            // than the window (relying on window minimum sizes let it overflow and clip both edges).
            VStack(spacing: 0) {
                GeometryReader { g in
                    let w = g.size.width
                    let poolFits = showPool && w >= 540
                    let pw: CGFloat = poolFits ? min(max(CGFloat(poolWidth), 240), w - 300) : 0
                    HStack(spacing: 0) {
                        Group {
                            if library.roots.isEmpty {
                                EmptyLibraryView()
                            } else {
                                TrackListView()
                            }
                        }
                        .frame(width: w - pw - (poolFits ? 7 : 0))
                        if poolFits {
                            PoolDivider(width: $poolWidth)
                            PoolView().frame(width: pw)
                        }
                    }
                }
                // Full window width under tracks and pool, so it never gets squashed.
                NowPlayingBar()
            }
            .background(Theme.ground)
            .navigationTitle("")
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { player.auditionOnSelect.toggle() } label: {
                    Label("Audition", systemImage: "headphones")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(GhostButtonStyle(active: player.auditionOnSelect))
                .help("Audition mode: clicking a track (or moving with ↑/↓) plays it. Space plays/pauses.")
            }
            .flatToolbarItem()
            ToolbarItem(placement: .primaryAction) {
                Button { openSettings() } label: { Image(systemName: "gearshape") }
                    .buttonStyle(GhostButtonStyle())
                    .help("Settings")
            }
            .flatToolbarItem()
            ToolbarItem(placement: .primaryAction) {
                Button { showPool.toggle() } label: { Image(systemName: "sidebar.trailing") }
                    .buttonStyle(GhostButtonStyle(active: showPool))
                    .help("Show or hide the pool")
            }
            .flatToolbarItem()
        }
        .toolbarBackground(Theme.bar, for: .windowToolbar)
        .toolbarBackground(.visible, for: .windowToolbar)
        .preferredColorScheme(.dark)
        .tint(Theme.accentBright)
    }
}

/// Draggable divider between the track list and the pool.
struct PoolDivider: View {
    @Binding var width: Double
    @State private var startWidth: Double?

    var body: some View {
        Rectangle()
            .fill(Theme.line)
            .frame(width: 1)
            .padding(.horizontal, 3)          // wider grab area than the visible line
            .background(Theme.ground)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { g in
                        let start = startWidth ?? width
                        if startWidth == nil { startWidth = width }
                        width = min(max(start - g.translation.width, 260), 640)
                    }
                    .onEnded { _ in startWidth = nil }
            )
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @Environment(Library.self) private var library
    @SceneStorage("browseMode") private var mode = BrowseMode.genres
    @FocusState private var searchFocused: Bool

    enum BrowseMode: String, CaseIterable, Identifiable {
        case genres = "Genres", artists = "Artists", albums = "Albums"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .genres: "guitars"
            case .artists: "music.mic"
            case .albums: "square.stack"
            }
        }
    }

    private var items: [String] {
        switch mode {
        case .genres: library.genres
        case .artists: library.artists
        case .albums: library.albums
        }
    }

    private var selected: String? {
        switch mode {
        case .genres: library.selectedGenre
        case .artists: library.selectedArtist
        case .albums: library.selectedAlbum
        }
    }

    private func select(_ v: String?) {
        switch mode {
        case .genres: library.selectedGenre = v
        case .artists: library.selectedArtist = v
        case .albums: library.selectedAlbum = v
        }
    }

    var body: some View {
        @Bindable var library = library
        VStack(spacing: 0) {
            // The one search box: matches title, artist, album, genre and key, and drives the track list.
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.dim)
                TextField("", text: $library.searchText, prompt: Text("Search").foregroundStyle(Theme.dim))
                    .textFieldStyle(.plain)
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.text)
                    .focused($searchFocused)
                    .onExitCommand { library.searchText = "" }
                if !library.searchText.isEmpty {
                    Button { library.searchText = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(IconButtonStyle())
                        .help("Clear search (Esc)")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.ground))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(searchFocused ? Theme.accentBright : Theme.line, lineWidth: 1))
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .background {
                // ⌘F jumps to the search box.
                Button("") { searchFocused = true }.keyboardShortcut("f").opacity(0)
            }

            // Browse tabs
            HStack(spacing: 4) {
                ForEach(BrowseMode.allCases) { m in
                    Button { mode = m } label: { Text(m.rawValue).frame(maxWidth: .infinity) }
                        .buttonStyle(GhostButtonStyle(active: mode == m))
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 6)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    SidebarItem(title: "All \(mode.rawValue)", icon: mode.icon, isSelected: selected == nil) { select(nil) }
                    Text("\(items.count) \(mode.rawValue.lowercased())".uppercased())
                        .font(Theme.font(10, .semibold))
                        .tracking(0.6)
                        .foregroundStyle(Theme.dim)
                        .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4)
                    ForEach(items, id: \.self) { item in
                        SidebarItem(title: item.isEmpty ? "Unknown" : item, isSelected: selected == item) {
                            select(selected == item ? nil : item)
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.automatic)
        }
        .background(Theme.panel)
        .safeAreaInset(edge: .bottom, spacing: 0) { ScanStatus() }
    }
}

struct SidebarItem: View {
    let title: String
    var icon: String? = nil
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 12, weight: .semibold)).frame(width: 16)
                }
                Text(title).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .font(Theme.font(13, .medium))
            .foregroundStyle(isSelected ? .white : Theme.muted)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? Theme.accent : (hovering ? Theme.hover : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct ScanStatus: View {
    @Environment(Library.self) private var library

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if library.isScanning {
                ProgressLine(value: library.scanFraction ?? 0, color: Theme.accentBright, height: 3)
                Text(library.scanStatus).font(Theme.font(11)).foregroundStyle(Theme.dim).lineLimit(1)
            } else {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(library.tracks.count.formatted()) tracks").font(Theme.font(12, .semibold)).foregroundStyle(Theme.text)
                        if let e = library.dbError {
                            Text(e).font(Theme.font(11)).foregroundStyle(.red).lineLimit(2)
                        } else if !library.scanStatus.isEmpty {
                            Text(library.scanStatus).font(Theme.font(11)).foregroundStyle(Theme.dim).lineLimit(2)
                        }
                    }
                    Spacer()
                    Button { library.scan() } label: { Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .semibold)) }
                        .buttonStyle(IconButtonStyle())
                        .help("Rescan the library (⌘R). Only new and changed files are read.")
                        .disabled(library.roots.isEmpty)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

// MARK: - Track list

/// Column widths for the track table, worked out from the available width so it reflows nicely.
struct TrackColumns {
    var artist: CGFloat
    var album: CGFloat     // 0 = hidden
    var key: CGFloat
    var genre: CGFloat     // 0 = hidden
    static let lead: CGFloat = 30        // art / number
    static let actions: CGFloat = 52     // play + add

    init(width w: CGFloat) {
        key = w > 480 ? 52 : 0
        artist = max(80, w * (w > 600 ? 0.22 : 0.3))
        album = w > 760 ? w * 0.2 : 0
        genre = w > 620 ? min(150, w * 0.14) : 0
    }
}

struct TrackListView: View {
    @Environment(Library.self) private var library
    @Environment(PreviewPlayer.self) private var player
    @State private var selection = Set<Int64>()
    @State private var anchor: Int64?        // where a ⇧-click / ⇧-arrow range starts
    @State private var cursor: Int64?        // the row the arrow keys move from
    @FocusState private var listFocused: Bool

    private var heading: String {
        library.selectedAlbum ?? library.selectedArtist ?? library.selectedGenre
            ?? (library.searchText.isEmpty ? "All Tracks" : "“\(library.searchText)”")
    }

    // A LazyVStack, not a List: SwiftUI's macOS List measures every row up front (11 s of CPU for
    // 5,000 rows when the search was cleared). This only builds the rows that are on screen.
    var body: some View {
        let inPool = library.poolIDs
        let rows = library.results
        let showNumber = library.selectedAlbum != nil
        // Dragging a selected row drags the whole selection, in on-screen order.
        let selectionPayload = DragPayload.encode(rows.filter { selection.contains($0.id) }.map(\.id))

        VStack(spacing: 0) {
            header
            GeometryReader { geo in
                let cols = TrackColumns(width: geo.size.width - 24)
                VStack(spacing: 0) {
                    TrackHeaderRow(cols: cols, showNumber: showNumber)
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(rows) { t in
                                    let selected = selection.contains(t.id)
                                    TrackRow(track: t, cols: cols, inPool: inPool.contains(t.id), showNumber: showNumber,
                                             selected: selected) {
                                        library.addToPool([t.id])
                                    }
                                    .onTapGesture { click(t, in: rows) }
                                    .draggable(selected ? selectionPayload : DragPayload.encode([t.id]))
                                    .contextMenu { menu(for: selected ? selection : [t.id]) }
                                    .id(t.id)
                                }
                            }
                            .padding(.bottom, 8)
                        }
                        .focusable()
                        .focusEffectDisabled()
                        .focused($listFocused)
                        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                            move(press.key == .upArrow ? -1 : 1, extend: press.modifiers.contains(.shift), in: rows, proxy: proxy)
                            return .handled
                        }
                        .onKeyPress(.return) {
                            addOrdered(selection)
                            return .handled
                        }
                        .onKeyPress(.space) {
                            guard let t = rows.first(where: { selection.contains($0.id) }) else { return .ignored }
                            player.toggle(t)
                            return .handled
                        }
                        .onChange(of: rows.first?.id) { _, first in
                            // New search or filter: start at the top.
                            if let first { proxy.scrollTo(first, anchor: .top) }
                        }
                    }
                }
                .padding(.horizontal, 12)
            }
            .onChange(of: selection) { _, new in
                guard player.auditionOnSelect, new.count == 1, let id = new.first,
                      let t = library.track(id: id), !player.isCurrent(t) else { return }
                player.play(t)
            }
            .overlay {
                if rows.isEmpty && !library.tracks.isEmpty {
                    ContentUnavailableView.search(text: library.searchText)
                } else if library.tracks.isEmpty {
                    ContentUnavailableView("No tracks yet", systemImage: "music.note",
                                           description: Text(library.isScanning ? "Scanning your library…" : "Press ⌘R to scan your library."))
                }
            }
        }
        .background(Theme.ground)
    }

    /// Finder-style clicks: plain selects one, ⌘ toggles, ⇧ extends a range, double-click adds to the pool.
    private func click(_ t: Track, in rows: [Track]) {
        listFocused = true
        let flags = NSEvent.modifierFlags
        if NSApp.currentEvent?.clickCount == 2 {
            addOrdered(selection.contains(t.id) ? selection : [t.id])
            return
        }
        if flags.contains(.command) {
            if selection.contains(t.id) { selection.remove(t.id) } else { selection.insert(t.id) }
            anchor = t.id
        } else if flags.contains(.shift), let a = anchor,
                  let i = rows.firstIndex(where: { $0.id == a }), let j = rows.firstIndex(where: { $0.id == t.id }) {
            selection = Set(rows[min(i, j)...max(i, j)].map(\.id))
        } else {
            selection = [t.id]
            anchor = t.id
        }
        cursor = t.id
    }

    private func move(_ delta: Int, extend: Bool, in rows: [Track], proxy: ScrollViewProxy) {
        guard !rows.isEmpty else { return }
        let current = cursor.flatMap { c in rows.firstIndex(where: { $0.id == c }) }
        let next = current.map { min(max($0 + delta, 0), rows.count - 1) } ?? (delta > 0 ? 0 : rows.count - 1)
        let id = rows[next].id
        if extend, let a = anchor, let i = rows.firstIndex(where: { $0.id == a }) {
            selection = Set(rows[min(i, next)...max(i, next)].map(\.id))
        } else {
            selection = [id]
            anchor = id
        }
        cursor = id
        proxy.scrollTo(id)
    }

    @ViewBuilder
    private func menu(for ids: Set<Int64>) -> some View {
        Button(ids.count > 1 ? "Add \(ids.count) Tracks to Pool" : "Add to Pool") { addOrdered(ids) }
        if ids.count == 1, let id = ids.first, let t = library.track(id: id) {
            Button(player.isCurrent(t) && player.isPlaying ? "Pause Preview" : "Preview") { player.toggle(t) }
        }
        Divider()
        Button("Show in Finder") {
            let urls = ids.compactMap { library.track(id: $0) }.map { URL(fileURLWithPath: $0.path) }
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    private var header: some View {
        @Bindable var library = library
        return HStack(alignment: .center, spacing: 14) {
            if library.selectedAlbum != nil, let first = library.results.first {
                AlbumArt(track: first, size: 64)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(heading)
                        .font(Theme.font(22, .bold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text(countText).font(Theme.font(12)).foregroundStyle(Theme.dim).lineLimit(1)
                    Spacer(minLength: 8)
                    Menu {
                        Picker("Sort by", selection: $library.sortMode) {
                            ForEach(Library.SortMode.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up.arrow.down")
                            Text(library.sortMode.rawValue)
                        }
                        .font(Theme.font(12, .semibold))
                        .foregroundStyle(Theme.muted)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
                if library.selectedGenre != nil || library.selectedArtist != nil || library.selectedAlbum != nil {
                    HStack(spacing: 6) {
                        if let g = library.selectedGenre { FilterChip(label: g, icon: "guitars") { library.selectedGenre = nil } }
                        if let a = library.selectedArtist { FilterChip(label: a, icon: "music.mic") { library.selectedArtist = nil } }
                        if let a = library.selectedAlbum { FilterChip(label: a, icon: "square.stack") { library.selectedAlbum = nil } }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var countText: String {
        let n = library.totalMatches
        var s = "\(n.formatted()) track\(n == 1 ? "" : "s")"
        if n > Library.displayLimit { s += " · first \(Library.displayLimit.formatted()) shown" }
        return s
    }

    private func addOrdered(_ ids: Set<Int64>) {
        library.addToPool(library.results.filter { ids.contains($0.id) }.map(\.id))
    }
}

struct FilterChip: View {
    let label: String
    let icon: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold))
            Text(label.isEmpty ? "Unknown" : label).lineLimit(1)
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.plain)
                .help("Remove filter")
        }
        .font(Theme.font(12, .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(Capsule().fill(Theme.accent))
    }
}

struct TrackHeaderRow: View {
    let cols: TrackColumns
    let showNumber: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text(showNumber ? "#" : "").frame(width: TrackColumns.lead, alignment: .center)
            Text("Title").frame(maxWidth: .infinity, alignment: .leading)
            Text("Artist").frame(width: cols.artist, alignment: .leading)
            if cols.album > 0 { Text("Album").frame(width: cols.album, alignment: .leading) }
            if cols.key > 0 { Text("Key").frame(width: cols.key, alignment: .leading) }
            if cols.genre > 0 { Text("Genre").frame(width: cols.genre, alignment: .leading) }
            Color.clear.frame(width: TrackColumns.actions)
        }
        .font(Theme.font(11, .semibold))
        .foregroundStyle(Theme.dim)
        .padding(.horizontal, 8)
        .frame(height: 26)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

struct TrackRow: View {
    @Environment(PreviewPlayer.self) private var player
    let track: Track
    let cols: TrackColumns
    let inPool: Bool
    var showNumber = false
    var selected = false
    let add: () -> Void
    @State private var hovering = false

    var body: some View {
        let playing = player.isCurrent(track)
        HStack(spacing: 10) {
            Group {
                if showNumber {
                    Text(track.trackNo > 0 ? "\(track.trackNo)" : "")
                        .font(Theme.mono(12)).foregroundStyle(Theme.dim)
                } else {
                    PlayableArt(track: track, size: 26)
                }
            }
            .frame(width: TrackColumns.lead)

            HStack(spacing: 6) {
                if playing {
                    Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.accentBright)
                }
                Text(track.title).lineLimit(1)
                    .font(Theme.font(13, .semibold))
                    .foregroundStyle(playing ? Theme.accentBright : Theme.text)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(track.artist.isEmpty ? track.browseArtist : track.artist)
                .font(Theme.font(13)).foregroundStyle(Theme.muted).lineLimit(1)
                .frame(width: cols.artist, alignment: .leading)
            if cols.album > 0 {
                Text(track.album).font(Theme.font(12)).foregroundStyle(Theme.dim).lineLimit(1)
                    .frame(width: cols.album, alignment: .leading)
            }
            if cols.key > 0 {
                Text(track.key).font(Theme.font(13, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    .frame(width: cols.key, alignment: .leading)
            }
            if cols.genre > 0 {
                Text(track.genre).font(Theme.font(12)).foregroundStyle(Theme.dim).lineLimit(1)
                    .frame(width: cols.genre, alignment: .leading)
            }

            HStack(spacing: 8) {
                Button { player.toggle(track) } label: {
                    Image(systemName: playing && player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(IconButtonStyle(tint: playing ? Theme.accentBright : Theme.dim))
                .help("Preview (Space)")
                Group {
                    if inPool {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.deckBHi)
                            .help("In the pool")
                    } else {
                        Button(action: add) { Image(systemName: "plus").font(.system(size: 12, weight: .bold)) }
                            .buttonStyle(IconButtonStyle(tint: Theme.accentBright))
                            .opacity(hovering || selected ? 1 : 0)
                            .help("Add to pool")
                    }
                }
                .frame(width: 20, height: 20)
            }
            .frame(width: TrackColumns.actions, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: 34)
        .background(selected ? Theme.selectedRow : (hovering ? Theme.hover : .clear))
        .overlay(alignment: .leading) {
            if selected { Rectangle().fill(Theme.accentBright).frame(width: 3) }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rowLine).frame(height: 1) }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

/// Placeholder artwork: a soft gradient whose colour is derived from the album, so albums are easy to tell apart.
struct AlbumTile: View {
    let seed: String
    var size: CGFloat = 34

    var body: some View {
        var h: UInt64 = 5381
        for b in seed.utf8 { h = (h &* 33) &+ UInt64(b) }
        let hue = Double(h % 360) / 360
        return RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
            .fill(LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.85),
                                          Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 0.55)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(Image(systemName: "music.note").font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85)))
            .frame(width: size, height: size)
    }
}

// MARK: - Empty state

struct EmptyLibraryView: View {
    @Environment(Library.self) private var library

    var body: some View {
        ContentUnavailableView {
            Label("Add your music folder", systemImage: "music.note.house")
        } description: {
            Text("Mount the NAS share in Finder first (for example smb://your-nas/music), then choose the folder that holds your library.")
        } actions: {
            Button("Choose Folder…") {
                if let path = chooseFolder() {
                    library.roots.append(path)
                    library.scan()
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }
}

@MainActor
func chooseFolder(prompt: String = "Choose") -> String? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.prompt = prompt
    if FileManager.default.fileExists(atPath: "/Volumes") {
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
    }
    return panel.runModal() == .OK ? panel.url?.path : nil
}

extension ToolbarContent {
    /// No Liquid Glass capsule behind our own flat, skin-styled buttons (macOS 26+).
    @ToolbarContentBuilder
    func flatToolbarItem() -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            self.sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}
