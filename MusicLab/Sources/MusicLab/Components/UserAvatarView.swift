import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Circular user avatar showing the uploaded profile photo when present,
/// or an accent-tinted initial monogram fallback.
public struct UserAvatarView: View {
    public let displayName: String
    public let imageData: Data?
    public let size: CGFloat
    @Environment(\.accentOption) private var accentOption

    public init(displayName: String, imageData: Data?, size: CGFloat = 44) {
        self.displayName = displayName
        self.imageData = imageData
        self.size = size
    }

    private var initial: String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(1)).uppercased().isEmpty ? "?" : String(trimmed.prefix(1)).uppercased()
    }

    public var body: some View {
        Group {
            #if canImport(UIKit)
            if let imageData, let uiImage = UIImage(data: imageData) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                fallbackView
            }
            #else
            fallbackView
            #endif
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Theme.cardBorder, lineWidth: 0.5))
    }

    private var fallbackView: some View {
        Circle()
            .fill(accentOption.gradient)
            .overlay(
                Text(initial)
                    .font(.system(size: max(12, size * 0.42), weight: .bold))
                    .foregroundStyle(.white)
            )
    }
}
