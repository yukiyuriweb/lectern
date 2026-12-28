# Lectern

A native macOS app that reads your own ebooks and documents aloud, like an audiobook, with the voices built into macOS.

Add EPUB, Markdown and plain text files, press play, and Lectern reads them one sentence at a time while the reader follows along. Everything happens on your Mac: there is no account and no cost, and nothing is sent over the network (the optional AivisSpeech voices are downloaded once when you install them).

- A library with covers, progress and estimated time left; filter by unread, reading and finished, and search by title or author
- Add files by dragging them in or with File > Add Books; add a folder and Lectern picks up new books in it each time it opens (manage folders in Settings)
- EPUB chapters follow the book's reading order and table of contents; ruby readings (furigana) are not read twice
- Markdown is split into chapters at `#` and `##` headings; markup, link addresses, code blocks and tables are not read aloud
- Plain text in UTF-8 or Shift_JIS, including Aozora Bunko files with their ruby and notes removed
- The window shows the book's own pages: an EPUB with its images, tables, equations and styles (and dark mode), Markdown as formatted pages with its images, code and tables, and plain text as pages of its paragraphs. Space pages through the book
- Listening is controlled from the menu bar, and goes on with the window closed (⌘P plays and pauses in the window): the book and chapter, play and skip, speed, the sleep timer, a bookmark, and the books read most recently
- Reading and listening keep the same place: scroll and Play continues from the top of the page; double-click a sentence (or choose Read Aloud from Here) to read from there; while reading aloud, the sentence is highlighted in the cover's colour and the page follows it
- Speed from 0.5× to 2.5×, previous and next sentence, previous and next chapter, a pause between chapters
- Choose the Japanese and English voices, including Enhanced and Premium ones, and hear a sample when you pick one
- Optionally, natural Japanese voices from AivisSpeech, installed from Settings and run only while you listen
- Resumes where you left off, bookmarks with notes, and a sleep timer (15, 30 or 60 minutes, or the end of the chapter)
- Quick Look: press Space on an `.epub` in Finder to see its cover, title and authors and the first ten or so pages, and Finder shows each book's cover as its icon
- Shows in Control Center's Now Playing, and works with the keyboard's media keys and AirPods
- Written in Swift and SwiftUI with Liquid Glass — no Electron, no dependencies

The interface is in English and Japanese, following the system language. Lectern opens DRM-free EPUBs only.

## Install (one line)

```sh
curl -fsSL https://raw.githubusercontent.com/yukiyuriweb/lectern/main/install.sh | bash
```

This downloads the source, builds it on your Mac, installs it to `~/Applications/Lectern.app` and launches it.
Run the same line again to update.

Requires macOS 27 or later on Apple Silicon and Xcode 27 or later.

## Build manually

```sh
git clone https://github.com/yukiyuriweb/lectern.git Lectern && cd Lectern && ./build.sh && open build/Lectern.app
```

`./build.sh` produces `build/Lectern.app`. `./build.sh --install` also copies it to `~/Applications` and relaunches it.

`swift test` runs the text-processing tests.

## Using it

| | |
| --- | --- |
| Play / Pause | Space |
| Previous / next sentence | ⌘← / ⌘→, or the keyboard's ⏮ / ⏭ keys |
| Previous / next chapter | ⌥⌘← / ⌥⌘→ |
| Slower / faster | ⌘[ / ⌘] |
| Add a bookmark | ⌘D |
| Text size | ⌘+ / ⌘− / ⌘0 |

Speech has no timeline, so skipping moves by sentence rather than by seconds, and times left are estimates from the length of the text.

## Better voices

Lectern uses the voices installed in macOS. Out of the box these are usually the compact versions, which sound robotic. The Enhanced and Premium versions are free downloads and sound much more natural:

1. Open System Settings > Accessibility > Read & Speak (Spoken Content before macOS 26).
2. Open the System Voice pop-up menu and choose Manage Voices… at the bottom.
3. Choose a language on the left, e.g. Japanese or English.
4. Click the download button next to a voice marked Enhanced or Premium, e.g. Kyoko (Premium) or Otoya (Premium) for Japanese, Ava (Premium) or Zoe (Premium) for English. Premium voices are a few hundred megabytes each.

You don't need to change the System Voice itself. Open Lectern > Settings and choose the new voice for Japanese or English; Lectern reads a sample when you pick one, and the speaker button plays it again.

Siri voices can't be used by other apps, so they don't appear in the list.

## AivisSpeech voices (optional, Japanese)

