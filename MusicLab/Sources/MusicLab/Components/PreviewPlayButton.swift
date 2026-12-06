import SwiftUI

/// Compact circular play/pause button with a live 30-second progress ring for track previews.
public struct PreviewPlayButton: View {
    public let id: String
    public let title: String
    public let artistName: String
    public let artworkUrl: String?
    public let previewUrl: String?
    public var size: CGFloat = 28

    @EnvironmentObject private var previewPlayer: AudioPreviewPlayer
    @Environment(\.accentOption) private var accentOption

    public init(
        id: String,
        title: String,
        artistName: String,
        artworkUrl: String? = nil,
        previewUrl: String?,
        size: CGFloat = 28
    ) {
        self.id = id
        self.title = title
        self.artistName = artistName
        self.artworkUrl = artworkUrl
        self.previewUrl = previewUrl
        self.size = size
    }

    public var body: some View {
        if let previewUrl {
            let isCurrent = previewPlayer.isCurrent(id: id)
            let isPlaying = previewPlayer.isPlaying(id: id)
            let isLoading = previewPlayer.isLoading(id: id)

            Button {
                previewPlayer.togglePlay(
                    id: id,
                    title: title,
                    artistName: artistName,
                    artworkUrl: artworkUrl,
                    previewUrlString: previewUrl
                )
            } label: {
                ZStack {
                    Circle()
                        .fill(isCurrent ? accentOption.color.opacity(0.14) : Color.secondary.opacity(0.12))

                    if isCurrent {
                        Circle()
                            .stroke(accentOption.color.opacity(0.22), lineWidth: 2)

                        Circle()
                            .trim(from: 0, to: previewPlayer.progress)
                            .stroke(
                                accentOption.color,
                                style: StrokeStyle(lineWidth: 2, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.15), value: previewPlayer.progress)
                    }

                    if isLoading {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(accentOption.color)
                    } else {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: size * 0.42, weight: .semibold))
                            .foregroundStyle(isCurrent ? accentOption.color : Theme.textSecondary)
                            .offset(x: isPlaying ? 0 : 1)
                    }
                }
                .frame(width: size, height: size)
                .contentShape(Circle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(
                isPlaying
                    ? "Pause preview of \(title)"
                    : "Play 30-second preview of \(title)"
            )
        }
    }
}
