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
        if let review = prompt.move {
            sourceConfirmation(review)
        } else if prompt.decision.sourceReview != nil {
            ZStack {
                ink
                VStack(spacing: 22) {
                    ProgressView().controlSize(.large)
                    Text("Checking both sources…").font(.title)
                    Text("B   Cancel").foregroundStyle(Color.mist)
                }.foregroundStyle(.white)
            }.frame(width: l.w, height: l.h).allowsHitTesting(false)
        } else if let game = prompt.decision.trustedGame {
            gameConfirmation(game)
        } else if let review = prompt.review {
            approvedVersion(review)
        }
    }

    private func sourceConfirmation(_ review: ShopSourceReview) -> some View {
        let change = review.offer.change
        func location(_ point: ShopEndpoint) -> String {
            point.source.slug + "  ·  " + (point.subdirectory ?? "Repository root")
        }
        return ZStack {
            ink
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Label("TeleOS", systemImage: "lock.shield.fill").foregroundStyle(accent)
                    Spacer()
                    Label("Player \(prompt.player + 1)", systemImage: "gamecontroller.fill")
                }
                if let page = prompt.detailsPage {
                    HStack {
                        Text("Source details").font(.system(size: 40, weight: .bold, design: .rounded))
                        Spacer()
                        Text("\(page + 1) / \(prompt.pageCount)").monospacedDigit()
                    }
                    let lines = prompt.lines
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(lines.indices.dropFirst(page * 11).prefix(11)), id: \.self) { i in
                            Text(verbatim: lines[i]).font(.system(size: 20, weight: .medium, design: .monospaced))
                                .lineLimit(1).minimumScaleFactor(0.55)
                        }
                    }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 24))
                    Spacer(minLength: 8)
                    Text("← →   Page      B   Cancel      X   Return to confirmation").foregroundStyle(Color.mist)
                } else {
                    Text(
                        review.offer.replacing ? "Switch the installed game’s update source?" : "Review new source"
                    )
                    .font(.system(size: 42, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
                    HStack {
                        Text(verbatim: review.destination.info.title).font(
                            .system(size: 30, weight: .bold, design: .rounded))
                        Spacer()
                        Text(verbatim: review.offer.name).foregroundStyle(accent)
                    }.lineLimit(1).minimumScaleFactor(0.65)
                    VStack(alignment: .leading, spacing: 11) {
                        line("From", location(change.from))
                        line("To", location(change.to))
                        HStack {
                            Label(review.ownership, systemImage: "person.crop.circle.badge.checkmark")
                            Spacer()
                            Text(verbatim: review.versionLine)
                        }.foregroundStyle(accent).lineLimit(1).minimumScaleFactor(0.64)
                    }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 22))
                    if let reason = review.explanation {
                        Text(verbatim: "Shop’s explanation  “\(reason)”")
                            .lineLimit(3).minimumScaleFactor(0.76).foregroundStyle(Color.mist)
                    }
                    Text(verbatim: review.scope).lineLimit(3).minimumScaleFactor(0.76)
                    Spacer(minLength: 1)
                    HStack(spacing: 24) {
                        choice("Cancel", active: !prompt.choseInstall)
                        choice(review.button, active: prompt.choseInstall)
                        Spacer()
                        Text("X   Details    ← →   Choose    B   Back    A   Select")
                            .foregroundStyle(Color.mist).lineLimit(1).minimumScaleFactor(0.75)
                    }
                }
            }
            .font(.system(size: 21, weight: .semibold, design: .rounded))
            .foregroundStyle(.white).frame(width: 1100, height: 630)
            .scaleEffect(l.s).frame(width: l.w, height: l.h)
        }.frame(width: l.w, height: l.h).clipped().allowsHitTesting(false)
    }

    private func gameConfirmation(_ game: ShopGameOffer) -> some View {
        let updating = prompt.decision.update
        let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)
        return ZStack {
            Color.night.opacity(0.34)
            VStack(spacing: 30) {
                HStack {
                    Label(prompt.shopName, systemImage: "safari.fill")
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(accent)
                    Spacer(minLength: 24)
                    Label("Player \(prompt.player + 1)", systemImage: "gamecontroller.fill")
                }.font(.system(size: 22, weight: .semibold, design: .rounded))
                Divider()
                VStack(spacing: 12) {
                    Image(systemName: updating ? "arrow.triangle.2.circlepath" : "arrow.down.circle.fill")
                        .font(.system(size: 60, weight: .medium)).foregroundStyle(accent)
                    Text(verbatim: (updating ? "Update " : "Install ") + game.info.title + "?")
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                        .lineLimit(2).minimumScaleFactor(0.65).multilineTextAlignment(.center)
                    HStack(spacing: 16) {
                        if let version = game.info.version {
                            let prior = game.previous?.version.map { "v" + $0 + "  →  " } ?? ""
                            Text(verbatim: prior + "v" + version).lineLimit(1).monospacedDigit()
                            Text("·")
                        }
                        Text(game.info.allowsHTTPS ? "Requests HTTPS access" : "Plays offline")
                    }.foregroundStyle(Color.mist)
                }
                HStack(spacing: 24) {
                    choice("Cancel", active: !prompt.choseInstall)
                    choice(prompt.decision.button, active: prompt.choseInstall)
                }.padding(.top, 8)
                Text("← →   Choose        B   Back        A   Select").foregroundStyle(Color.mist)
            }
            .font(.system(size: 21, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            .padding(40).frame(width: 820)
            .background(ink.opacity(0.94), in: shape)
            .overlay(shape.stroke(.white.opacity(0.22), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.28), radius: 36, y: 16)
            .scaleEffect(l.s).frame(width: l.w, height: l.h)
        }.frame(width: l.w, height: l.h).clipped().allowsHitTesting(false)
    }

    private func approvedVersion(_ review: ShopControllerAccess.Review) -> some View {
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
            .lineLimit(1).minimumScaleFactor(0.78)
            .frame(width: prompt.move == nil ? 218 : 270, height: 65).foregroundStyle(active ? ink : Color.white)
            .background(active ? accent : Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))
            .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}
