import SwiftUI
import AppKit

struct ListeningPlaylistArtwork: View {
    let playlist: ListeningPlaylist
    var cornerRadius: CGFloat = 14
    @EnvironmentObject private var listeningStore: ListeningStore

    var body: some View {
        Group {
            if let image = listeningStore.artworkImage(for: playlist) {
                ListeningPositionedImage(image: image, position: playlist.cover.cropPosition)
            } else {
                let preset = ListeningGradientPreset.preset(for: playlist.cover.gradientID)
                LinearGradient(
                    colors: preset.colors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay(alignment: .center) {
                    if playlist.tracks.isEmpty {
                        Image(systemName: "waveform")
                            .font(.system(size: 24, weight: .light))
                            .foregroundColor(.white.opacity(0.26))
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.8)
        )
    }
}

struct ListeningFolderArtwork: View {
    let folder: ListeningFolder
    @EnvironmentObject private var listeningStore: ListeningStore

    var body: some View {
        let previews = listeningStore.coverPreviews(in: folder.id, limit: 4)
        GeometryReader { proxy in
            let outerPadding = max(10, proxy.size.width * 0.085)
            let tileSpacing = max(6, proxy.size.width * 0.055)
            let tileCorner = max(7, proxy.size.width * 0.058)

            VStack(spacing: tileSpacing) {
                HStack(spacing: tileSpacing) {
                    slotView(index: 0, previews: previews, cornerRadius: tileCorner)
                    slotView(index: 1, previews: previews, cornerRadius: tileCorner)
                }
                HStack(spacing: tileSpacing) {
                    slotView(index: 2, previews: previews, cornerRadius: tileCorner)
                    slotView(index: 3, previews: previews, cornerRadius: tileCorner)
                }
            }
            .padding(outerPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.adaptive(dark: "1A1B20", light: "E8ECF2"))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.07), lineWidth: 0.8)
            )
        }
        .aspectRatio(1, contentMode: .fit)
    }

    @ViewBuilder
    private func slotView(index: Int, previews: [ListeningPlaylist], cornerRadius: CGFloat) -> some View {
        if index < previews.count {
            ListeningPlaylistArtwork(playlist: previews[index], cornerRadius: cornerRadius)
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.adaptive(dark: "23252C", light: "DCE2EA"))
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if previews.isEmpty && index == 0 {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.tertiaryText.opacity(0.6))
                    }
                }
        }
    }
}

struct ListeningVinylArtwork: View {
    let playlist: ListeningPlaylist
    let project: Project?
    var isPlaying: Bool
    var size: CGFloat = 108
    @EnvironmentObject private var listeningStore: ListeningStore
    @EnvironmentObject private var projectArtworkStore: ProjectArtworkStore

    var body: some View {
        ZStack {
            Group {
                if let playlistImage = listeningStore.artworkImage(for: playlist) {
                    ListeningPositionedImage(image: playlistImage, position: playlist.cover.cropPosition)
                } else if let project, let projectImage = projectArtworkStore.image(for: project) {
                    ListeningPositionedImage(image: projectImage, position: projectArtworkStore.cropPosition(for: project))
                } else {
                    let preset = ListeningGradientPreset.preset(for: playlist.cover.gradientID)
                    LinearGradient(colors: preset.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(
                Circle()
                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)

            // Subtle vinyl spindle hole
            Circle()
                .fill(Color.adaptive(dark: "14161B", light: "F1F3F6"))
                .frame(width: size * 0.24, height: size * 0.24)
                .overlay(
                    Circle()
                        .stroke(Color.white.opacity(0.24), lineWidth: 1)
                )

            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.primaryText)
                .offset(x: isPlaying ? 0 : 1)
        }
        .frame(width: size, height: size)
    }
}

struct ListeningPositionedImage: View {
    let image: NSImage
    let position: ArtworkCropPosition

    var body: some View {
        GeometryReader { proxy in
            let sourceWidth = max(1, image.size.width)
            let sourceHeight = max(1, image.size.height)
            let scale = max(proxy.size.width / sourceWidth, proxy.size.height / sourceHeight)
            let renderedWidth = sourceWidth * scale
            let renderedHeight = sourceHeight * scale
            let overflowX = max(0, renderedWidth - proxy.size.width)
            let overflowY = max(0, renderedHeight - proxy.size.height)

            Image(nsImage: image)
                .resizable()
                .frame(width: renderedWidth, height: renderedHeight)
                .position(
                    x: proxy.size.width / 2 + position.horizontalBias * overflowX / 2,
                    y: proxy.size.height / 2 + position.verticalBias * overflowY / 2
                )
        }
        .clipped()
    }
}
