# Multitool

A free Mac app with 96 small tools in one window: compress a video, blur faces, redact a PDF, clean up audio, find duplicate files, and more. Your files are processed on your Mac. There is no account, no tracking and no server behind the app.

## Install

1. Download `Multitool-1.0.zip` from the [latest release](https://github.com/lqoro/multitool/releases/latest) and open it.
2. Move `Multitool.app` to your Applications folder.

macOS asks before a tool uses something private, such as your Downloads folder, microphone or screen. You can say no and still use the other tools.

## What is inside

| Section | Tools | Examples |
|---|---|---|
| Video | 15 | Compress, trim, crop, merge, burn in subtitles, video to GIF, record screen |
| Audio | 5 | Clean up, trim, convert, record, extract from video |
| Images | 11 | Remove background, blur faces, remove location data, compress, convert, annotate |
| Docs | 23 | Redact, sign, merge, split and compress PDFs, make scans searchable, convert Word and Markdown |
| Text & Speech | 9 | Transcribe, summarize, translate, extract text from pictures, text to speech |
| Files | 5 | Batch rename, find duplicates, zip and unzip, QR codes |
| Mac | 16 | Storage explorer, battery health, uninstall apps, keep awake, external display control |
| Developer | 12 | JSON, Base64, hashes, JWT, regex, diff, timestamps, clean links |

File tools save a new copy, by default in `Downloads/Multitool`, and never overwrite the original. A few tools act on the files themselves because that is their job: Batch Rename changes names, Organize Downloads can move files if you choose that, and Find Duplicates, Storage Explorer and Uninstall App move what you select to the Trash.

## Requirements

- macOS 15 or later
- A Mac with Apple silicon (M1 or later)

Some tools use other free programs. The app tells you when one is missing.

| Program | Needed for | Install |
|---|---|---|
| FFmpeg | Every Video tool except Record Screen; Clean Up, Trim, Extract and Convert Audio; saving Text to Speech as MP3 | `brew install ffmpeg` |
| yt-dlp | Download Video (as well as FFmpeg) | `brew install yt-dlp` |
| Keynote or LibreOffice | PowerPoint to PDF | App Store or libreoffice.org |
| Numbers or LibreOffice | Excel to PDF (CSV and TSV work without them) | App Store or libreoffice.org |
| cwebp | Saving WebP images, unless your FFmpeg can do it | `brew install webp` |

Summaries and answers read best with Apple Intelligence turned on (macOS 26 or later). Without it, those tools use a simpler method that picks out sentences.

## What uses the internet

No tool uploads your files to a server. These features do go online, only when you use them:

| Feature | What is sent |
|---|---|
| Download Video | The link you paste goes to that site, through yt-dlp |
| Web Page to PDF | A normal page visit to the address you enter, or to the address inside a .webloc file |
| Markdown to PDF | If your Markdown links to pictures or other web content, that content is loaded from its sites |
| Coordinate Picker | The map area you view, points you click on the map, your location if you click My Location, and the places, coordinates and addresses you search for or paste into its batch box, go to Apple Maps |
| Media Info, "Open Location in Maps" | The video's recorded location goes to Apple Maps, if you click the button |
| Network Speed Test | Test data to Apple's servers, with the test built into macOS |
| Transcribe, Translate | macOS may download a language from Apple the first time. Your audio and text stay on the Mac. Apple may collect usage statistics about its translation feature, not your text |
| Fix "App Is Damaged" | macOS may check the app's signature with Apple |
| QR Code, "Open Link" | Opens the link from the code in your browser |
| Install buttons for FFmpeg and yt-dlp | Homebrew downloads the program |

Two things to know: images that Organize Downloads adds to Photos will sync to your iCloud if you have iCloud Photos turned on. The same goes for results saved in a folder that you sync with iCloud Drive or another service.

## Build it yourself

You need Xcode 26 or later.

    swift test                   # run the tests (some need FFmpeg)
    scripts/bundle.sh            # makes build/Multitool.app
    scripts/bundle.sh --install  # also copies it to /Applications

It is written in Swift and SwiftUI, without third-party packages. Each section lives in its own module in `Sources`.

The app is not sandboxed, because tools such as Storage Explorer, Uninstall App and Batch Rename need to reach the files you point them at.

## License

[MIT](LICENSE). FFmpeg, yt-dlp, LibreOffice and the other programs above are separate projects with their own licenses and are not included.
