<p align="center"><img src="docs/icon.png" width="128" alt="TrackPool icon"></p>

<h1 align="center">TrackPool</h1>

A small native Mac app for picking tracks out of a large music library: search or browse
it instantly, drag tracks into a holding pool, then export the pool as MP3 320 to any
destination.

The library can live anywhere the Mac can read: a local folder, an external drive or a
network share. The destination can be any folder (local, USB stick, mounted share) or a
remote machine over SSH.

![TrackPool](docs/screenshot.png)

**[Download the latest release](https://github.com/supercolliderBE/TrackPool/releases/latest)** (Apple Silicon, macOS 26+).
The first time, right-click the app → Open, because it isn't notarised.

## Why it exists

I DJ digitally, and my music library is large: tens of thousands of tracks in a mix of FLAC
and MP3. Before a gig I need to dig through it quickly, listen to candidates and pull
together the set I want to bring. Then I need those tracks in a format that plays anywhere,
on whatever I end up playing on.

My portable rig is a Raspberry Pi running Mixxx. Copying lossless files to it isn't
practical, and browsing a big library from a network share is slow. TrackPool is built
around that workflow:

1. **Scroll and audition.** The whole library is indexed locally, so search and browsing are
   instant. Clicking a track plays it straight away, and the arrow keys step through tracks
   while they play. Musical key is shown where it's tagged.
2. **Collect.** Drag what you want into the pool, and remove anything you change your mind about.
3. **Export.** One click turns the pool into a flat folder of MP3 320s with tags and cover art.
   That format works on any DJ software or hardware. Files that are already MP3 are copied as
   they are, never re-encoded.
4. **Take it to the gig.** Export straight to a USB stick or to a folder on the Pi over SSH, and
   point Mixxx at it.

## How it works

- **Local index.** The first scan walks the library folders and reads each file's tags
  natively (FLAC, MP3, WAV and AIFF headers are parsed directly; M4A goes through AVFoundation). The results go into a SQLite database at
  `~/Library/Application Support/TrackPool/library.sqlite`. At launch the whole index
  is loaded into memory, so search keeps up as you type.
  - Every word you type has to match somewhere in the title, artist, album, genre, year or filename.
  - Accents and upper/lower case are ignored.
- **Rescans** only read files that are new or whose size or date changed. Files that
  have disappeared are dropped from the index.
- **Browser.** Genre, Artist and Album columns work like iTunes' old column browser.
  They combine with the search box.
- **Adding to the pool.**
  - Drag rows from the results into the pool. If you drag one of several selected rows,
    the whole selection comes along.
  - You can also double-click a row, press Return, or right-click and choose "Add to Pool".
  - Reorder the pool by dragging. Press Delete to remove tracks.
  - The pool is saved when you quit.
- **Export** (⌘E).
  - FLAC, ALAC, M4A, WAV and AIFF are decoded by macOS and encoded to MP3 320 (CBR) by the
    built-in LAME encoder. Tags (ID3v2.3, including key and BPM) and cover art are carried over.
  - Files that are already MP3 are copied as they are.
  - Everything is first written to a staging folder on the Mac, then copied to the
    destination with `rsync`.
  - The converted files keep the source file's date. That means exporting to the same
    place again skips files that are already there.

## Requirements

The built app is self-contained: nothing needs to be installed to run it. Its LAME encoder
and the Inter font are bundled inside the `.app`, and `rsync`/`ssh` ship with macOS.
If ffmpeg happens to be installed, it's used as a fallback for formats macOS can't decode
(Ogg, Opus, WMA).

To build it:

- Xcode command-line tools: `xcode-select --install` (skip this if Xcode is installed)
- LAME: `brew install lame` (only needed at build time; `build.sh` copies it into the app)

The app runs on the macOS version that Homebrew's LAME was built for, or newer (`build.sh`
prints it). To support older systems, build LAME yourself with a lower
`MACOSX_DEPLOYMENT_TARGET`.

### Signing

macOS asks once whether TrackPool may read files on a network volume, and remembers the answer
per code signature. `build.sh` signs with a code-signing certificate called `TrackPool Signing`
when it finds one in your keychain (or the name in `TRACKPOOL_SIGN_IDENTITY`). A fixed certificate
keeps that permission across rebuilds and updates. Without one it signs ad hoc, and macOS asks again
after every build.

To create one: Keychain Access → Certificate Assistant → Create a Certificate…, name
`TrackPool Signing`, identity type Self-Signed Root, certificate type Code Signing. The first build
asks for keychain access: choose Always Allow.

A self-signed certificate doesn't satisfy Gatekeeper, so on another Mac the app opens with
right-click → Open the first time. A Developer ID certificate plus notarisation removes that.

## Build

```bash
cd TrackPool
./build.sh
open ~/Applications/TrackPool.app
```

## First run

1. Make sure the library is reachable. For a network share, mount it in Finder first
   (**Go → Connect to Server**).
2. In TrackPool, click **Choose Folder…** and pick your music folder. You can add more
   folders under **Settings → Library**.
3. Wait for the first scan. It reads every file once, so on a network share it may take a
   while. Later rescans (⌘R) are quick.
4. In the pool, choose an **Export to** folder, or under **Settings → Destinations** enter
   an SSH target like `user@host:/path/to/music`.

### Exporting over SSH

SSH destinations need passwordless key login. Set it up once in Terminal:

```bash
ssh-keygen -t ed25519          # only if you don't have a key yet
ssh-copy-id user@host
ssh user@host                  # should log in without asking for a password
```

## Files

| File | What it does |
|---|---|
| `Database.swift` | SQLite storage for the index |
| `Scanner.swift` | Walks the folders and reads tags for new or changed files |
| `TagReader.swift` | Native tag and duration reader (FLAC, ID3v2, MPEG, WAV/AIFF; AVFoundation for the rest) |
| `MP3Encoder.swift` | AVAudioFile decode → LAME 320 kbps encode, and the ID3v2.3 tag writer |
| `Library.swift` | App state: search and browse filtering, the pool, settings |
| `Exporter.swift` | Converts or copies into a staging folder, then rsyncs to the destination |
| `ContentView.swift` | Main window: browser, results table, status bar |
| `PoolView.swift` | Holding pool and export sheet |
| `SettingsView.swift` | Library folders, destinations, tool check |

## Licence

MIT. See [LICENSE](LICENSE).

Bundled third-party components (their licences are in `Resources/Licences` and inside the app):

- [LAME](https://lame.sourceforge.io/) and [mpg123](https://www.mpg123.de/), LGPL, linked dynamically
- [Inter](https://rsms.me/inter/) by Rasmus Andersson, SIL Open Font License 1.1
