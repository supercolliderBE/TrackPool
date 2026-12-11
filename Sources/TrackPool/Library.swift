import Foundation
import Observation

/// App state: the in-memory index, search/browse filters, the holding pool and settings.
@MainActor
@Observable
final class Library {
    // Index
    private(set) var tracks: [Track] = []
    private var byID: [Int64: Track] = [:]
    private var byPath: [String: Track] = [:]
    let db: Database?
    var dbError: String?

    // Filters
    var searchText = "" { didSet { refilter() } }
    var selectedGenre: String? { didSet { if selectedGenre != oldValue { selectedArtist = nil; selectedAlbum = nil }; refilter() } }
    var selectedArtist: String? { didSet { if selectedArtist != oldValue { selectedAlbum = nil }; refilter() } }
    var selectedAlbum: String? { didSet { refilter() } }
    var sortMode: SortMode = .artist { didSet { if sortMode != oldValue { refilter() } } }

    enum SortMode: String, CaseIterable, Identifiable, Sendable {
        case artist = "Artist", title = "Title", album = "Album", recent = "Recently Added"
        var id: String { rawValue }
    }

    // Filter results
    private(set) var results: [Track] = []
    private(set) var totalMatches = 0
    private(set) var genres: [String] = []
    private(set) var artists: [String] = []
    private(set) var albums: [String] = []
    nonisolated static let displayLimit = 5000
    private var filterGeneration = 0

    // Holding pool
    private(set) var pool: [Track] = []
    var poolIDs: Set<Int64> { Set(pool.map(\.id)) }

    // Settings
    var roots: [String] { didSet { UserDefaults.standard.set(roots, forKey: Defaults.roots) } }
    var destinations: [Destination] { didSet { saveDestinations() } }

    // Scan state
    private(set) var isScanning = false
    private(set) var scanStatus = ""
    private(set) var scanFraction: Double? = nil

    init() {
        let ud = UserDefaults.standard
        roots = ud.stringArray(forKey: Defaults.roots) ?? []
        if let data = ud.data(forKey: Defaults.destinations),
           let d = try? JSONDecoder().decode([Destination].self, from: data) {
            destinations = d
        } else {
            destinations = []
        }
        do { db = try Database() } catch { db = nil; dbError = error.localizedDescription }
        reloadFromDB()
        let saved = ud.stringArray(forKey: Defaults.pool) ?? []
        pool = saved.compactMap { byPath[$0] }
    }

    /// The export destination. The UI treats this as a single folder (or SSH target).
    var destination: Destination? { destinations.first }

    func setDestination(_ target: String) {
        let name = target.contains(":") && !target.hasPrefix("/") ? target : (target as NSString).lastPathComponent
        destinations = [Destination(name: name, target: target)]
    }

    func clearDestination() { destinations = [] }

    private func saveDestinations() {
        if let data = try? JSONEncoder().encode(destinations) {
            UserDefaults.standard.set(data, forKey: Defaults.destinations)
        }
    }

