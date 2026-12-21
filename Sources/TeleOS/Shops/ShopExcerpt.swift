import AppKit
import CoreText
import SwiftUI

/// Prefer complete sentences, then complete words, in a short preview.
/// Core Text measures the actual rounded face, including the ellipsis.
/// The About reader always has the full text.
struct ShopExcerpt: View {
    let text: String
    let size: CGFloat
    let width: CGFloat
    let lines: Int

    var body: some View {
        let versions = excerpts()
        ViewThatFits(in: .vertical) {
            ForEach(versions.reversed(), id: \.self) { copy in
                Text(verbatim: copy)
                    .font(.system(size: size, weight: .medium, design: .rounded))
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    .frame(width: width, alignment: .leading)
            }
        }.accessibilityLabel(text)
    }

    func excerpts() -> [String] {
        let system = NSFont.systemFont(ofSize: size, weight: .medium)
        let font =
            system.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? system
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let string = NSAttributedString(string: value, attributes: [.font: font])
        let printer = CTTypesetterCreateWithAttributedString(string)
        let ellipsis = ("…" as NSString).size(withAttributes: [.font: font]).width
        var start = 0
        var result = [String]()
        for _ in 0..<lines {
            let advance = CTTypesetterSuggestLineBreak(printer, start, width - 2)
            if start + advance >= string.length {
                if !value.isEmpty { result.append(value) }
                break
            }
            let count = start + CTTypesetterSuggestLineBreak(printer, start, width - ellipsis - 4)
            guard advance > 0, let range = Range(NSRange(location: 0, length: count), in: value) else { break }
            var segment = String(value[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let end = segment.lastIndex(where: { ".?!。？！".contains($0) }),
                segment.distance(from: end, to: segment.endIndex) <= 28
            {
                segment = String(segment[...end])
            } else {
                while let last = segment.last, ",:;–— ".contains(last) { segment.removeLast() }
                segment += "…"
            }
            if result.last != segment { result.append(segment) }
            start += advance
        }
        return result
    }
}
