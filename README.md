# MetaStrip

A native macOS utility with a Liquid Glass interface for inspecting and stripping EXIF, GPS location, camera, and AI-generator metadata from photos and videos.

## Download

- **macOS (Free & Open Source)**: Browse signed & notarized Universal releases (`arm64` + `x86_64`) on the [Releases page](https://github.com/sukharenko/metastrip-mac/releases).
- **iPhone & iPad**: Available on the [App Store](https://apps.apple.com/app/id6852450952).

## Features

- **Drag & Drop (Finder + Apple Photos)** — drop one or multiple photos, videos, or folders from Finder, open via `⌘O`, drop onto the Dock icon, or drag directly from **Apple Photos** (file promises supported).
- **Apple Photos Workflow** — items dragged from Apple Photos are detected automatically and offer **Save back to Photos** (adds a clean copy without overwriting the original) and **Save to Folder** (choose destination folder).
- **Wide Format Support** — HEIC, HEIF, JPEG, PNG, WebP, TIFF, GIF, BMP, AVIF, RAW (DNG/CR2/NEF/ARW), plus MP4, MOV, and M4V videos.
- **Always-Visible Basic Specs** — immediately displays format, visual dimensions (EXIF-orientation aware), aspect ratio (`4:3`, `16:9`, `1:1`, etc.), color model/profile (`RGB · Display P3`, `RGBA · sRGB`, `CMYK`, `16-bit`, `HEVC · Rec.709`), and file size right in the list.
- **AI Generator Detection** — highlights AI provenance across C2PA / Content Credentials (`jumb` / `caBX`), IPTC/XMP `DigitalSourceType`, PNG `tEXt`/`iTXt`/`zTXt` chunks (Automatic1111, ComfyUI `prompt`/`workflow`, NovelAI, InvokeAI, SwarmUI, Midjourney), and EXIF/QuickTime tags (OpenAI / ChatGPT / DALL-E / Sora, Google AI / Imagen / Gemini / Veo, Adobe Firefly, Midjourney, Flux, Runway, Kling, etc.).
- **Location & Camera Inspection** — highlights GPS coordinates (with one-click Apple Maps preview), camera make/model/lens, software, and an expandable full tag inspector.
- **Two Clean Actions per File & Batch** — **Overwrite** in place or **Save Copy** with a `-clean` suffix (automatically falls back to `.jpg` when the original format is read-only, such as WebP or RAW).
- **Lossless Video Stripping** — remuxes MP4/MOV/M4V tracks via `AVAssetReader`/`AVAssetWriter` passthrough with zero re-encoding and zero container metadata.
- **100% Local & Native** — zero third-party dependencies, zero network calls.

## Building Locally

Requirements: macOS 14.0+ (native Liquid Glass on macOS 26+) and Xcode 16+.

```bash
# Regenerate Xcode project if project.yml changed
xcodegen generate

# Build
xcodebuild -project MetaStrip.xcodeproj -scheme MetaStrip -configuration Debug build

# Run unit tests
xcodebuild -project MetaStrip.xcodeproj -scheme MetaStrip test
```

## Code Signing & Notarization

No Apple Developer Team IDs, certificates, or API keys are committed to this repository.

1. Store your Apple Notary credentials in macOS Keychain:
   ```bash
   xcrun notarytool store-credentials "My-Notary-Profile" \
     --apple-id "you@example.com" \
     --team-id "YOUR_TEAM_ID" \
     --password "app-specific-password"
   ```
2. Copy `.env.example` to `.env` (gitignored) and set `METASTRIP_NOTARY_PROFILE` (and optionally `METASTRIP_SIGN_IDENTITY`).
3. Run the release pipeline:
   ```bash
   ./scripts/release.sh
   ```

This runs tests, builds a Universal Binary (`arm64` + `x86_64`), deep-signs with Hardened Runtime, creates `dist/MetaStrip-<version>.dmg`, notarizes, and staples it.

## License

MIT — Copyright © 2026 [Yevgen 'Scorp' Sukharenko](https://sukharenko.com). See [LICENSE](LICENSE).
