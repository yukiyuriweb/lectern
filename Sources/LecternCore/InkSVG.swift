import Foundation

/// Black-and-grey SVG images, from Quire.
public enum InkSVG {
    private static let colorPattern = try! NSRegularExpression(
        pattern: #"(?:fill|stroke|stop-color|flood-color|color)\s*[:=]\s*["']?\s*([^;"'}>]+)"#, options: [.caseInsensitive])
    private static let rgbPattern = try! NSRegularExpression(pattern: #"^rgba?\(\s*([\d.]+)(%?)\s*,\s*([\d.]+)%?\s*,\s*([\d.]+)%?"#)

    /// No embedded raster image, and every colour it names is black, white, grey or the text colour:
    /// e.g. an equation converted from a PDF. Dark mode inverts these rather than putting them on white.
    public static func isInkOnly(_ svg: String) -> Bool {
        if svg.contains("<image") { return false }
        let range = NSRange(svg.startIndex..., in: svg)
        return colorPattern.matches(in: svg, range: range).allSatisfy { match in
            isAchromatic(String(svg[Range(match.range(at: 1), in: svg)!]).trimmingCharacters(in: .whitespaces).lowercased())
        }
    }

    private static func isAchromatic(_ color: String) -> Bool {
        let named: Set = ["none", "currentcolor", "inherit", "transparent", "black", "white", "gray", "grey", "silver"]
        if named.contains(color) || color.hasPrefix("url(") { return true }
        var channels: [Double] = []
        if color.hasPrefix("#") {
            var hex = String(color.dropFirst().prefix(6))
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard hex.count == 6, let value = Int(hex, radix: 16) else { return false }
            channels = [value >> 16 & 0xff, value >> 8 & 0xff, value & 0xff].map { Double($0) / 255 }
        } else if let match = rgbPattern.firstMatch(in: color, range: NSRange(color.startIndex..., in: color)) {
            let scale = color[Range(match.range(at: 2), in: color)!] == "%" ? 100.0 : 255.0
            channels = [1, 3, 4].compactMap { Double(color[Range(match.range(at: $0), in: color)!]).map { $0 / scale } }
        }
        guard channels.count == 3 else { return false }
        return channels.max()! - channels.min()! < 0.05
    }
}
