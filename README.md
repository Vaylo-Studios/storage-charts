# Storage Charts

A macOS app from Vaylo Studios that lives in the notch. Hover the notch (or the top center of the screen on Macs without one) and it opens into a chart of everything on your disk. Click a slice to drill into it, and clear what you do not need in one click.

## Features

- Opens from the notch, the way the Dynamic Island does on iPhone. Works on Macs without a notch too.
- Four chart styles: donut, sunburst, treemap and bars.
- Click any slice to drill into it. A breadcrumb and back button take you up again.
- Move anything to the Trash in one click, with undo. Delete Immediately is there too, with a confirmation.
- Overview, the first screen, splits the whole disk into plain areas (build files, caches, simulators, Android, AI models, apps, app data, media, Downloads, iCloud, Mail, system) with the size of each, what it is, how to cut it down, and the biggest items inside. Build files and caches, which rebuild on their own, clear in one click, and everything goes to the Trash so it can be undone.
- Notes on any file or folder, saved locally, so you remember why that 40 GB folder is there.
- Shows System Data (snapshots, swap, purgeable space) as its own slice, so the total matches what macOS reports.
- Protects the folders macOS and your account depend on. They are locked in the UI.

## Requirements

- macOS 14 Sonoma or later
- Full Disk Access, so the scan can see every folder. The app links straight to the right Settings pane.

## Build

```sh
brew install xcodegen
xcodegen
xcodebuild -project StorageCharts.xcodeproj -scheme StorageCharts -configuration Release build
```

Or open `StorageCharts.xcodeproj` in Xcode and run.

Launch arguments for development: `--expanded` opens the panel right away, and `--scope home` scans your home folder instead of the whole disk.

## Privacy

Storage Charts makes no network requests. Notes are stored in `~/Library/Application Support/Storage Charts/notes.json`.

## License

MIT. Copyright 2026 Vaylo Studios.
