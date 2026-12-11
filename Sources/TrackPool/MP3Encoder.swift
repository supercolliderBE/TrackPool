import Foundation
import AVFoundation
import CLame

/// Native MP3 320 encoding: macOS decodes the source (FLAC, ALAC, AAC, WAV, AIFF…) with AVAudioFile,
/// LAME encodes it (CBR 320, joint stereo, quality 3), and the ID3v2.3 tag is written by `ID3Writer`.
enum MP3Encoder {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func encode(source: URL, to out: URL, id3: Data) throws {
        let file = try AVAudioFile(forReading: source)
        let format = file.processingFormat                   // Float32, one buffer per channel
        let channels = Int(format.channelCount)
        let inRate = Int(format.sampleRate.rounded())
        guard channels > 0, inRate > 0 else { throw Failure(message: "no audio in file") }

        guard let lame = lame_init() else { throw Failure(message: "couldn't start the MP3 encoder") }
        defer { lame_close(lame) }
        lame_set_in_samplerate(lame, Int32(inRate))
        lame_set_num_channels(lame, channels >= 2 ? 2 : 1)
        lame_set_out_samplerate(lame, outputRate(for: inRate))
        lame_set_VBR(lame, vbr_off)
        lame_set_brate(lame, 320)
        lame_set_mode(lame, channels >= 2 ? JOINT_STEREO : MONO)
        lame_set_quality(lame, 3)                          // LAME's default; same as ffmpeg
        lame_set_bWriteVbrTag(lame, 1)                       // Info/LAME header: exact length + gapless data
        lame_set_write_id3tag_automatic(lame, 0)
        guard lame_init_params(lame) >= 0 else { throw Failure(message: "unsupported audio format (\(inRate) Hz, \(channels) ch)") }

        guard FileManager.default.createFile(atPath: out.path, contents: nil),
              let fh = FileHandle(forWritingAtPath: out.path) else { throw Failure(message: "couldn't create \(out.lastPathComponent)") }
        defer { try? fh.close() }
        try fh.write(contentsOf: id3)
        let audioStart = UInt64(id3.count)

        let chunk: AVAudioFrameCount = 65536
        guard let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { throw Failure(message: "out of memory") }
        var mp3 = [UInt8](repeating: 0, count: Int(chunk) * 5 / 4 + 7200)   // LAME's worst-case size

        while file.framePosition < file.length {
            try file.read(into: pcm, frameCount: chunk)
            let n = Int32(pcm.frameLength)
            if n == 0 { break }
            guard let ch = pcm.floatChannelData else { throw Failure(message: "unexpected sample format") }
            let written = lame_encode_buffer_ieee_float(lame, ch[0], channels >= 2 ? ch[1] : ch[0], n, &mp3, Int32(mp3.count))
            guard written >= 0 else { throw Failure(message: "MP3 encoder error \(written)") }
            if written > 0 { try fh.write(contentsOf: mp3[0..<Int(written)]) }
        }
        let tail = lame_encode_flush(lame, &mp3, Int32(mp3.count))
        if tail > 0 { try fh.write(contentsOf: mp3[0..<Int(tail)]) }

        // LAME wrote a placeholder first frame; replace it with the finished Info/LAME header.
        var header = [UInt8](repeating: 0, count: 2880)
        let len = lame_get_lametag_frame(lame, &header, header.count)
        if len > 0 && len <= header.count {
            try fh.seek(toOffset: audioStart)
            try fh.write(contentsOf: header[0..<len])
        }
    }

    /// MPEG-1 Layer III (needed for 320 kbps) only allows 32, 44.1 and 48 kHz; LAME resamples anything else.
    static func outputRate(for rate: Int) -> Int32 {
        if [32000, 44100, 48000].contains(rate) { return Int32(rate) }
        return rate % 11025 == 0 ? 44100 : 48000
    }
}

/// Builds an ID3v2.3 tag (what Mixxx, Serato, rekordbox, Traktor and Finder all read) from the source's tags.
enum ID3Writer {
    private static let frameFor: [String: String] = [
        "title": "TIT2", "artist": "TPE1", "albumartist": "TPE2", "album artist": "TPE2", "album_artist": "TPE2",
        "album": "TALB", "genre": "TCON", "composer": "TCOM", "label": "TPUB", "organization": "TPUB",
        "publisher": "TPUB", "isrc": "TSRC", "copyright": "TCOP", "conductor": "TPE3", "remixer": "TPE4",
        "mixartist": "TPE4", "lyricist": "TEXT", "grouping": "TIT1", "subtitle": "TIT3", "media": "TMED",
        "compilation": "TCMP", "discsubtitle": "TSST", "artistsort": "TSOP", "albumsort": "TSOA",
        "titlesort": "TSOT", "albumartistsort": "TSO2", "initialkey": "TKEY", "key": "TKEY",
    ]

