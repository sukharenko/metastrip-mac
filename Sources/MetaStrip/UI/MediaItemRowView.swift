import SwiftUI

struct MediaItemRowView: View {
    let item: MediaFileItem
    let onOverwrite: () -> Void
    let onSaveCopy: () -> Void
    let onSaveToPhotos: () -> Void
    let onSaveToFolder: () -> Void
    let onRemove: () -> Void
    let onReveal: (URL) -> Void
    let onOpenMaps: (GeoCoordinate) -> Void

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 14) {
                thumbnailView

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.fileName)
                            .font(.system(.headline, design: .default))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if item.isFromApplePhotos {
                            Label("Photos", systemImage: "photo.on.rectangle.angled")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.blue)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.blue.opacity(0.14), in: Capsule())
                        }

                        Spacer(minLength: 4)
                    }

                    // Always-visible basic specs: format, dimensions, aspect ratio, color model/profile, file size
                    basicSpecsRowView

                    metadataHighlightsView

                    statusLineView
                }

                Spacer(minLength: 8)

                actionButtonsView
            }

            if isExpanded && !item.report.allTags.isEmpty {
                Divider()
                    .opacity(0.4)
                allTagsTableView
            }
        }
        .padding(14)
        // Per Liquid Glass guidelines: no .glassEffect inside ScrollView rows.
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.quaternary.opacity(0.45))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
    }

    private var borderColor: Color {
        if item.report.hasAIMetadata {
            return Color.orange.opacity(0.35)
        }
        if case .overwritten = item.status {
            return Color.green.opacity(0.35)
        }
        if case .savedToPhotos = item.status {
            return Color.green.opacity(0.35)
        }
        return Color.primary.opacity(0.08)
    }

    // MARK: - Thumbnail

    private var thumbnailView: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let thumb = item.thumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Color.secondary.opacity(0.15)
                        Image(systemName: item.kind == .video ? "film" : "photo")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.primary.opacity(0.1), lineWidth: 0.75)
            )

            if item.kind == .video {
                Image(systemName: "play.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(4)
                    .background(.black.opacity(0.65), in: Circle())
                    .padding(4)
            } else if case .overwritten = item.status {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.green)
                    .background(.white, in: Circle())
                    .offset(x: 4, y: 4)
            }
        }
        .onTapGesture {
            onReveal(item.url)
        }
        .help("Click to reveal in Finder")
    }

    // MARK: - Basic Specs (Always Visible)

    private var basicSpecsRowView: some View {
        HStack(spacing: 6) {
            ForEach(Array(item.basicSpecItems.enumerated()), id: \.offset) { index, spec in
                if index > 0 {
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Text(spec)
                    .font(index == 0 ? .system(.caption2, design: .monospaced).weight(.semibold) : .caption)
                    .foregroundStyle(index == 0 ? Color.primary.opacity(0.85) : Color.secondary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Metadata Highlights (AI, Location, Camera/Software)

    private var metadataHighlightsView: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !item.report.hasAnyMetadata {
                Label("Clean — no EXIF, GPS, or AI metadata found", systemImage: "checkmark.shield.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            } else {
                // 1. AI Generator highlight (primary focus)
                if let aiSummary = item.report.aiSummary {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.caption.weight(.semibold))
                        Text("AI: \(aiSummary)")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.orange.opacity(0.14), in: Capsule())
                }

                // 2. GPS / Location highlight
                if let locSummary = item.report.locationSummary {
                    HStack(spacing: 6) {
                        Image(systemName: "location.fill")
                            .font(.caption2)
                        Text(locSummary)
                            .font(.caption)
                            .lineLimit(1)
                        if let coord = item.report.location {
                            Button {
                                onOpenMaps(coord)
                            } label: {
                                Image(systemName: "arrow.up.right.square")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .help("Open coordinates in Apple Maps")
                        }
                    }
                    .foregroundStyle(.pink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.pink.opacity(0.12), in: Capsule())
                }

                // 3. Camera / Device & Software
                HStack(spacing: 12) {
                    if let camera = item.report.cameraSummary {
                        Label(camera, systemImage: "camera.fill")
                            .font(.caption)
                            .foregroundStyle(.primary.opacity(0.85))
                            .lineLimit(1)
                    }
                    if let software = item.report.softwareSummary {
                        Label(software, systemImage: "wrench.and.screwdriver")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let date = item.report.capturedDate, item.report.cameraSummary == nil {
                        Label(date, systemImage: "calendar")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                // Expandable tag inspector
                if !item.report.allTags.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                            Text("\(item.report.allTags.count) metadata tag\(item.report.allTags.count == 1 ? "" : "s")")
                                .font(.caption2)
                        }
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 1)
                }
            }
        }
    }

    // MARK: - Status Line

    @ViewBuilder
    private var statusLineView: some View {
        switch item.status {
        case .idle:
            EmptyView()
        case .processing:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Stripping metadata…")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        case .overwritten:
            Label("Overwritten cleanly", systemImage: "checkmark.circle.fill")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.green)
        case .savedToPhotos:
            Label("Saved clean copy back to Apple Photos", systemImage: "checkmark.circle.fill")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.green)
        case .photosPermissionDenied:
            HStack(spacing: 6) {
                Label("Photos permission required.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                Button("Open Settings") {
                    PhotosLibrarySaver.openPhotosPrivacySettings()
                }
                .font(.caption2)
                .buttonStyle(.link)
            }
        case let .savedCopy(copyURL, fellBackToJPEG):
            HStack(spacing: 6) {
                Label(
                    fellBackToJPEG
                        ? "Saved \(copyURL.lastPathComponent) (JPEG)"
                        : "Saved \(copyURL.lastPathComponent)",
                    systemImage: "doc.badge.checkmark"
                )
                .font(.caption2.weight(.medium))
                .foregroundStyle(.green)
                .lineLimit(1)

                Button("Reveal") {
                    onReveal(copyURL)
                }
                .font(.caption2)
                .buttonStyle(.link)
            }
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(.red)
                .lineLimit(2)
        }
    }

    // MARK: - Per-Item Action Buttons

    private var actionButtonsView: some View {
        HStack(spacing: 6) {
            if item.isFromApplePhotos {
                Button("Save back to Photos") {
                    onSaveToPhotos()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(item.status == .processing)
                .help("Strip metadata and save a brand-new clean copy to Apple Photos (does not overwrite original)")

                Button("Save to Folder") {
                    onSaveToFolder()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(item.status == .processing)
                .help("Strip metadata and choose a folder to save the '-clean' copy")
            } else {
                Button("Overwrite") {
                    onOverwrite()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(item.status == .processing || !item.canOverwriteInOriginalFormat)
                .help(
                    item.canOverwriteInOriginalFormat
                        ? "Strip metadata and overwrite original file"
                        : "\(item.formatLabel) cannot be overwritten directly — use Save Copy to export as JPEG"
                )

                Button("Save Copy") {
                    onSaveCopy()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(item.status == .processing)
                .help(
                    item.canOverwriteInOriginalFormat
                        ? "Strip metadata and save as a new '-clean' file"
                        : "Strip metadata and save as a new '-clean.jpg' file"
                )
            }

            Button {
                onRemove()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("Remove from list")
        }
    }

    // MARK: - Expanded Tag Table

    private var allTagsTableView: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(item.report.allTags) { tag in
                HStack(alignment: .top, spacing: 8) {
                    Text(tag.source)
                        .font(.system(.caption2, design: .monospaced).weight(.semibold))
                        .foregroundStyle(color(for: tag.category))
                        .frame(width: 66, alignment: .leading)

                    Text(tag.key)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 145, alignment: .leading)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(tag.value)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.9))
                        .textSelection(.enabled)
                        .lineLimit(3)

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
            }
        }
        .padding(10)
        .background(.background.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func color(for category: MetadataCategory) -> Color {
        switch category {
        case .aiGenerator: return .orange
        case .location: return .pink
        case .camera: return .cyan
        case .software: return .purple
        case .dates: return .blue
        case .other: return .secondary
        }
    }
}
