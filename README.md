# Multitool

A native macOS app (SwiftUI, Swift Package) that bundles many small tools in one window: dev, text, image, audio, video, PDF, document conversion, file and Mac utilities.

## Build
Requires macOS 15+, Apple silicon, Swift 6.

    swift build -c release
    scripts/bundle.sh            # builds build/Multitool.app (ad-hoc signed)
    swift test

Video and audio tools use `ffmpeg` / `ffprobe` (and `yt-dlp` for downloads) when installed, for example via Homebrew. The app tells you when one is missing.

Nothing is sandboxed. Originals are never overwritten, and removed files go to the Trash.
