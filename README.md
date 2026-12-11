# TrackPool

A small native Mac app for picking tracks out of the music library on the NAS:
search or browse it instantly, drag tracks into a holding pool, then export the pool
as MP3 320 to a folder or to the Raspberry Pi.

## How it works

- **Local index.** The first scan walks the library folders and reads each file's tags
  with `ffprobe`. The results go into a SQLite database at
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
  - FLAC and other formats are converted with `ffmpeg` to MP3 at 320 kbps. Tags and
    embedded cover art are kept.
  - Files that are already MP3 are copied as they are.
  - Everything is first written to a staging folder on the Mac, then copied to the
    destination with `rsync`.
  - The converted files keep the source file's date. That means exporting to the same
    place again skips files that are already there.

## Requirements

- macOS 14 (Sonoma) or newer
- Xcode command-line tools: `xcode-select --install` (skip this if Xcode is installed)
- ffmpeg: `brew install ffmpeg` (ffprobe comes with it)

## Build

```bash
cd TrackPool
./build.sh
open ~/Applications/TrackPool.app
```

## First run

1. In Finder, choose **Go → Connect to Server**, enter `smb://your-nas/music`,
   and connect.
2. In TrackPool, click **Choose Folder…** and pick
   `/Volumes/music/Organised/FLAC IMPORTS`. You can add more folders, such as
   `MP3 320`, under **Settings → Library**.
3. Wait for the first scan. It reads every file once, so it may take a while over the
   network. Later rescans (⌘R) are quick.
4. Under **Settings → Destinations**, add a folder, or an SSH target like
   `pi@raspberrypi.local:/home/pi/Music/TrackPool`.

### Setting up the Pi as a destination

SSH destinations need passwordless key login. Set it up once in Terminal:

```bash
ssh-keygen -t ed25519          # only if you don't have a key yet
ssh-copy-id pi@raspberrypi.local
ssh pi@raspberrypi.local       # should log in without asking for a password
```

Then point Mixxx's library on the Pi at the destination folder.

## Files

| File | What it does |
|---|---|
| `Database.swift` | SQLite storage for the index |
| `Scanner.swift` | Walks the folders and reads tags with ffprobe |
| `Library.swift` | App state: search and browse filtering, the pool, settings |
| `Exporter.swift` | ffmpeg conversion plus rsync copy |
| `ContentView.swift` | Main window: browser, results table, status bar |
| `PoolView.swift` | Holding pool and export sheet |
| `SettingsView.swift` | Library folders, destinations, tool check |

## License

MIT. See [LICENSE](LICENSE).
