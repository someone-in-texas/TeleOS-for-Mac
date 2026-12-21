import CartridgeKit
import SwiftUI

/// No shop artwork, theme, custom links or pointer actions on a controller
/// consent. Only the controller that opened it can move to Install and agree.
struct ShopConsentScreen: View {
    let prompt: ControllerPrompt
    let l: Layout
    private let accent = Color(red: 0.49, green: 0.96, blue: 0.94)
    private let ink = Color(red: 0.025, green: 0.067, blue: 0.15)

    var body: some View {
        let review = prompt.review
        let revision = review.receipt.revision
        return ZStack {
            ink
            VStack(alignment: .leading, spacing: 23) {
                HStack {
                    Label("TeleOS", systemImage: "lock.shield.fill").foregroundStyle(accent)
                    Spacer()
                    Label("Player \(prompt.player + 1)", systemImage: "gamecontroller.fill")
                }.font(.system(size: 24, weight: .bold, design: .rounded))
                if let page = prompt.detailsPage {
                    HStack {
                        Text("Approved sources").font(.system(size: 42, weight: .bold, design: .rounded))
                        Spacer()
                        Text("\(page + 1) / \(prompt.pageCount)").monospacedDigit()
                    }
                    VStack(alignment: .leading, spacing: 11) {
                        let lines = prompt.lines
                        ForEach(Array(lines.indices.dropFirst(page * 11).prefix(11)), id: \.self) { i in
                            Text(verbatim: lines[i])
                                .font(.system(size: 21, weight: .medium, design: .monospaced))
                                .lineLimit(1).minimumScaleFactor(0.57)
                        }
                    }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 24))
                    Spacer(minLength: 8)
                    Text("← →   Page      B   Cancel      X   Return to confirmation").foregroundStyle(Color.mist)
                } else {
                    Text(review.kind == .game ? "Install this game?" : "Install this controller profile?")
                        .font(.system(size: 46, weight: .bold, design: .rounded))
                    VStack(alignment: .leading, spacing: 15) {
                        HStack(spacing: 17) {
                            Text(verbatim: prompt.title).font(.system(size: 32, weight: .bold, design: .rounded))
                                .lineLimit(2).minimumScaleFactor(0.72)
                            Text(verbatim: "v" + review.version).foregroundStyle(accent).lineLimit(1)
                        }
                        line("Package", review.identifier)
                        line(
                            "Source",
                            revision.source.slug + (review.receipt.pin?.subdirectory.map { "/" + $0 } ?? ""))
                        line("Commit", revision.commit)
                        line("Shop", review.shop.revision.source.slug + "  ·  " + review.shop.revision.short)
                    }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 24))
                    Label(
                        review.kind == .controller
                            ? "Only the mapping is copied. It can change your controls."
                            : (review.network
                                ? "This game runs code when opened and requests HTTPS access."
                                : "This game runs code when opened and plays offline."),
                        systemImage: review.network ? "network" : "info.circle"
                    )
                    .foregroundStyle(Color.mist)
                    Spacer(minLength: 8)
                    HStack(spacing: 25) {
                        choice("Cancel", active: !prompt.choseInstall)
                        choice("Install", active: prompt.choseInstall)
                        Spacer()
                        Text("X   Sources      ← →   Choose      B   Back      A   Select").foregroundStyle(
                            Color.mist)
                    }
                }
            }
            .font(.system(size: 22, weight: .semibold, design: .rounded))
            .foregroundStyle(.white).frame(width: 1100, height: 640)
            .scaleEffect(l.s).frame(width: l.w, height: l.h)
        }.frame(width: l.w, height: l.h).clipped().allowsHitTesting(false)
    }

    func line(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 18) {
            Text(key).foregroundStyle(Color.mist).frame(width: 122, alignment: .leading)
            Text(verbatim: value).font(.system(size: 20, weight: .medium, design: .monospaced))
                .lineLimit(1).minimumScaleFactor(0.74).truncationMode(.middle)
        }.accessibilityElement(children: .combine)
    }

    func choice(_ text: String, active: Bool) -> some View {
        Text(text).font(.system(size: 25, weight: .bold, design: .rounded))
            .frame(width: 218, height: 65).foregroundStyle(active ? ink : Color.white)
            .background(active ? accent : Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))
            .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}
