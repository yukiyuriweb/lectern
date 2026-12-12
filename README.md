# Lectern

A native macOS app that reads your own ebooks and documents aloud, like an audiobook, with the voices built into macOS.

Add EPUB, Markdown and plain text files, press play, and Lectern reads them one sentence at a time while the reader follows along. Everything happens on your Mac: there is no account, no network access and no cost.

- A library with covers, progress and estimated time left; filter by unread, reading and finished, and search by title or author
- Add files by dragging them in or with File > Add Books; add a folder and Lectern picks up new books in it each time it opens (manage folders in Settings)
- EPUB chapters follow the book's reading order and table of contents; ruby readings (furigana) are not read twice
- Markdown is split into chapters at `#` and `##` headings; markup, link addresses, code blocks and tables are not read aloud
- Plain text in UTF-8 or Shift_JIS, including Aozora Bunko files with their ruby and notes removed
- The window shows the book's own pages: an EPUB with its images, tables, equations and styles (and dark mode), Markdown as formatted pages with its images, code and tables, and plain text as pages of its paragraphs. Space pages through the book
- Listening is controlled from the menu bar, and goes on with the window closed (⌘P plays and pauses in the window): the book and chapter, play and skip, speed, the sleep timer, a bookmark, and the books read most recently
- Reading and listening keep the same place: scroll and Play continues from the top of the page; double-click a sentence (or choose Read Aloud from Here) to read from there; while reading aloud, the sentence is highlighted in the cover's colour and the page follows it
- Speed from 0.5× to 2.5×, previous and next sentence, previous and next chapter, a pause between chapters
- Choose the Japanese and English voices, including Enhanced and Premium ones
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

Requires macOS 26 or later on Apple Silicon and the Xcode Command Line Tools (`xcode-select --install`).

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

More voices can be added in System Settings > Accessibility > Read & Speak > System Voice > Manage Voices; choose them in Lectern's Settings.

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

To also remove your library and progress:

```sh
rm -rf ~/Library/Application\ Support/Lectern ~/Library/Caches/Lectern
defaults delete local.lectern
```

## App icon

The icon is drawn by `scripts/make-icon.swift` each time `build.sh` runs.

## License

[MIT](LICENSE)
