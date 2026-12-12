import AppKit
import SwiftUI

/// Book covers: the image an EPUB carries, or one drawn from the title and author.
enum Covers {
    private static let cache = NSCache<NSString, NSImage>()

    static func fileImage(for item: LibraryItem) -> NSImage? {
        guard let file = item.coverFile else { return nil }
        let key = "\(item.id)/\(file)" as NSString
        if let image = cache.object(forKey: key) { return image }
        guard let image = NSImage(contentsOf: Storage.cacheDirectory(for: item.id).appending(path: file)) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }

    /// The cover as an image, e.g. for Now Playing.
    static func image(for item: LibraryItem, size: CGFloat) -> NSImage {
        if let image = fileImage(for: item) { return image }
        let renderer = ImageRenderer(content: GeneratedCover(item: item).frame(width: size * 2 / 3, height: size))
        renderer.scale = 2
        return renderer.nsImage ?? NSImage()
    }

    /// The book's accent: the cover's main colour, or the generated cover's.
    static func tint(for item: LibraryItem?) -> Color {
        guard let item else { return .accentColor }
        if let hex = item.tint, let color = Color(hex: hex) { return color }
        return Color(hue: hue(for: item.id), saturation: 0.55, brightness: 0.75)
    }

    /// A stable hue from the book's id.
    static func hue(for id: String) -> Double {
        Double(Int(id.prefix(4), radix: 16) ?? 0) / 65535
    }
}

struct CoverView: View {
    let item: LibraryItem

    var body: some View {
        Group {
            if let image = Covers.fileImage(for: item) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                GeneratedCover(item: item)
            }
        }
        .aspectRatio(2 / 3, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.primary.opacity(0.1)))
    }
}

/// A typographic cover for books without one: the title and author on a colour picked from the book's id.
struct GeneratedCover: View {
    let item: LibraryItem

    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let hue = Covers.hue(for: item.id)
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(hue: hue, saturation: 0.5, brightness: 0.62),
                                        Color(hue: hue, saturation: 0.65, brightness: 0.38)],
                               startPoint: .top, endPoint: .bottom)
                Rectangle().fill(.white.opacity(0.18)).frame(width: max(1, w * 0.03)).padding(.leading, w * 0.06)
                VStack(alignment: .leading, spacing: w * 0.05) {
                    Text(item.title)
                        .font(.system(size: w * 0.13, weight: .bold, design: .serif))
                        .lineLimit(6)
                        .minimumScaleFactor(0.5)
                    Spacer(minLength: 0)
                    if !item.authors.isEmpty {
                        Text(item.authorLine)
                            .font(.system(size: w * 0.075, weight: .medium))
                            .lineLimit(2)
                            .opacity(0.85)
                    }
                }
                .foregroundStyle(.white)
                .padding(.leading, w * 0.16)
                .padding([.top, .trailing, .bottom], w * 0.1)
            }
        }
    }
}

extension Color {
    init?(hex: String) {
        guard hex.hasPrefix("#"), let value = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}
