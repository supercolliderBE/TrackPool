import Foundation
import AVFoundation

/// Tags and stream info for one file. Field names are lower-cased, Vorbis-comment style
/// ("title", "albumartist", "tracknumber", "initialkey", …), whatever the source format.
struct AudioTags: Sendable {
    var fields: [String: [String]] = [:]
    var order: [String] = []          // first-seen order, so export writes frames predictably
    var duration: Double = 0
    var bitrate: Int = 0              // kbps
    var sampleRate: Int = 0

    func first(_ names: String...) -> String? {
        for n in names { if let v = fields[n]?.first { return v } }
        return nil
    }

    mutating func add(_ name: String, _ value: String) {
        let v = value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        let k = name.lowercased().trimmingCharacters(in: .whitespaces)
        guard !v.isEmpty, !k.isEmpty else { return }
        if fields[k] == nil { order.append(k) }
        if fields[k]?.contains(v) == true { return }
        fields[k, default: []].append(v)
    }
}

/// Reads tags natively: FLAC (Vorbis comments + STREAMINFO) and MP3 (ID3v2.2/2.3/2.4 + MPEG/Xing header)
/// are parsed by hand from the start of the file, which is fast over SMB. Everything else goes through AVFoundation.
enum TagReader {
    private static let io = DispatchQueue(label: "TrackPool.tags", qos: .utility, attributes: .concurrent)

    static func read(path: String) async -> AudioTags? {
        let ext = (path as NSString).pathExtension.lowercased()
        if ["flac", "mp3", "wav", "aif", "aiff"].contains(ext) {
            // Blocking file reads go to GCD, which adds threads while they wait on the network.
            return await withCheckedContinuation { c in
                io.async { c.resume(returning: readNative(path: path, ext: ext)) }
            }
        }
        return await readAV(path: path)
    }

    static func readNative(path: String, ext: String) -> AudioTags? {
        guard let w = FileWindow(path: path) else { return nil }
        var t = AudioTags()
        if ext == "wav" || ext == "aif" || ext == "aiff" {
            riff(w, into: &t)
            return t
        }
        let audioStart = id3v2(w, into: &t)
        if ext == "flac" {
            flac(w, start: audioStart, into: &t)
        } else {
            mpeg(w, start: audioStart, into: &t)
        }
        return t
    }

    // MARK: FLAC

    private static func flac(_ w: FileWindow, start: Int64, into t: inout AudioTags) {
        guard let magic = w.bytes(start, 4), magic == Array("fLaC".utf8) else { return }
        var pos = start + 4
        var last = false
        var blocks = 0
        while !last && blocks < 128 {
            blocks += 1
            guard let h = w.bytes(pos, 4) else { break }
            last = h[0] & 0x80 != 0
            let type = h[0] & 0x7f
            let len = Int(h[1]) << 16 | Int(h[2]) << 8 | Int(h[3])
            pos += 4
            if type == 0, let b = w.bytes(pos, 18) {                       // STREAMINFO
                let sr = Int(b[10]) << 12 | Int(b[11]) << 4 | Int(b[12]) >> 4
                let samples = Int64(b[13] & 0x0f) << 32 | Int64(b[14]) << 24 | Int64(b[15]) << 16
                            | Int64(b[16]) << 8 | Int64(b[17])
                t.sampleRate = sr
                if sr > 0 { t.duration = Double(samples) / Double(sr) }
            } else if type == 4, len < 16_000_000, let b = w.bytes(pos, len) {   // VORBIS_COMMENT
                vorbisComments(b, into: &t)
            }
            pos += Int64(len)                                              // skips PICTURE etc. without reading it
        }
        if t.duration > 0 { t.bitrate = Int(Double(w.size - pos) * 8 / t.duration / 1000) }
    }

    static func vorbisComments(_ b: [UInt8], into t: inout AudioTags) {
        var i = 0
        func u32() -> Int? {
            guard i + 4 <= b.count else { return nil }
            let v = Int(b[i]) | Int(b[i+1]) << 8 | Int(b[i+2]) << 16 | Int(b[i+3]) << 24
            i += 4
            return v
        }
        guard let vendor = u32(), i + vendor <= b.count else { return }
        i += vendor
        guard let n = u32() else { return }
        for _ in 0..<min(n, 10_000) {
            guard let l = u32(), i + l <= b.count else { return }
            if let s = String(bytes: b[i..<i+l], encoding: .utf8), let eq = s.firstIndex(of: "=") {
                t.add(String(s[..<eq]), String(s[s.index(after: eq)...]))
            }
            i += l
        }
    }

