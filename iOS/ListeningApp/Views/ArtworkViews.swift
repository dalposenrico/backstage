import SwiftUI

struct CoverArtworkView: View {
    let playlist: ListeningSyncPlaylist
    var cornerRadius: CGFloat = 14
    @EnvironmentObject private var libraryStore: LibraryStore

    var body: some View {
        Group {
            if let uiImage = libraryStore.artworkImage(for: playlist) {
                GeometryReader { proxy in
                    let srcW = max(1, uiImage.size.width)
                    let srcH = max(1, uiImage.size.height)
                    let scale = max(proxy.size.width / srcW, proxy.size.height / srcH)
                    let rw = srcW * scale
                    let rh = srcH * scale
                    let overflowX = max(0, rw - proxy.size.width)
                    let overflowY = max(0, rh - proxy.size.height)
                    let bias = CropBias.forPosition(playlist.cover.cropPosition)

                    Image(uiImage: uiImage)
                        .resizable()
                        .frame(width: rw, height: rh)
                        .position(
                            x: proxy.size.width / 2 + bias.x * overflowX / 2,
                            y: proxy.size.height / 2 + bias.y * overflowY / 2
                        )
                }
                .clipped()
            } else {
                let preset = ListeningGradientPreset.preset(for: playlist.cover.gradientID)
                LinearGradient(
                    colors: preset.colors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay {
                    if playlist.tracks.isEmpty {
                        Image(systemName: "waveform")
                            .font(.system(size: 22, weight: .light))
                            .foregroundStyle(.white.opacity(0.28))
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.gvBorder, lineWidth: 0.8)
        )
    }
}

struct FolderArtworkView: View {
    let folder: ListeningSyncFolder
    @EnvironmentObject private var libraryStore: LibraryStore

    var body: some View {
        let previews = libraryStore.coverPreviews(in: folder.id, limit: 4)
        GeometryReader { proxy in
            let pad = max(8, proxy.size.width * 0.08)
            let gap = max(5, proxy.size.width * 0.05)
            let r = max(6, proxy.size.width * 0.055)

            VStack(spacing: gap) {
                HStack(spacing: gap) {
                    slot(0, previews: previews, cornerRadius: r)
                    slot(1, previews: previews, cornerRadius: r)
                }
                HStack(spacing: gap) {
                    slot(2, previews: previews, cornerRadius: r)
                    slot(3, previews: previews, cornerRadius: r)
                }
            }
            .padding(pad)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.gvSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.gvBorder, lineWidth: 0.8)
            )
        }
        .aspectRatio(1, contentMode: .fit)
    }

    @ViewBuilder
    private func slot(_ index: Int, previews: [ListeningSyncPlaylist], cornerRadius: CGFloat) -> some View {
        if index < previews.count {
            CoverArtworkView(playlist: previews[index], cornerRadius: cornerRadius)
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.gvElevated)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if previews.isEmpty && index == 0 {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary.opacity(0.6))
                    }
                }
        }
    }
}
