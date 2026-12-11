import SwiftUI
import AppKit
import CryptoKit

/// Embedded cover art, one image per album.
/// Extracted with ffmpeg from the first track of the album that's asked for, scaled to 256 px and cached
/// as JPEG in ~/Library/Caches/TrackPool/Artwork, so each album is read from the NAS only once.
/// Albums without art get an empty marker file so they aren't retried on every scroll.
actor ArtworkCache {
    static let shared = ArtworkCache()

    private let dir: URL
    // NSCache is thread-safe, so it can be read outside the actor for synchronous lookups.
    private nonisolated(unsafe) let memory = NSCache<NSString, NSImage>()
    private var inFlight: [String: Task<NSImage?, Never>] = [:]
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let maxConcurrent = 6

    init() {
        dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TrackPool/Artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        memory.countLimit = 600
    }

    nonisolated static func key(for t: Track) -> String {
        let raw = Track.fold(t.browseArtist) + "\u{0}" + Track.fold(t.album)
        return SHA256.hash(data: Data(raw.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// Memory-only lookup, for drawing a row without a flash of the placeholder.
    nonisolated func cached(_ key: String) -> NSImage? { memory.object(forKey: key as NSString) }

    func image(for t: Track) async -> NSImage? {
        let key = Self.key(for: t)
        if let img = memory.object(forKey: key as NSString) { return img }
        if let task = inFlight[key] { return await task.value }

        let file = dir.appendingPathComponent(key + ".jpg")
        let task = Task<NSImage?, Never> {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: file.path) {
                // Empty file = we looked before and the album has no art.
                if (attrs[.size] as? Int ?? 0) == 0 { return nil }
                return NSImage(contentsOf: file)
            }
            await acquire()
            let img = await Self.extract(from: t.path, to: file)
            release()
            return img
        }
        inFlight[key] = task
        let img = await task.value
        inFlight[key] = nil
        if let img { memory.setObject(img, forKey: key as NSString) }
        return img
    }

    private func acquire() async {
        if running < maxConcurrent { running += 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty { running -= 1 } else { waiters.removeFirst().resume() }
    }

    private static let ioQueue = DispatchQueue(label: "TrackPool.artwork", qos: .utility, attributes: .concurrent)

    /// Blocking SMB reads run on a dispatch queue, not the Swift concurrency pool.
    private static func extract(from path: String, to file: URL) async -> NSImage? {
        await withCheckedContinuation { cont in
            ioQueue.async { cont.resume(returning: extractSync(from: path, to: file)) }
        }
    }

    private static func extractSync(from path: String, to file: URL) -> NSImage? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return nil }   // NAS gone: don't cache "no art"
        let data = EmbeddedArt.read(path: path) ?? EmbeddedArt.folderImage(near: path)
        guard let data, let jpeg = EmbeddedArt.thumbnailJPEG(data, maxPixels: 256),
              let img = NSImage(data: jpeg) else {
            fm.createFile(atPath: file.path, contents: nil)       // remember "no art"
            return nil
        }
        try? jpeg.write(to: file, options: .atomic)
        return img
    }
}

/// Album cover for a track, with the generated gradient tile as placeholder.
struct AlbumArt: View {
    let track: Track
    var size: CGFloat = 34

    @State private var image: NSImage?
    @State private var loadedKey = ""

    var body: some View {
        let key = ArtworkCache.key(for: track)
        let shown = loadedKey == key ? image : ArtworkCache.shared.cached(key)
        Group {
            if let shown {
                Image(nsImage: shown).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            } else {
                AlbumTile(seed: track.browseArtist + "\u{0}" + track.album, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: max(4, size * 0.14), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: max(4, size * 0.14), style: .continuous)
            .strokeBorder(.black.opacity(0.08), lineWidth: 0.5))
        .task(id: key) {
            if let img = ArtworkCache.shared.cached(key) { image = img; loadedKey = key; return }
            // Short delay so rows that fly past while scrolling don't each start an ffmpeg.
            try? await Task.sleep(for: .milliseconds(120))
            if Task.isCancelled { return }
            let img = await ArtworkCache.shared.image(for: track)
            if !Task.isCancelled { image = img; loadedKey = key }
        }
    }
}