    // MARK: ID3v2

    /// Parses an ID3v2 tag at the start of the file (if any) and returns where the audio starts.
    @discardableResult
    static func id3v2(_ w: FileWindow, into t: inout AudioTags) -> Int64 {
        id3v2(read: { o, n in w.bytes(o, n) }, into: &t)
    }

    @discardableResult
    static func id3v2(read: (Int64, Int) -> [UInt8]?, into t: inout AudioTags) -> Int64 {
        guard let h = read(0, 10), h[0] == 0x49, h[1] == 0x44, h[2] == 0x33 else { return 0 }
        let ver = h[3], flags = h[5]
        let size = Int64(syncsafe(h, 6))
        let end = 10 + size + (ver == 4 && flags & 0x10 != 0 ? 10 : 0)
        guard ver >= 2 && ver <= 4 else { return end }

        var pos: Int64 = 10
        if flags & 0x40 != 0 && ver >= 3, let e = read(10, 4) {         // extended header
            pos += ver == 4 ? Int64(syncsafe(e, 0)) : Int64(be32(e, 0)) + 4
        }
        let limit = 10 + size

        if flags & 0x80 != 0 && ver < 4 {
            // Whole-tag unsynchronisation (rare): undo it in memory and parse from there.
            guard pos < limit, let raw = read(pos, Int(limit - pos)) else { return end }
            let mem = unsync(raw)
            frames(ver: ver, from: 0, limit: Int64(mem.count), into: &t) { o, n in
                o >= 0 && Int(o) + n <= mem.count ? Array(mem[Int(o)..<Int(o) + n]) : nil
            }
        } else {
            frames(ver: ver, from: pos, limit: limit, into: &t, read: read)
        }
        return end
    }

    private static func frames(ver: UInt8, from start: Int64, limit: Int64, into t: inout AudioTags,
                               read: (Int64, Int) -> [UInt8]?) {
        let hdr = ver == 2 ? 6 : 10
        var pos = start
        while pos + Int64(hdr) <= limit {
            guard let fh = read(pos, hdr), fh[0] != 0 else { break }        // 0 = padding
            let id: String
            let size: Int
            var fflags: UInt8 = 0
            if ver == 2 {
                id = String(bytes: fh[0..<3], encoding: .ascii) ?? ""
                size = Int(fh[3]) << 16 | Int(fh[4]) << 8 | Int(fh[5])
            } else {
                id = String(bytes: fh[0..<4], encoding: .ascii) ?? ""
                size = ver == 4 ? syncsafe(fh, 4) : Int(be32(fh, 4))
                fflags = fh[9]
            }
            pos += Int64(hdr)
            guard size > 0, pos + Int64(size) <= limit else { break }
            defer { pos += Int64(size) }

            // Only text and comment frames are read; pictures etc. are skipped without being fetched.
            guard id.hasPrefix("T") || id == "COMM" || id == "COM" || id == "USLT" || id == "ULT",
                  size < 1_000_000, var body = read(pos, size) else { continue }
            if ver == 4 {
                if fflags & 0x0C != 0 { continue }                          // compressed / encrypted
                if fflags & 0x01 != 0, body.count >= 4 { body.removeFirst(4) }   // data length indicator
                if fflags & 0x02 != 0 { body = unsync(body) }
            } else if ver == 3 {
                if fflags & 0xC0 != 0 { continue }
                if fflags & 0x20 != 0, !body.isEmpty { body.removeFirst(1) }     // grouping id
            }
            frame(id, body, into: &t)
        }
    }

