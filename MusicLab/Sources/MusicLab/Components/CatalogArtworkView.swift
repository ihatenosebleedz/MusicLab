import SwiftUI

/// Rounded album, song, or playlist artwork thumbnail with an accent gradient + icon fallback.
public struct CatalogArtworkView: View {
    public let artworkUrl: String?
    public let fallbackIcon: String
    public var size: CGFloat = 50
    public var cornerRadius: CGFloat = CornerRadius.sm

    @Environment(\.accentOption) private var accentOption

    public init(
        artworkUrl: String?,
        fallbackIcon: String = "music.note",
        size: CGFloat = 50,
        cornerRadius: CGFloat = CornerRadius.sm
    ) {
        self.artworkUrl = artworkUrl
        self.fallbackIcon = fallbackIcon
        self.size = size
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        Group {
            if let artworkUrl, let url = URL(string: artworkUrl) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Theme.cardBorder, lineWidth: 0.5)
        )
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(accentOption.gradient)
            .overlay {
                Image(systemName: fallbackIcon)
                    .font(.system(size: max(14, size * 0.36), weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
            }
    }
}