    func reloadFromDB() {
        guard let db else { return }
        tracks = db.allTracks()
        byID = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        byPath = Dictionary(tracks.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        // keep pool entries pointing at fresh rows; drop ones that vanished
        pool = pool.compactMap { byPath[$0.path] }
        refilter()
    }

    func track(id: Int64) -> Track? { byID[id] }

    // MARK: - Search & browse

    func clearBrowse() {
        selectedGenre = nil; selectedArtist = nil; selectedAlbum = nil
    }

    private func refilter() {
        filterGeneration += 1
        let gen = filterGeneration
        let all = tracks
        let query = searchText
        let genre = selectedGenre, artist = selectedArtist, album = selectedAlbum, sort = sortMode

        Task.detached(priority: .userInitiated) {
            let r = Library.computeFilter(all: all, query: query, genre: genre, artist: artist, album: album, sort: sort)
            await MainActor.run {
                guard gen == self.filterGeneration else { return }
                self.results = r.results
                self.totalMatches = r.total
                self.genres = r.genres
                self.artists = r.artists
                self.albums = r.albums
            }
        }
    }

    struct FilterResult: Sendable {
        var results: [Track]; var total: Int
        var genres: [String]; var artists: [String]; var albums: [String]
    }

    nonisolated static func computeFilter(all: [Track], query: String, genre: String?, artist: String?, album: String?,
                                          sort: SortMode = .artist) -> FilterResult {
        // Every word in the query must appear somewhere in the track's text.
        let words = Track.fold(query).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let matched = words.isEmpty ? all : all.filter { t in words.allSatisfy { t.searchKey.contains($0) } }

        var genreSet = Set<String>(), artistSet = Set<String>(), albumSet = Set<String>()
        var out: [Track] = []
        for t in matched {
            if !t.genre.isEmpty { genreSet.insert(t.genre) }
            if let genre, t.genre != genre { continue }
            artistSet.insert(t.browseArtist)
            if let artist, t.browseArtist != artist { continue }
            albumSet.insert(t.album)
            if let album, t.album != album { continue }
            out.append(t)
        }
        switch sort {
        case .artist: out.sort { ($0.sortArtist, $0.sortAlbum, $0.discNo, $0.trackNo, $0.sortTitle)
                                 < ($1.sortArtist, $1.sortAlbum, $1.discNo, $1.trackNo, $1.sortTitle) }
        case .album:  out.sort { ($0.sortAlbum, $0.discNo, $0.trackNo, $0.sortTitle)
                                 < ($1.sortAlbum, $1.discNo, $1.trackNo, $1.sortTitle) }
        case .title:  out.sort { ($0.sortTitle, $0.sortArtist) < ($1.sortTitle, $1.sortArtist) }
        case .recent: out.sort { ($0.mtime, $1.sortArtist, $1.sortAlbum, $1.trackNo) > ($1.mtime, $0.sortArtist, $0.sortAlbum, $0.trackNo) }
        }
        let sortFn: (String, String) -> Bool = { $0.localizedStandardCompare($1) == .orderedAscending }
        let total = out.count
        if out.count > displayLimit { out = Array(out.prefix(displayLimit)) }
        return FilterResult(results: out, total: total,
                            genres: genreSet.sorted(by: sortFn),
                            artists: artistSet.sorted(by: sortFn),
                            albums: albumSet.sorted(by: sortFn))
    }

    // MARK: - Pool

    func addToPool(_ ids: [Int64]) {
        var have = poolIDs
        for id in ids {
            guard let t = byID[id], !have.contains(id) else { continue }
            pool.append(t); have.insert(id)
        }
        savePool()
    }

    func addToPool(tracks list: [Track]) { addToPool(list.map(\.id)) }

    func removeFromPool(_ ids: Set<Int64>) {
        pool.removeAll { ids.contains($0.id) }
        savePool()
    }

    func movePool(from: IndexSet, to: Int) {
        pool.move(fromOffsets: from, toOffset: to)
        savePool()
    }

    func clearPool() { pool.removeAll(); savePool() }

    private func savePool() {
        UserDefaults.standard.set(pool.map(\.path), forKey: Defaults.pool)
    }

    var poolDuration: String {
        let s = Int(pool.reduce(0) { $0 + $1.duration })
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: - Scanning

    func scan(full: Bool = false) {
        guard let db, !isScanning else { return }
        let missing = roots.filter { !FileManager.default.fileExists(atPath: $0) }
        if !missing.isEmpty {
            scanStatus = "Can't reach \(missing.joined(separator: ", ")). Is the NAS mounted?"
            return
        }
        // Without ffprobe every file would be indexed from folder names only, and since rescans skip
        // unchanged files, those rows would never be fixed after installing ffmpeg.
        guard Tools.ffprobe != nil else {
            scanStatus = "ffprobe not found. Run `brew install ffmpeg`, then rescan."
            return
        }
        isScanning = true
        scanFraction = nil
        let scanner = Scanner(db: db, roots: roots)
        Task {
            let result = await scanner.scan(fullRescan: full) { p in
                Task { @MainActor in
                    self.scanStatus = p.total > 0 ? "\(p.phase) \(p.done) / \(p.total)" : p.phase
                    self.scanFraction = p.total > 0 ? Double(p.done) / Double(p.total) : nil
                }
            }
            self.reloadFromDB()
            self.isScanning = false
            self.scanFraction = nil
            self.scanStatus = "Indexed \(self.tracks.count) tracks · \(result.added) updated, \(result.removed) removed"
        }
    }
}