    private static let id3Names: [String: String] = [
        "TIT2": "title", "TT2": "title", "TPE1": "artist", "TP1": "artist",
        "TPE2": "albumartist", "TP2": "albumartist", "TALB": "album", "TAL": "album",
        "TCON": "genre", "TCO": "genre", "TYER": "date", "TYE": "date", "TDRC": "date",
        "TORY": "originaldate", "TOR": "originaldate", "TDOR": "originaldate",
        "TRCK": "tracknumber", "TRK": "tracknumber", "TPOS": "discnumber", "TPA": "discnumber",
        "TKEY": "initialkey", "TKE": "initialkey", "TBPM": "bpm", "TBP": "bpm",
        "TCOM": "composer", "TCM": "composer", "TPUB": "label", "TPB": "label",
        "TSRC": "isrc", "TRC": "isrc", "TCOP": "copyright", "TCR": "copyright",
        "TPE3": "conductor", "TP3": "conductor", "TPE4": "remixer", "TP4": "remixer",
        "TEXT": "lyricist", "TXT": "lyricist", "TIT1": "grouping", "TT1": "grouping",
        "TIT3": "subtitle", "TT3": "subtitle", "TMED": "media", "TMT": "media",
        "TCMP": "compilation", "TCP": "compilation", "TSST": "discsubtitle", "TMOO": "mood",
        "TSOP": "artistsort", "TSOA": "albumsort", "TSOT": "titlesort", "TSO2": "albumartistsort",
    ]

    private static func frame(_ id: String, _ b: [UInt8], into t: inout AudioTags) {
        guard let enc = b.first, b.count > 1 else { return }
        let rest = Array(b.dropFirst())
        switch id {
        case "TXXX", "TXX":
            let parts = split(rest, enc: enc)
            guard parts.count >= 2 else { return }
            let desc = decode(parts[0], enc: enc)
            let value = parts[1...].map { decode($0, enc: enc) }.filter { !$0.isEmpty }.joined(separator: "; ")
            t.add(desc, value)
        case "COMM", "COM", "USLT", "ULT":
            guard rest.count > 3 else { return }
            let parts = split(Array(rest.dropFirst(3)), enc: enc)
            guard parts.count >= 2, decode(parts[0], enc: enc).isEmpty else { return }
            t.add(id.hasPrefix("U") ? "lyrics" : "comment", parts[1...].map { decode($0, enc: enc) }.joined())
        default:
            guard let name = id3Names[id] else { return }
            var values = split(rest, enc: enc).map { decode($0, enc: enc) }.filter { !$0.isEmpty }
            if name == "genre" { values = values.map(genreName) }
            if !values.isEmpty { t.add(name, values.joined(separator: "; ")) }
        }
    }

    /// Splits on the encoding's null terminator (1 byte, or 2 aligned bytes for UTF-16).
    private static func split(_ b: [UInt8], enc: UInt8) -> [[UInt8]] {
        var out: [[UInt8]] = []
        var cur: [UInt8] = []
        if enc == 1 || enc == 2 {
            var i = 0
            while i + 1 < b.count {
                if b[i] == 0 && b[i+1] == 0 { out.append(cur); cur = [] } else { cur.append(b[i]); cur.append(b[i+1]) }
                i += 2
            }
        } else {
            for x in b { if x == 0 { out.append(cur); cur = [] } else { cur.append(x) } }
        }
        out.append(cur)
        return out
    }

    private static func decode(_ b: [UInt8], enc: UInt8) -> String {
        switch enc {
        case 0: return String(bytes: b, encoding: .isoLatin1) ?? ""
        case 3: return String(bytes: b, encoding: .utf8) ?? String(bytes: b, encoding: .isoLatin1) ?? ""
        case 1:
            if b.count >= 2, b[0] == 0xFF, b[1] == 0xFE { return String(bytes: b[2...], encoding: .utf16LittleEndian) ?? "" }
            if b.count >= 2, b[0] == 0xFE, b[1] == 0xFF { return String(bytes: b[2...], encoding: .utf16BigEndian) ?? "" }
            return String(bytes: b, encoding: .utf16LittleEndian) ?? ""
        default: return String(bytes: b, encoding: .utf16BigEndian) ?? ""
        }
    }

    /// "(17)" / "17" / "(17)Rock" → "Rock" using the ID3v1 genre list.
    private static func genreName(_ s: String) -> String {
        var digits = s
        if digits.hasPrefix("("), let close = digits.firstIndex(of: ")") {
            let rest = String(digits[digits.index(after: close)...])
            if !rest.isEmpty { return rest }
            digits = String(digits[digits.index(after: digits.startIndex)..<close])
        }
        if let n = Int(digits), n >= 0, n < id3v1Genres.count { return id3v1Genres[n] }
        return s
    }

