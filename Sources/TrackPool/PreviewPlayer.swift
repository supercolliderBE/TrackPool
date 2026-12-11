import SwiftUI
import AVFoundation

/// Plays one track at a time straight from the NAS (AVFoundation handles FLAC and MP3).
@MainActor
@Observable
final class PreviewPlayer {
    private(set) var current: Track?
    private(set) var isPlaying = false
    private(set) var elapsed: Double = 0
    var duration: Double { current?.duration ?? 0 }
    var error: String?
    /// Audition mode: selecting a track (click, or ↑/↓) plays it straight away.
    var auditionOnSelect: Bool = UserDefaults.standard.object(forKey: "auditionOnSelect") as? Bool ?? true {
        didSet { UserDefaults.standard.set(auditionOnSelect, forKey: "auditionOnSelect") }
    }

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?

    init() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
                                                      queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.elapsed = t.seconds.isFinite ? t.seconds : 0 }
        }
    }

    func isCurrent(_ t: Track) -> Bool { current?.id == t.id }

    func toggle(_ t: Track) {
        if isCurrent(t) { isPlaying ? pause() : resume() } else { play(t) }
    }

    func play(_ t: Track) {
        guard FileManager.default.fileExists(atPath: t.path) else {
            error = "Can't reach the file. Is the NAS mounted?"
            return
        }
        error = nil
        let item = AVPlayerItem(url: URL(fileURLWithPath: t.path))
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        player.replaceCurrentItem(with: item)
        current = t
        elapsed = 0
        player.play()
        isPlaying = true
    }

    func pause() { player.pause(); isPlaying = false }
    func resume() { player.play(); isPlaying = true }

    func seek(to seconds: Double) {
        elapsed = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Jump forwards/backwards, handy for skipping intros.
    func skip(_ delta: Double) { seek(to: min(max(0, elapsed + delta), max(0, duration - 1))) }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        current = nil
        isPlaying = false
        elapsed = 0
    }
}

/// Album art with a play/pause button on hover (always visible for the track that's playing).
struct PlayableArt: View {
    let track: Track
    var size: CGFloat = 38
    @Environment(PreviewPlayer.self) private var player
    @State private var hovering = false

    var body: some View {
        let isCurrent = player.isCurrent(track)
        AlbumArt(track: track, size: size)
            .overlay {
                if hovering || isCurrent {
                    Button { player.toggle(track) } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: max(4, size * 0.14), style: .continuous)
                                .fill(.black.opacity(0.55))
                            Image(systemName: isCurrent && player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: size * 0.4, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(isCurrent && player.isPlaying ? "Pause preview" : "Preview (Space)")
                }
            }
            .onHover { hovering = $0 }
    }
}

/// Mini player shown under the track list while previewing, styled like the skin's deck info bar.
struct NowPlayingBar: View {
    @Environment(PreviewPlayer.self) private var player
    @Environment(Library.self) private var library

    var body: some View {
        if let t = player.current {
            VStack(spacing: 0) {
                ProgressLine(value: player.duration > 0 ? player.elapsed / player.duration : 0,
                             color: Theme.deckAHi, height: 3) { f in player.seek(to: f * player.duration) }
                    .padding(.top, -4)
                HStack(spacing: 12) {
                    Button { player.toggle(t) } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 22)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.deckA))
                    }
                    .buttonStyle(.plain)
                    .help(player.isPlaying ? "Pause (Space)" : "Play (Space)")

                    AlbumArt(track: t, size: 30)

                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(t.title).font(Theme.font(13, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                        Text(t.artist.isEmpty ? t.browseArtist : t.artist).font(Theme.font(12)).foregroundStyle(Theme.dim).lineLimit(1)
                    }
                    // Title truncates first; the controls on the right keep their size.

                    Spacer(minLength: 8)

                    if !t.key.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("Key").font(Theme.font(11)).foregroundStyle(Theme.dim)
                            Text(t.key).font(Theme.font(12, .semibold)).foregroundStyle(Theme.text)
                        }
                        .fixedSize()
                    }

                    HStack(spacing: 10) {
                        Button { player.skip(-15) } label: { Image(systemName: "gobackward.15") }
                            .help("Back 15 s")
                        Button { player.skip(30) } label: { Image(systemName: "goforward.30") }
                            .help("Forward 30 s")
                    }
                    .buttonStyle(IconButtonStyle())
                    .font(.system(size: 14, weight: .semibold))

                    HStack(spacing: 8) {
                        Text(Self.time(player.elapsed)).font(Theme.mono(12)).foregroundStyle(Theme.dim)
                        Text("-" + Self.time(max(0, player.duration - player.elapsed)))
                            .font(Theme.mono(12, .bold)).foregroundStyle(Theme.deckAHi)
                    }
                    .fixedSize()

                    if library.poolIDs.contains(t.id) {
                        ViewThatFits(in: .horizontal) {
                            Label("In pool", systemImage: "checkmark")
                            Image(systemName: "checkmark")
                        }
                        .font(Theme.font(12, .semibold)).foregroundStyle(Theme.deckBHi)
                        .help("In the pool")
                    } else {
                        ViewThatFits(in: .horizontal) {
                            Button { library.addToPool([t.id]) } label: { Label("Add to Pool", systemImage: "plus") }
                                .buttonStyle(SolidButtonStyle(height: 26, fontSize: 12)).fixedSize()
                            Button { library.addToPool([t.id]) } label: { Image(systemName: "plus") }
                                .buttonStyle(SolidButtonStyle(height: 26, fontSize: 12)).fixedSize()
                        }
                        .help("Add to pool")
                    }
                    Button { player.stop() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                        .buttonStyle(IconButtonStyle())
                        .help("Stop preview")
                }
                .padding(.horizontal, 14)
                .frame(height: 46)
            }
            .background(Theme.bar)
            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        } else if let e = player.error {
            Text(e).font(Theme.font(12)).foregroundStyle(.red).padding(8).frame(maxWidth: .infinity).background(Theme.bar)
        }
    }

    static func time(_ s: Double) -> String {
        guard s.isFinite, s > 0 else { return "0:00" }
        let i = Int(s); return String(format: "%d:%02d", i / 60, i % 60)
    }
}