    /// Handled specially below, or not worth carrying into an MP3.
    private static let skip: Set<String> = [
        "date", "year", "originaldate", "originalyear", "tracknumber", "track", "totaltracks", "tracktotal",
        "discnumber", "disc", "totaldiscs", "disctotal", "bpm", "comment", "description", "lyrics", "unsyncedlyrics",
        "encoder", "encoded_by", "encodedby", "encoding", "encodersettings", "vendor", "itunsmpb", "itunnorm",
        "itunpgap", "itunes_cddb_1", "coverart", "coverartmime", "metadata_block_picture",
    ]

    static func tag(from tags: AudioTags?, art: Data?) -> Data {
        var frames = Data()
        var used = Set<String>()
        func text(_ id: String, _ value: String?) {
            guard let value, !value.isEmpty, !used.contains(id) else { return }
            used.insert(id)
            frames.append(frame(id, textBody(value)))
        }

        if let t = tags {
            func joined(_ k: String) -> String? { t.fields[k]?.joined(separator: "; ") }
            func numberPair(_ n: String?, _ total: String?) -> String? {
                guard let n, !n.isEmpty else { return nil }
                if n.contains("/") { return n }
                if let total, !total.isEmpty { return "\(n)/\(total)" }
                return n
            }
            text("TRCK", numberPair(t.first("tracknumber", "track"), t.first("totaltracks", "tracktotal")))
            text("TPOS", numberPair(t.first("discnumber", "disc"), t.first("totaldiscs", "disctotal")))
            if let d = t.first("date", "year") { text("TYER", String(d.prefix(4))) }
            if let d = t.first("originaldate", "originalyear") { text("TORY", String(d.prefix(4))) }
            if let b = t.first("bpm"), let v = Double(b.replacingOccurrences(of: ",", with: ".")) {
                text("TBPM", String(Int(v.rounded())))
            }

            for k in t.order where !skip.contains(k) && !k.hasPrefix("itun") {
                guard let v = joined(k), v.utf8.count < 65536 else { continue }
                if let id = frameFor[k] {
                    text(id, v)
                } else {
                    frames.append(frame("TXXX", describedBody(desc: k.uppercased(), text: v, lang: nil)))
                }
            }
            if let c = t.first("comment", "description") {
                frames.append(frame("COMM", describedBody(desc: "", text: c, lang: "eng")))
            }
            if let l = t.first("lyrics", "unsyncedlyrics") {
                frames.append(frame("USLT", describedBody(desc: "", text: l, lang: "eng")))
            }
        }

        if let art, !art.isEmpty {
            let png = art.starts(with: [0x89, 0x50, 0x4E, 0x47])
            var body = Data([0])                                          // Latin-1
            body.append((png ? "image/png" : "image/jpeg").data(using: .isoLatin1)!)
            body.append(contentsOf: [0, 3, 0])                            // end mime, front cover, empty description
            body.append(art)
            frames.append(frame("APIC", body))
        }

        let padding = 1024                                                // room for later edits in a DJ app
        var tag = Data("ID3".utf8)
        tag.append(contentsOf: [3, 0, 0])
        tag.append(contentsOf: syncsafe(frames.count + padding))
        tag.append(frames)
        tag.append(Data(count: padding))
        return tag
    }

    private static func frame(_ id: String, _ body: Data) -> Data {
        var d = Data(id.utf8)
        let n = UInt32(body.count)
        d.append(contentsOf: [UInt8(n >> 24), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff), 0, 0])
        d.append(body)
        return d
    }

    /// Latin-1 when possible, else UTF-16 with BOM (ID3v2.3 has no UTF-8).
    private static func encoding(for strings: [String]) -> UInt8 {
        strings.allSatisfy { $0.data(using: .isoLatin1) != nil } ? 0 : 1
    }

    private static func encode(_ s: String, _ enc: UInt8) -> Data {
        if enc == 0 { return s.data(using: .isoLatin1) ?? Data() }
        var d = Data([0xFF, 0xFE])
        d.append(s.data(using: .utf16LittleEndian) ?? Data())
        return d
    }

    private static func textBody(_ s: String) -> Data {
        let enc = encoding(for: [s])
        var d = Data([enc])
        d.append(encode(s, enc))
        return d
    }

    /// TXXX (no language) or COMM/USLT (with language): encoding, [lang], description, terminator, text.
    private static func describedBody(desc: String, text: String, lang: String?) -> Data {
        let enc = encoding(for: [desc, text])
        var d = Data([enc])
        if let lang { d.append(Data(lang.utf8)) }
        d.append(encode(desc, enc))
        d.append(contentsOf: enc == 0 ? [0] : [0, 0])
        d.append(encode(text, enc))
        return d
    }

    private static func syncsafe(_ n: Int) -> [UInt8] {
        [UInt8(n >> 21 & 0x7f), UInt8(n >> 14 & 0x7f), UInt8(n >> 7 & 0x7f), UInt8(n & 0x7f)]
    }
}