    private static let id3v1Genres = [
        "Blues", "Classic Rock", "Country", "Dance", "Disco", "Funk", "Grunge", "Hip-Hop", "Jazz", "Metal",
        "New Age", "Oldies", "Other", "Pop", "R&B", "Rap", "Reggae", "Rock", "Techno", "Industrial",
        "Alternative", "Ska", "Death Metal", "Pranks", "Soundtrack", "Euro-Techno", "Ambient", "Trip-Hop", "Vocal", "Jazz+Funk",
        "Fusion", "Trance", "Classical", "Instrumental", "Acid", "House", "Game", "Sound Clip", "Gospel", "Noise",
        "Alternative Rock", "Bass", "Soul", "Punk", "Space", "Meditative", "Instrumental Pop", "Instrumental Rock", "Ethnic", "Gothic",
        "Darkwave", "Techno-Industrial", "Electronic", "Pop-Folk", "Eurodance", "Dream", "Southern Rock", "Comedy", "Cult", "Gangsta",
        "Top 40", "Christian Rap", "Pop/Funk", "Jungle", "Native American", "Cabaret", "New Wave", "Psychedelic", "Rave", "Showtunes",
        "Trailer", "Lo-Fi", "Tribal", "Acid Punk", "Acid Jazz", "Polka", "Retro", "Musical", "Rock & Roll", "Hard Rock",
    ]

    // MARK: WAV / AIFF

    /// RIFF (WAV, little-endian) or IFF (AIFF, big-endian) chunks: format for duration, an embedded
    /// "id3 " chunk for tags (usually after the audio, reached by seeking), else WAV's LIST/INFO.
    private static func riff(_ w: FileWindow, into t: inout AudioTags) {
        guard let h = w.bytes(0, 12) else { return }
        let magic = String(bytes: h[0..<4], encoding: .ascii), form = String(bytes: h[8..<12], encoding: .ascii)
        let wav = magic == "RIFF" && form == "WAVE"
        guard wav || (magic == "FORM" && (form == "AIFF" || form == "AIFC")) else { return }
        func u32(_ b: [UInt8], _ i: Int) -> Int {
            wav ? Int(b[i]) | Int(b[i+1]) << 8 | Int(b[i+2]) << 16 | Int(b[i+3]) << 24 : Int(be32(b, i))
        }
        var pos: Int64 = 12
        var byteRate = 0, dataSize = 0, info = AudioTags()
        var chunks = 0
        while pos + 8 <= w.size && chunks < 256 {
            chunks += 1
            guard let c = w.bytes(pos, 8) else { break }
            let id = String(bytes: c[0..<4], encoding: .ascii) ?? ""
            let size = u32(c, 4)
            let body = pos + 8
            switch id {
            case "fmt " where wav:
                if let f = w.bytes(body, 16) { t.sampleRate = u32(f, 4); byteRate = u32(f, 8) }
            case "COMM" where !wav:
                if let f = w.bytes(body, 18) {
                    let ch = Int(f[0]) << 8 | Int(f[1]), frames = Int(be32(f, 2)), bits = Int(f[6]) << 8 | Int(f[7])
                    t.sampleRate = Int(extended80(Array(f[8..<18])))
                    byteRate = t.sampleRate * ch * max(1, bits / 8)
                    if t.sampleRate > 0 { t.duration = Double(frames) / Double(t.sampleRate) }
                }
            case "data", "SSND":
                dataSize = size
            case "id3 ", "ID3 ":
                if size < 32_000_000, let b = w.bytes(body, size) {
                    id3v2(read: { o, n in o >= 0 && Int(o) + n <= b.count ? Array(b[Int(o)..<Int(o) + n]) : nil }, into: &t)
                }
            case "LIST" where wav:
                if size < 1_000_000, let b = w.bytes(body, size), b.count >= 4, String(bytes: b[0..<4], encoding: .ascii) == "INFO" {
                    let names = ["INAM": "title", "IART": "artist", "IPRD": "album", "IGNR": "genre",
                                 "ICRD": "date", "ITRK": "tracknumber", "ICMT": "comment", "ICOP": "copyright"]
                    var i = 4
                    while i + 8 <= b.count {
                        let sid = String(bytes: b[i..<i+4], encoding: .ascii) ?? ""
                        let n = u32(b, i + 4)
                        guard i + 8 + n <= b.count else { break }
                        if let name = names[sid] {
                            let raw = Array(b[(i+8)..<(i+8+n)])
                            info.add(name, String(bytes: raw, encoding: .utf8) ?? String(bytes: raw, encoding: .isoLatin1) ?? "")
                        }
                        i += 8 + n + (n & 1)
                    }
                }
            default: break
            }
            pos = body + Int64(size) + Int64(size & 1)          // chunks are padded to even sizes
        }
        if t.fields.isEmpty { t.fields = info.fields; t.order = info.order }
        if byteRate > 0 {
            if t.duration == 0 { t.duration = Double(dataSize) / Double(byteRate) }
            t.bitrate = byteRate * 8 / 1000
        }
    }

