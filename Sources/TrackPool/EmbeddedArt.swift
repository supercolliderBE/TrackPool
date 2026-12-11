import Foundation
import ImageIO
import UniformTypeIdentifiers
import AVFoundation

/// Reads cover art straight from the start of the file: the FLAC PICTURE block or the ID3v2 APIC frame.
/// Only the metadata header is read, which is what makes this fast over SMB (ffmpeg read far more).
enum EmbeddedArt {
    static func read(path: String) -> Data? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        guard let magic = try? fh.read(upToCount: 10), magic.count >= 4 else { return nil }
        if magic.starts(with: Array("fLaC".utf8)) {
            try? fh.seek(toOffset: 4)
            return flacPicture(fh)
        }
        if magic.starts(with: Array("ID3".utf8)), magic.count == 10 {
            return id3Picture(fh, header: [UInt8](magic))
        }
        // Other containers (m4a etc.): let AVFoundation find it.
        return avPicture(path: path)
    }

    /// cover.jpg / folder.jpg / front.jpg, else any image in the album folder.
    static func folderImage(near path: String) -> Data? {
        let dir = (path as NSString).deletingLastPathComponent
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return nil }
        let images = names.filter { ["jpg", "jpeg", "png"].contains(($0 as NSString).pathExtension.lowercased()) && !$0.hasPrefix(".") }
        let preferred = ["cover", "folder", "front", "album"]
        let pick = images.first { preferred.contains((($0 as NSString).deletingPathExtension).lowercased()) } ?? images.sorted().first
        return pick.flatMap { FileManager.default.contents(atPath: (dir as NSString).appendingPathComponent($0)) }
    }

    /// Downscales to a JPEG thumbnail (aspect-filled square is done by the view).
    static func thumbnailJPEG(_ data: Data, maxPixels: Int) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
              ] as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, cg, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }

    // MARK: FLAC

    private static func flacPicture(_ fh: FileHandle) -> Data? {
        var fallback: Data?
        for _ in 0..<64 {
            guard let h = try? fh.read(upToCount: 4), h.count == 4 else { return fallback }
            let b = [UInt8](h)
            let isLast = b[0] & 0x80 != 0
            let type = b[0] & 0x7F
            let len = Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3])
            if type == 6, let block = try? fh.read(upToCount: len), block.count == len {
                if let (picType, img) = parseFlacPicture([UInt8](block)) {
                    if picType == 3 { return img }          // front cover
                    if fallback == nil { fallback = img }
                }
            } else {
                guard let off = try? fh.offset() else { return fallback }
                try? fh.seek(toOffset: off + UInt64(len))
            }
            if isLast { break }
        }
        return fallback
    }

    private static func parseFlacPicture(_ b: [UInt8]) -> (UInt32, Data)? {
        var i = 0
        func u32() -> UInt32? {
            guard i + 4 <= b.count else { return nil }
            defer { i += 4 }
            return UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])
        }
        guard let picType = u32(), let mimeLen = u32() else { return nil }
        i += Int(mimeLen)
        guard let descLen = u32() else { return nil }
        i += Int(descLen) + 16                               // width, height, depth, colours
        guard let dataLen = u32(), i + Int(dataLen) <= b.count, dataLen > 0 else { return nil }
        return (picType, Data(b[i..<(i + Int(dataLen))]))
    }

    // MARK: ID3v2

    private static func id3Picture(_ fh: FileHandle, header h: [UInt8]) -> Data? {
        let version = h[3]
        let flags = h[5]
        let size = syncsafe(h[6], h[7], h[8], h[9])
        guard size > 0, size < 64 << 20, var tag = try? fh.read(upToCount: size).map({ [UInt8]($0) }) else { return nil }
        if flags & 0x80 != 0 && version < 4 { tag = unsynchronise(tag) }
        var i = 0
        if flags & 0x40 != 0, tag.count >= 4 {               // extended header
            i = version >= 4 ? syncsafe(tag[0], tag[1], tag[2], tag[3]) : Int(be32(tag, 0)) + 4
        }
        var fallback: Data?
        let headerLen = version == 2 ? 6 : 10
        while i + headerLen <= tag.count {
            let id: String
            let len: Int
            if version == 2 {
                id = String(bytes: tag[i..<i + 3], encoding: .ascii) ?? ""
                len = Int(tag[i + 3]) << 16 | Int(tag[i + 4]) << 8 | Int(tag[i + 5])
            } else {
                id = String(bytes: tag[i..<i + 4], encoding: .ascii) ?? ""
                len = version >= 4 ? syncsafe(tag[i + 4], tag[i + 5], tag[i + 6], tag[i + 7]) : Int(be32(tag, i + 4))
            }
            if id.first == "\0" || len <= 0 { break }
            let start = i + headerLen, end = min(start + len, tag.count)
            if id == "APIC" || id == "PIC", start < end, let (picType, img) = parseAPIC(Array(tag[start..<end]), v22: id == "PIC") {
                if picType == 3 { return img }
                if fallback == nil { fallback = img }
            }
            i = start + len
        }
        return fallback
    }

    private static func parseAPIC(_ f: [UInt8], v22: Bool) -> (UInt8, Data)? {
        guard f.count > 4 else { return nil }
        let enc = f[0]
        var i = 1
        if v22 { i += 3 } else { while i < f.count && f[i] != 0 { i += 1 }; i += 1 }   // mime
        guard i < f.count else { return nil }
        let picType = f[i]; i += 1
        if enc == 1 || enc == 2 {                            // UTF-16 description: double-null terminated
            while i + 1 < f.count && !(f[i] == 0 && f[i + 1] == 0) { i += 2 }
            i += 2
        } else {
            while i < f.count && f[i] != 0 { i += 1 }
            i += 1
        }
        guard i < f.count else { return nil }
        return (picType, Data(f[i...]))
    }

    private static func syncsafe(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> Int {
        Int(a & 0x7F) << 21 | Int(b & 0x7F) << 14 | Int(c & 0x7F) << 7 | Int(d & 0x7F)
    }

    private static func be32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])
    }

    private static func unsynchronise(_ b: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []; out.reserveCapacity(b.count)
        var i = 0
        while i < b.count {
            out.append(b[i])
            if b[i] == 0xFF, i + 1 < b.count, b[i + 1] == 0x00 { i += 2 } else { i += 1 }
        }
        return out
    }

    // MARK: Other formats

    private static func avPicture(path: String) -> Data? {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let sem = DispatchSemaphore(value: 0)
        var result: Data?
        Task.detached {
            if let items = try? await asset.load(.commonMetadata) {
                for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierArtwork) {
                    if let d = try? await item.load(.dataValue) { result = d; break }
                }
            }
            sem.signal()
        }
        sem.wait()
        return result
    }
}
