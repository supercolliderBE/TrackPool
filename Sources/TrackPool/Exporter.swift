import Foundation
import Observation

/// Converts non-MP3 tracks to MP3 320 (MP3s are copied untouched) in a local staging folder, then syncs it to the destination with rsync.
@MainActor
@Observable
final class ExportJob {
    private(set) var isRunning = false
    private(set) var finished = false
    private(set) var failed = false
    private(set) var phase = ""
    private(set) var done = 0
    private(set) var total = 0
    private(set) var log: [String] = []
    private(set) var errors: [String] = []
    private var cancelled = false

    var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }

    func cancel() { cancelled = true; append("Cancelling after the current files…") }

    private func append(_ s: String) {
        log.append(s)
        if log.count > 500 { log.removeFirst(log.count - 500) }
    }

    func start(tracks: [Track], destination: Destination, concurrency: Int = 4) {
        guard !isRunning else { return }
        guard let rsync = Tools.rsync else {
            failed = true; finished = true
            errors.append("rsync not found.")
            return
        }
        isRunning = true; finished = false; failed = false; cancelled = false
        log = []; errors = []; done = 0; total = tracks.count
        phase = "Converting"

        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let staging = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TrackPool/Export-\(stamp)", isDirectory: true)

        // Work out unique output paths up front.
        var used = Set<String>()
        let jobs: [(Track, URL)] = tracks.map { t in
            var rel = Self.fileName(for: t)
            var n = 2
            while used.contains(rel.lowercased()) {
                rel = (rel as NSString).deletingPathExtension + " (\(n)).mp3"; n += 1
            }
            used.insert(rel.lowercased())
            return (t, staging.appendingPathComponent(rel))
        }

        Task {
            // 1. Convert / copy into staging, a few at a time.
            await withTaskGroup(of: (Track, String?).self) { group in
                var next = 0
                while next < min(concurrency, jobs.count) {
                    let (t, out) = jobs[next]; next += 1
                    group.addTask {
                        let err = await ExportJob.process(track: t, to: out)
                        return (t, err)
                    }
                }
                while let res = await group.next() {
                    let (t, err) = res
                    self.done += 1
                    if let err {
                        self.errors.append("\(t.browseArtist) – \(t.title): \(err)")
                        self.append("✗ \(t.title)")
                    } else {
                        self.append("✓ \(t.browseArtist) – \(t.title)")
                    }
                    if next < jobs.count && !self.cancelled {
                        let (nt, nout) = jobs[next]; next += 1
                        group.addTask {
                            let err = await ExportJob.process(track: nt, to: nout)
                            return (nt, err)
                        }
                    }
                }
            }

            if self.cancelled {
                self.finish(failed: true, phase: "Cancelled")
                try? FileManager.default.removeItem(at: staging)
                return
            }

            // 2. Sync staging -> destination.
            self.phase = "Copying to \(destination.name)"
            self.append("→ \(destination.target)")
            var args = ["-rtv", staging.path + "/"]
            var target = (destination.target as NSString).expandingTildeInPath
            if destination.isRemote {
                args.insert(contentsOf: ["-e", "ssh -o BatchMode=yes -o ConnectTimeout=10"], at: 0)
            } else {
                try? FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: true)
            }
            if !target.hasSuffix("/") { target += "/" }
            args.append(target)

            do {
                let r = try await Tools.run(rsync, args) { line in
                    Task { @MainActor in self.append(line) }
                }
                if r.status != 0 {
                    self.errors.append("rsync failed (exit \(r.status)): \(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
                    self.append("Converted files were left in \(staging.path)")
                    self.finish(failed: true, phase: "Copy failed")
                    return
                }
            } catch {
                self.errors.append("Couldn't run rsync: \(error.localizedDescription)")
                self.finish(failed: true, phase: "Copy failed")
                return
            }

            try? FileManager.default.removeItem(at: staging)
            let ok = self.total - self.errors.count
            self.finish(failed: !self.errors.isEmpty,
                        phase: "Done: \(ok) of \(self.total) tracks sent to \(destination.name)")
        }
    }

    private func finish(failed: Bool, phase: String) {
        self.failed = failed
        self.phase = phase
        self.isRunning = false
        self.finished = true
    }

    // MARK: - Per-file work (runs off the main actor)

    /// Returns nil on success, or an error message.
    nonisolated static func process(track t: Track, to out: URL) async -> String? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: t.path) else { return "source file not found (is the NAS mounted?)" }
        do {
            try fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch { return error.localizedDescription }

        if !t.needsConversion {
            // Already MP3 (320 kbps or lower): copy as-is. Re-encoding can't add quality.
            do { try fm.copyItem(at: URL(fileURLWithPath: t.path), to: out) }
            catch { return error.localizedDescription }
        } else {
            let src = URL(fileURLWithPath: t.path)
            let tags = await TagReader.read(path: t.path)
            let art = EmbeddedArt.read(path: t.path) ?? EmbeddedArt.folderImage(near: t.path)
            // Pull the source over in one sequential read first: AVAudioFile's many small reads are
            // much slower over SMB than a plain copy.
            let local = out.deletingLastPathComponent()
                .appendingPathComponent(".source-\(UUID().uuidString).\(src.pathExtension)")
            defer { try? fm.removeItem(at: local) }
            do {
                try fm.copyItem(at: src, to: local)
                try MP3Encoder.encode(source: local, to: out, id3: ID3Writer.tag(from: tags, art: art))
            } catch {
                try? fm.removeItem(at: out)
                // Formats macOS can't decode (Ogg, Opus, WMA…): use ffmpeg if it happens to be installed.
                guard let ffmpeg = Tools.ffmpeg else {
                    return "can't convert \(t.fileExtension.uppercased()): \(error.localizedDescription)"
                }
                let args = ["-hide_banner", "-nostdin", "-y", "-loglevel", "error", "-i", t.path, "-map", "0:a:0",
                            "-c:a", "libmp3lame", "-b:a", "320k", "-map_metadata", "0", "-id3v2_version", "3", out.path]
                guard let r = try? await Tools.run(ffmpeg, args), r.status == 0 else {
                    try? fm.removeItem(at: out)
                    return "conversion failed: \(error.localizedDescription)"
                }
            }
        }
        // Give the output the source's date so re-exports to the same place are skipped by rsync.
        // (Read from the file itself: the index's copy can be 0 for rows waiting on a rescan.)
        if let date = (try? fm.attributesOfItem(atPath: t.path))?[.modificationDate] as? Date {
            try? fm.setAttributes([.modificationDate: date], ofItemAtPath: out.path)
        }
        return nil
    }

    /// Files go straight into the destination folder under their original name, as .mp3
    /// ("01 - Title.flac" -> "01 - Title.mp3"). Tags and cover art are carried over by ID3Writer.
    nonisolated static func fileName(for t: Track) -> String {
        clean((t.fileName as NSString).deletingPathExtension) + ".mp3"
    }

    /// Makes a string safe as a file/folder name on macOS, Linux (Pi) and SMB shares.
    nonisolated static func clean(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        var r = s.components(separatedBy: bad).joined(separator: "_")
        r = r.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        if r.count > 120 { r = String(r.prefix(120)) }
        return r.isEmpty ? "_" : r
    }
}
