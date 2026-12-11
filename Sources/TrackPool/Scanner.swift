import Foundation

struct ScanProgress: Sendable {
    var phase: String
    var done: Int
    var total: Int
}

/// Walks the library folders, reads tags with ffprobe for new/changed files, and updates the database.
/// Unchanged files (same size + modification date) are skipped, so rescans are quick.
struct Scanner: Sendable {
    static let audioExtensions: Set<String> = ["flac", "mp3", "m4a", "aac", "alac", "wav", "aiff", "aif", "ogg", "opus", "wma", "ape", "wv", "dsf"]

    let db: Database
    let roots: [String]
    var concurrency = 16  // ffprobe over SMB is latency-bound, not CPU-bound

    func scan(fullRescan: Bool, progress: @escaping @Sendable (ScanProgress) -> Void) async -> (added: Int, removed: Int) {
        progress(ScanProgress(phase: "Listing files…", done: 0, total: 0))
        if fullRescan { db.deleteAll() }

        // 1. List every audio file under the roots.
        var found: [String: (Int64, Double)] = [:]
        for root in roots {
            let rootURL = URL(fileURLWithPath: root, isDirectory: true)
            let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
            guard let en = FileManager.default.enumerator(at: rootURL, includingPropertiesForKeys: keys,
                                                           options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            var n = 0
            while let url = en.nextObject() as? URL {
                guard Self.audioExtensions.contains(url.pathExtension.lowercased()) else { continue }
                guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
                found[url.path] = (Int64(v.fileSize ?? 0), v.contentModificationDate?.timeIntervalSince1970 ?? 0)
                n += 1
                if n % 500 == 0 { progress(ScanProgress(phase: "Listing files… \(found.count)", done: 0, total: 0)) }
            }
        }

        // 2. Work out what changed.
        let known = db.fileStamps()
        let removed = known.keys.filter { found[$0] == nil }
        db.delete(paths: Array(removed))
        let todo = found.filter { path, stamp in
            guard let k = known[path] else { return true }
            return k.0 != stamp.0 || abs(k.1 - stamp.1) > 1
        }.map { ($0.key, $0.value) }

        // 3. Read tags in parallel, saving in batches.
        let total = todo.count
        var done = 0
        var batch: [Track] = []
        let ffprobe = Tools.ffprobe
        progress(ScanProgress(phase: "Reading tags", done: 0, total: total))

        await withTaskGroup(of: Track.self) { group in
            var next = 0
            while next < min(concurrency, todo.count) {
                let (path, stamp) = todo[next]
                group.addTask { await Scanner.readTrack(path: path, size: stamp.0, mtime: stamp.1, ffprobe: ffprobe) }
                next += 1
            }
            while let t = await group.next() {
                batch.append(t)
                done += 1
                if batch.count >= 200 {
                    db.upsert(batch); batch.removeAll(keepingCapacity: true)
                    progress(ScanProgress(phase: "Reading tags", done: done, total: total))
                }
                if next < todo.count {
                    let (path, stamp) = todo[next]
                    group.addTask { await Scanner.readTrack(path: path, size: stamp.0, mtime: stamp.1, ffprobe: ffprobe) }
                    next += 1
                }
            }
        }
        db.upsert(batch)
        progress(ScanProgress(phase: "Done", done: total, total: total))
        return (total, removed.count)
    }

    static func readTrack(path: String, size: Int64, mtime: Double, ffprobe: String?) async -> Track {
        var t = Track(id: 0, path: path, title: "", artist: "", albumArtist: "", album: "", genre: "", year: "",
                      trackNo: 0, discNo: 0, duration: 0, bitrate: 0, size: size, mtime: mtime)

        if let ffprobe,
           let r = try? await Tools.run(ffprobe, ["-v", "quiet", "-probesize", "65536", "-analyzeduration", "0",
                                            "-print_format", "json", "-show_format", path]),
           r.status == 0,
           let json = try? JSONSerialization.jsonObject(with: r.stdout) as? [String: Any],
           let format = json["format"] as? [String: Any] {
            var tags: [String: String] = [:]
            if let raw = format["tags"] as? [String: Any] {
                for (k, v) in raw { tags[k.lowercased()] = "\(v)".trimmingCharacters(in: .whitespacesAndNewlines) }
            }
            t.title = tags["title"] ?? ""
            t.artist = tags["artist"] ?? ""
            t.albumArtist = tags["album_artist"] ?? tags["albumartist"] ?? tags["album artist"] ?? ""
            t.album = tags["album"] ?? ""
            t.genre = tags["genre"] ?? ""
            t.year = String((tags["date"] ?? tags["year"] ?? tags["originaldate"] ?? "").prefix(4))
            t.trackNo = leadingInt(tags["track"] ?? tags["tracknumber"])
            t.discNo = leadingInt(tags["disc"] ?? tags["discnumber"])
            t.key = tags["initialkey"] ?? tags["tkey"] ?? tags["key"] ?? ""
            t.duration = Double(format["duration"] as? String ?? "") ?? 0
            t.bitrate = (Int(format["bit_rate"] as? String ?? "") ?? 0) / 1000
        }

        // Fall back to the folder layout (Artist/Album/NN Title.ext) for anything untagged.
        let url = URL(fileURLWithPath: path)
        if t.title.isEmpty {
            var name = url.deletingPathExtension().lastPathComponent
            if let r = name.range(of: #"^\d{1,3}[\s.\-_]+"#, options: .regularExpression) {
                if t.trackNo == 0 { t.trackNo = leadingInt(String(name[r])) }
                name.removeSubrange(r)
            }
            t.title = name
        }
        if t.album.isEmpty { t.album = url.deletingLastPathComponent().lastPathComponent }
        if t.artist.isEmpty && t.albumArtist.isEmpty {
            t.artist = url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
        }
        return t
    }

    private static func leadingInt(_ s: String?) -> Int {
        guard let s else { return 0 }
        return Int(s.prefix { $0.isNumber }) ?? 0
    }
}