    /// AIFF stores the sample rate as an 80-bit IEEE extended float.
    private static func extended80(_ b: [UInt8]) -> Double {
        let exp = Int(b[0] & 0x7f) << 8 | Int(b[1])
        var mant: UInt64 = 0
        for i in 2..<10 { mant = mant << 8 | UInt64(b[i]) }
        return Double(mant) * pow(2, Double(exp - 16383 - 63))
    }

    // MARK: MPEG audio (duration / bitrate)

    private static func mpeg(_ w: FileWindow, start: Int64, into t: inout AudioTags) {
        let n = Int(min(65536, max(0, w.size - start)))
        guard n > 4, let b = w.bytes(start, n) else { return }
        var i = 0
        while i + 4 <= b.count {
            guard b[i] == 0xFF, b[i+1] & 0xE0 == 0xE0, let f = MPEGFrame(b, i) else { i += 1; continue }
            // Confirm it's a real frame by checking the next header, when that's in the buffer.
            let next = i + f.length
            if next + 2 <= b.count, !(b[next] == 0xFF && b[next+1] & 0xE0 == 0xE0) { i += 1; continue }

            t.sampleRate = f.sampleRate
            let audioBytes = Double(w.size - start - Int64(i))
            var frames = 0
            let x = i + 4 + f.sideInfo
            if x + 12 <= b.count, let tag = String(bytes: b[x..<x+4], encoding: .ascii), tag == "Xing" || tag == "Info" {
                if be32(b, x + 4) & 1 != 0 { frames = Int(be32(b, x + 8)) }
            } else if i + 36 + 18 <= b.count, String(bytes: b[(i+36)..<(i+40)], encoding: .ascii) == "VBRI" {
                frames = Int(be32(b, i + 36 + 14))
            }
            if frames > 0 {
                t.duration = Double(frames * f.samplesPerFrame) / Double(f.sampleRate)
                t.bitrate = Int((audioBytes * 8 / t.duration / 1000).rounded())
            } else if f.bitrate > 0 {
                t.duration = audioBytes * 8 / Double(f.bitrate * 1000)
                t.bitrate = f.bitrate
            }
            return
        }
    }

    private struct MPEGFrame {
        let bitrate: Int, sampleRate: Int, length: Int, samplesPerFrame: Int, sideInfo: Int

        init?(_ b: [UInt8], _ i: Int) {
            let version = (b[i+1] >> 3) & 3          // 3 = MPEG1, 2 = MPEG2, 0 = MPEG2.5
            let layer = (b[i+1] >> 1) & 3            // 1 = Layer III
            let brIdx = Int(b[i+2] >> 4), srIdx = Int((b[i+2] >> 2) & 3)
            let pad = Int((b[i+2] >> 1) & 1)
            let mono = (b[i+3] >> 6) == 3
            guard version != 1, layer == 1, brIdx > 0, brIdx < 15, srIdx < 3 else { return nil }
            let mpeg1 = version == 3
            let rates1 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
            let rates2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
            bitrate = (mpeg1 ? rates1 : rates2)[brIdx]
            let base = [44100, 48000, 32000][srIdx]
            sampleRate = version == 3 ? base : (version == 2 ? base / 2 : base / 4)
            samplesPerFrame = mpeg1 ? 1152 : 576
            length = (mpeg1 ? 144_000 : 72_000) * bitrate / sampleRate + pad
            sideInfo = mpeg1 ? (mono ? 17 : 32) : (mono ? 9 : 17)
        }
    }

    // MARK: Other formats (m4a, wav, aiff…) via AVFoundation

