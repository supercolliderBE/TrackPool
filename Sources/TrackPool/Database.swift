import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

enum DBError: Error, LocalizedError {
    case sqlite(String)
    var errorDescription: String? { if case .sqlite(let m) = self { return "SQLite: \(m)" }; return nil }
}

/// Minimal SQLite store for the track index. Lives in ~/Library/Application Support/TrackPool/library.sqlite.
/// All access goes through one serial queue so it is safe to call from any thread.
final class Database: @unchecked Sendable {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "TrackPool.db")

    static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TrackPool", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("library.sqlite")
    }

    init(url: URL = Database.defaultURL()) throws {
        guard sqlite3_open(url.path, &db) == SQLITE_OK else {
            throw DBError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        try exec("PRAGMA journal_mode=WAL;")
        try exec("PRAGMA synchronous=NORMAL;")
        try exec("""
        CREATE TABLE IF NOT EXISTS tracks (
            id INTEGER PRIMARY KEY,
            path TEXT UNIQUE NOT NULL,
            title TEXT, artist TEXT, album_artist TEXT, album TEXT, genre TEXT, year TEXT,
            track_no INTEGER, disc_no INTEGER, duration REAL, bitrate INTEGER,
            size INTEGER, mtime REAL, musical_key TEXT
        );
        """)
        try migrate()
    }

    deinit { sqlite3_close(db) }

    /// Adds columns introduced after the first release. When a tag column is added, every row's mtime is
    /// zeroed so the next scan re-reads tags for all files (rescans otherwise skip unchanged files).
    private func migrate() throws {
        var cols = Set<String>()
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(tracks)", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW { cols.insert(Self.text(stmt, 1)) }
        }
        sqlite3_finalize(stmt)
        if !cols.contains("musical_key") {
            try exec("ALTER TABLE tracks ADD COLUMN musical_key TEXT;")
            try exec("UPDATE tracks SET mtime = 0;")
        }
    }

    private func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(err)
            throw DBError.sqlite(msg)
        }
    }

    private static func text(_ stmt: OpaquePointer?, _ i: Int32) -> String {
        guard let c = sqlite3_column_text(stmt, i) else { return "" }
        return String(cString: c)
    }

    /// Loads every track (fast: ~100k rows in well under a second).
    func allTracks() -> [Track] {
        queue.sync {
            var out: [Track] = []
            var stmt: OpaquePointer?
            let sql = "SELECT id,path,title,artist,album_artist,album,genre,year,track_no,disc_no,duration,bitrate,size,mtime,musical_key FROM tracks"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                var t = Track(
                    id: sqlite3_column_int64(stmt, 0),
                    path: Self.text(stmt, 1),
                    title: Self.text(stmt, 2),
                    artist: Self.text(stmt, 3),
                    albumArtist: Self.text(stmt, 4),
                    album: Self.text(stmt, 5),
                    genre: Self.text(stmt, 6),
                    year: Self.text(stmt, 7),
                    trackNo: Int(sqlite3_column_int(stmt, 8)),
                    discNo: Int(sqlite3_column_int(stmt, 9)),
                    duration: sqlite3_column_double(stmt, 10),
                    bitrate: Int(sqlite3_column_int(stmt, 11)),
                    size: sqlite3_column_int64(stmt, 12),
                    mtime: sqlite3_column_double(stmt, 13),
                    key: Self.text(stmt, 14)
                )
                t.buildSearchKey()
                out.append(t)
            }
            return out
        }
    }

    /// path -> (size, mtime) for change detection during rescans.
    func fileStamps() -> [String: (Int64, Double)] {
        queue.sync {
            var out: [String: (Int64, Double)] = [:]
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT path,size,mtime FROM tracks", -1, &stmt, nil) == SQLITE_OK else { return [:] }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                out[Self.text(stmt, 0)] = (sqlite3_column_int64(stmt, 1), sqlite3_column_double(stmt, 2))
            }
            return out
        }
    }

    /// Insert or update a batch of tracks in one transaction.
    func upsert(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        queue.sync {
            try? exec("BEGIN;")
            var stmt: OpaquePointer?
            let sql = """
            INSERT INTO tracks (path,title,artist,album_artist,album,genre,year,track_no,disc_no,duration,bitrate,size,mtime,musical_key)
            VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(path) DO UPDATE SET
              title=excluded.title, artist=excluded.artist, album_artist=excluded.album_artist,
              album=excluded.album, genre=excluded.genre, year=excluded.year,
              track_no=excluded.track_no, disc_no=excluded.disc_no, duration=excluded.duration,
              bitrate=excluded.bitrate, size=excluded.size, mtime=excluded.mtime, musical_key=excluded.musical_key;
            """
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                for t in tracks {
                    sqlite3_reset(stmt)
                    let texts = [t.path, t.title, t.artist, t.albumArtist, t.album, t.genre, t.year]
                    for (i, s) in texts.enumerated() {
                        sqlite3_bind_text(stmt, Int32(i + 1), s, -1, SQLITE_TRANSIENT)
                    }
                    sqlite3_bind_int(stmt, 8, Int32(t.trackNo))
                    sqlite3_bind_int(stmt, 9, Int32(t.discNo))
                    sqlite3_bind_double(stmt, 10, t.duration)
                    sqlite3_bind_int(stmt, 11, Int32(t.bitrate))
                    sqlite3_bind_int64(stmt, 12, t.size)
                    sqlite3_bind_double(stmt, 13, t.mtime)
                    sqlite3_bind_text(stmt, 14, t.key, -1, SQLITE_TRANSIENT)
                    sqlite3_step(stmt)
                }
            }
            sqlite3_finalize(stmt)
            try? exec("COMMIT;")
        }
    }

    func delete(paths: [String]) {
        guard !paths.isEmpty else { return }
        queue.sync {
            try? exec("BEGIN;")
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM tracks WHERE path=?", -1, &stmt, nil) == SQLITE_OK {
                for p in paths {
                    sqlite3_reset(stmt)
                    sqlite3_bind_text(stmt, 1, p, -1, SQLITE_TRANSIENT)
                    sqlite3_step(stmt)
                }
            }
            sqlite3_finalize(stmt)
            try? exec("COMMIT;")
        }
    }

    func deleteAll() {
        queue.sync { try? exec("DELETE FROM tracks;") }
    }
}
