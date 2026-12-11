import Foundation

/// One audio file in the library index.
struct Track: Identifiable, Hashable, Sendable {
    var id: Int64
    var path: String
    var title: String
    var artist: String
    var albumArtist: String
    var album: String
    var genre: String
    var year: String
    var trackNo: Int
    var discNo: Int
    var duration: Double
    var bitrate: Int      // kbps, 0 if unknown
    var size: Int64
    var mtime: Double
    var key: String = ""  // musical key from tags (INITIALKEY / TKEY), e.g. "Am" or "8A"

    /// Lower-cased, accent-folded text used for instant search.
    var searchKey: String = ""
    var sortArtist = "", sortAlbum = "", sortTitle = ""

    var fileExtension: String { (path as NSString).pathExtension.lowercased() }
    /// MP3s are already at or below the 320 kbps target, so they're copied as-is; everything else is encoded.
    var needsConversion: Bool { fileExtension != "mp3" }
    var fileName: String { (path as NSString).lastPathComponent }

    /// Artist used for grouping in the browser (album artist wins when present).
    var browseArtist: String { albumArtist.isEmpty ? artist : albumArtist }

    var durationText: String {
        guard duration > 0 else { return "" }
        let s = Int(duration.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    var formatText: String {
        let ext = fileExtension.uppercased()
        return bitrate > 0 && ext == "MP3" ? "MP3 \(bitrate)" : ext
    }

    mutating func buildSearchKey() {
        searchKey = Track.fold([title, artist, albumArtist, album, genre, year, key, fileName].joined(separator: " "))
        sortArtist = Track.fold(browseArtist); sortAlbum = Track.fold(album); sortTitle = Track.fold(title)
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}

/// Where an export goes. Either a local/mounted folder or an rsync-over-SSH target like `pi@dvs.local:/home/pi/Music`.
struct Destination: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var target: String

    var isRemote: Bool {
        // user@host:/path or host:/path, but not a plain absolute local path
        !target.hasPrefix("/") && !target.hasPrefix("~") && target.contains(":")
    }
}

enum Defaults {
    static let roots = "libraryRoots"
    static let destinations = "destinations"
    static let pool = "poolPaths"
    static let lastDestination = "lastDestination"
    static let folderLayout = "folderLayout"
}
