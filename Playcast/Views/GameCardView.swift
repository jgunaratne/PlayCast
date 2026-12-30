import PlaycastCore
import SwiftUI

/// Authenticated cover artwork view with console-colored fallback and wide PSP cover handling.
struct CoverArtView: View {
    let request: URLRequest?
    let title: String
    let platformLabel: String
    let accentColor: Color
    var cornerRadius: CGFloat = 14

    @State private var image: UIImage?
    @State private var loadedKey: String?

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [accentColor.opacity(0.95), accentColor.opacity(0.62)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay {
                if let image {
                    let ratio = image.size.height > 0 ? (image.size.width / image.size.height) : 0.72
                    if ratio > 0.9 {
                        // Square PS1 jewel-case covers and wide PSP thumbnails sit cleanly over a blurred backdrop.
                        ZStack {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .blur(radius: 16)
                                .opacity(0.55)
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                        }
                    } else {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(platformLabel.uppercased())
                            .font(.caption2.weight(.bold))
                            .tracking(0.6)
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(title)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(4)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
            )
        .task(id: request?.url?.absoluteString) {
            guard let request, let key = request.url?.absoluteString else {
                image = nil
                loadedKey = nil
                return
            }
            if loadedKey == key, image != nil { return }
            let fetched = await ImageCache.shared.image(for: request)
            if !Task.isCancelled {
                image = fetched
                loadedKey = key
            }
        }
    }

    static func color(for system: ConsoleSystem?) -> Color {
        switch system {
        case .wii: Color(red: 0.04, green: 0.49, blue: 0.64)
        case .psx: Color(red: 0.38, green: 0.41, blue: 0.45)
        case .ps2: Color(red: 0.17, green: 0.29, blue: 0.80)
        case .psp: Color(red: 0.23, green: 0.23, blue: 0.26)
        case .none: Color(red: 0.28, green: 0.34, blue: 0.46)
        }
    }

    static func color(forSlug slug: String) -> Color {
        if let sys = ConsoleSystem.fromRomMSlug(slug) {
            return color(for: sys)
        }
        switch slug.lowercased() {
        case "snes", "sfam": return Color(red: 0.42, green: 0.36, blue: 0.68)
        case "nes", "fds": return Color(red: 0.72, green: 0.18, blue: 0.20)
        case "n64": return Color(red: 0.13, green: 0.50, blue: 0.32)
        case "gba", "gbc", "gb": return Color(red: 0.30, green: 0.28, blue: 0.62)
        case "nds", "ds", "3ds": return Color(red: 0.18, green: 0.45, blue: 0.66)
        case "genesis", "megadrive", "genesis-slash-megadrive", "segacd", "32x", "saturn", "dreamcast":
            return Color(red: 0.10, green: 0.36, blue: 0.72)
        case "gamecube": return Color(red: 0.34, green: 0.24, blue: 0.64)
        case "arcade", "neogeo", "mame": return Color(red: 0.78, green: 0.40, blue: 0.10)
        default: return Color(red: 0.28, green: 0.34, blue: 0.46)
        }
    }
}

/// Reusable grid card for both Playcast games and RomM ROMs, with a crisp Backbone focus ring.
struct GameCardView: View {
    let title: String
    let subtitle: String
    let platformLabel: String
    let coverRequest: URLRequest?
    let accentColor: Color
    var badge: String? = nil
    var badgeColor: Color = .accentColor
    var isFocused: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    CoverArtView(
                        request: coverRequest,
                        title: title,
                        platformLabel: platformLabel,
                        accentColor: accentColor
                    )
                    .aspectRatio(0.74, contentMode: .fit)

                    if let badge {
                        Text(badge)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(badgeColor.opacity(0.92), in: Capsule())
                            .padding(7)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(isFocused ? Color.accentColor : .clear, lineWidth: 3)
                )
                .shadow(
                    color: isFocused ? Color.accentColor.opacity(0.45) : .black.opacity(0.12),
                    radius: isFocused ? 12 : 5,
                    y: isFocused ? 4 : 2
                )

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 2)
            }
            .scaleEffect(isFocused ? 1.035 : 1.0)
            .animation(.spring(duration: 0.2), value: isFocused)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(subtitle)")
    }
}