    private static let avNames: [AVMetadataIdentifier: String] = [
        .commonIdentifierTitle: "title", .commonIdentifierArtist: "artist", .commonIdentifierAlbumName: "album",
        .commonIdentifierCreationDate: "date", .commonIdentifierPublisher: "label", .commonIdentifierCopyrights: "copyright",
        .iTunesMetadataSongName: "title", .iTunesMetadataArtist: "artist", .iTunesMetadataAlbum: "album",
        .iTunesMetadataAlbumArtist: "albumartist", .iTunesMetadataUserGenre: "genre", .iTunesMetadataReleaseDate: "date",
        .iTunesMetadataTrackNumber: "tracknumber", .iTunesMetadataDiscNumber: "discnumber",
        .iTunesMetadataBeatsPerMin: "bpm", .iTunesMetadataComposer: "composer", .iTunesMetadataUserComment: "comment",
        .iTunesMetadataGrouping: "grouping", .iTunesMetadataCopyright: "copyright", .iTunesMetadataPublisher: "label",
        .iTunesMetadataLyrics: "lyrics",
    ]

    private static func readAV(path: String) async -> AudioTags? {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        var t = AudioTags()
        if let d = try? await asset.load(.duration), d.isNumeric { t.duration = d.seconds }
        if let track = try? await asset.loadTracks(withMediaType: .audio).first,
           let rate = try? await track.load(.estimatedDataRate), rate > 0 {
            t.bitrate = Int((Double(rate) / 1000).rounded())
        }
        guard let items = try? await asset.load(.metadata) else { return t }
        for item in items {
            var name = item.identifier.flatMap { avNames[$0] }
            if name == nil, let raw = item.identifier?.rawValue, raw.contains("com.apple.iTunes:") {
                name = raw.components(separatedBy: ":").last          // freeform atoms, e.g. initialkey
            }
            guard let name, let value = try? await item.load(.value) else { continue }
            if let s = value as? String {
                t.add(name, s)
            } else if let d = value as? Data, name == "tracknumber" || name == "discnumber", d.count >= 6 {
                let n = Int(d[2]) << 8 | Int(d[3]), total = Int(d[4]) << 8 | Int(d[5])
                if n > 0 { t.add(name, total > 0 ? "\(n)/\(total)" : "\(n)") }
            } else if let n = value as? NSNumber {
                t.add(name, n.stringValue)
            }
        }
        return t
    }

    // MARK: Byte helpers

    static func syncsafe(_ b: [UInt8], _ i: Int) -> Int {
        Int(b[i] & 0x7f) << 21 | Int(b[i+1] & 0x7f) << 14 | Int(b[i+2] & 0x7f) << 7 | Int(b[i+3] & 0x7f)
    }

    static func be32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) << 24 | UInt32(b[i+1]) << 16 | UInt32(b[i+2]) << 8 | UInt32(b[i+3])
    }

    static func unsync(_ b: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(b.count)
        var i = 0
        while i < b.count {
            out.append(b[i])
            if b[i] == 0xFF, i + 1 < b.count, b[i+1] == 0x00 { i += 1 }
            i += 1
        }
        return out
    }
}

/// Random access to a file with one read-ahead window, so the many small header reads cost
/// one network round trip in the common case.
final class FileWindow {
    private let fh: FileHandle
    let size: Int64
    private var buf: [UInt8] = []
    private var bufStart: Int64 = 0

    init?(path: String, prefetch: Int = 65536) {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        self.fh = fh
        size = Int64((try? fh.seekToEnd()) ?? 0)
        try? fh.seek(toOffset: 0)
        buf = [UInt8]((try? fh.read(upToCount: prefetch)) ?? Data())
    }

    deinit { try? fh.close() }

    func bytes(_ offset: Int64, _ count: Int) -> [UInt8]? {
        guard count >= 0, offset >= 0, offset + Int64(count) <= size else { return nil }
        if offset >= bufStart, offset + Int64(count) <= bufStart + Int64(buf.count) {
            let i = Int(offset - bufStart)
            return Array(buf[i..<i + count])
        }
        do {
            try fh.seek(toOffset: UInt64(offset))
            guard let d = try fh.read(upToCount: max(count, 65536)), d.count >= count else { return nil }
            buf = [UInt8](d)
            bufStart = offset
            return Array(buf[0..<count])
        } catch { return nil }
    }
}