Lectern can also read Japanese with [AivisSpeech](https://aivis-project.com/), a free speech engine whose voices sound more natural than the macOS ones. It is large: about 900 MB for the engine and about 1.3 GB for the models it downloads, and it uses 1.5 GB or more of memory while running. Lectern only runs it while you listen: it starts the engine when a sentence needs an AivisSpeech voice, and stops it three minutes after reading pauses and when Lectern quits.

To install it, open Lectern > Settings and click Install AivisSpeech… under AivisSpeech. Lectern downloads AivisSpeech Engine 1.3.1 for Apple Silicon from [its GitHub releases](https://github.com/Aivis-Project/AivisSpeech-Engine/releases) (about 210 MB), checks it against the release's SHA-256, and unpacks it into `~/Library/Application Support/Lectern/AivisSpeech-Engine`. This download and the engine's first start are the only times Lectern uses the network. If the AivisSpeech app is installed in Applications instead, Lectern uses the engine inside it.

The engine then starts for the first time, which takes a few minutes: Lectern downloads two voices from AivisHub, [水巻咲](https://hub.aivis-project.com/aivm-models/55696911-05cb-4cd2-bdb9-dbc8bfe6e5c7) and [七日週](https://hub.aivis-project.com/aivm-models/baa6d55a-d751-49b8-bafb-b3a6555a100c) (Tαkoe:水巻咲 and Tαkoe:七日週, by the Tαkoe project; see [its terms](http://wedst.pj.ymhk.jp/tos.html)), and the engine downloads a language model (about 1.3 GB in all). After that it works offline. The voices are only downloaded when the Models folder has none. The AivisSpeech voices appear in the Japanese voice menu.

Lectern starts the engine with `--disable_sentry`, so it doesn't send error reports, and blocks its access to AivisHub. Otherwise the engine would send usage events and download its own two default voices again on every start. Blocking it makes a start a few seconds longer when those voices aren't there, and the engine no longer updates voices or removes ones AivisHub has withdrawn.

To add a voice, download an `.aivmx` model (e.g. from [AivisHub](https://hub.aivis-project.com/)), put it in `~/Library/Application Support/AivisSpeech-Engine/Models` (Settings > AivisSpeech > Models > Show in Finder) and click Reload Voices. Each voice has its own license; check it on the model's page.

Synthesis runs on the CPU at a little faster than real time, so Lectern prepares the next two sentences while one is playing. AivisSpeech's speed range is 0.5× to 2.0×; faster settings play at 2.0×.

To remove AivisSpeech, click Uninstall AivisSpeech… in the same place. It deletes the engine, its voices and models (`~/Library/Application Support/AivisSpeech-Engine`, kept if the AivisSpeech app is installed, since the app uses it too) and its log, and Japanese is read with the macOS voice again. By hand:

```sh
osascript -e 'quit app "Lectern"'
rm -rf ~/Library/Application\ Support/Lectern/AivisSpeech-Engine ~/Library/Application\ Support/AivisSpeech-Engine
rm -f ~/Library/Caches/Lectern/aivisspeech-engine.log
```

## Your data

| File | Contents |
| --- | --- |
| `~/Library/Application Support/Lectern/library.json` | The books and folders on this Mac |
| `~/Library/Application Support/Lectern/progress.json` | Reading positions, finished books and bookmarks, keyed by the SHA-256 of each file |
| `~/Library/Caches/Lectern/` | The extracted text and covers; rebuilt from the files when deleted |

Lectern never changes your files. Removing a book from the library keeps its progress, so adding the same file again resumes it.

`progress.json` identifies books by their content, not their location, so the same file has the same id on any device. How Lectern turns a file into chapters and sentences is specified in [docs/text-processing.md](docs/text-processing.md), with test cases in [Fixtures/text-processing](Fixtures/text-processing).

## Uninstall

```sh
osascript -e 'quit app "Lectern"'; rm -rf ~/Applications/Lectern.app
```

To also remove your library and progress (and Lectern's copy of AivisSpeech Engine):

```sh
rm -rf ~/Library/Application\ Support/Lectern ~/Library/Caches/Lectern
defaults delete local.lectern
```

If you installed AivisSpeech from Lectern, also remove its voices and models with `rm -rf ~/Library/Application\ Support/AivisSpeech-Engine` (unless the AivisSpeech app uses them).

## App icon

The icon is drawn by `scripts/make-icon.swift` each time `build.sh` runs.

## License

[MIT](LICENSE)
