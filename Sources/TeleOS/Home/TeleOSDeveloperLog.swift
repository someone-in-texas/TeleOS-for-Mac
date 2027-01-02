import SwiftUI

/// Native release notes never request network access or run HTML. A release
/// can have a short paragraph after its bullets, or just a single line.
struct TeleOSRelease {
    let version: String
    let build: String
    let date: String?
    let changes: [String]
    let detail: String?

    init(_ version: String, _ build: String, _ date: String?, _ changes: [String], detail: String? = nil) {
        self.version = version
        self.build = build
        self.date = date
        self.changes = changes
        self.detail = detail
    }

    static let all: [Self] = [
        .init(
            Resources.version, Resources.build, nil,
            [
                "Choose TeleOS checks separately from game and controller checks.",
                "Decide whether to check your games and controllers each day.",
                "New setups include Game Gallery 1.2.12 and Comet Run 5.1.0.",
            ],
            detail:
                "Open Settings → Updates → Review updates to change your choices. Checks never install software. You can manage shop checks in Settings → Shops."
        ),
        .init(
            "3.0.3", "31", "Jan 1, 2027",
            [
                "Press Up from the first shelf to reach Wishlist and Refresh.",
                "Automatic shop checks run sooner after a TeleOS upgrade.",
                "Changing an installed game’s update source is a separate choice.",
            ],
            detail:
                "If a publisher moves a game, choose Review New Source in Discover. For a trusted shop with the same verified owner, you can use your controller. Your installed copy stays playable while you decide."
        ),
        .init(
            "3.0.2", "29", "Dec 29, 2026",
            [
                "Use your controller for Power and Play Stats in full screen.",
                "Review older saves from compatible games in Save Data.",
            ],
            detail:
                "When a game supports older progress, review the source and destination in a window. You can keep the original in History while the new save is active."
        ),
        .init("3.0.1", "27", "Dec 28, 2026", ["Comet Run now lives in MyCartridges and updates independently."]),
        .init(
            "3.0.0", "21", "Dec 27, 2026",
            ["Browse saves and storage in Settings. Move Comet Run pilots between computers."]),
        .init(
            "2.1.0", "20", "Dec 22, 2026",
            ["Install and update games from trusted shops with a pad. Try Menu haptics."]),
        .init(
            "2.0.0", "19", "Dec 21, 2026",
            ["Use Discover to save a wishlist, hear shop music and approve controller installs."]),
        .init(
            "1.11.0", "18", "Dec 21, 2026",
            ["Preview free games in the TeleOS Game Gallery or play your installed copy."]),
        .init(
            "1.10.0", "17", "Dec 20, 2026",
            ["Browse shops while a game is suspended. Review new games in a window."]),
        .init(
            "1.9.1", "16", "Dec 20, 2026",
            ["Comet Run racers lean into the course. Rings and fences pass smoothly out of view."]),
        .init(
            "1.9.0", "15", "Dec 20, 2026",
            ["Shop authors can validate a catalog and its game and controller listings offline."]),
        .init(
            "1.8.0", "14", "Dec 20, 2026",
            ["Fly Comet Run 4 through seven new landscapes with your existing pilot."]),
        .init(
            "1.7.0", "13", "Dec 20, 2026", ["Games and controllers can alert you only when a new version is ready."]
        ),
        .init("1.6.0", "12", "Dec 20, 2026", ["Check Mac power on Home and change shortcuts in Keyboard & Mouse."]),
        .init(
            "1.5.0", "11", "Dec 18, 2026", ["Add games and controllers from GitHub and review updates in Settings."]
        ),
        .init("1.4.0", "10", nil, ["Player 1 leads Home. Screenshots chime. Comet Run gains night races."]),
        .init("1.3.0", "9", nil, ["Capture screenshots, try filters, sort games and add controller profiles."]),
        .init("1.2.1", "8", nil, ["Player lights stay in order. Press A to open All Games."]),
        .init("1.2.0", "7", nil, ["Switch Pro lights, sleep, game rumble and low battery alerts."]),
        .init("1.1.1", "6", nil, ["Unplayed games glow gold at the left of Home until you play them."]),
        .init("1.1.0", "5", nil, ["A blue dot marks updated games. Comet Run adds a solo campaign."]),
        .init("1.0.3", "4", nil, ["Read release notes in Settings. Home now dims unavailable game logs."]),
        .init("1.0.2", "3", nil, ["Power puts supported controllers to sleep before TeleOS quits."]),
        .init("1.0.1", "2", nil, ["Change player order from Home while a game is suspended."]),
        .init("1.0.0", "1", nil, ["Play local games, resume from Home and track play time by day."]),
    ]
}

struct TeleOSDeveloperLog: View {
    @ObservedObject var console: Console
    let l: Layout
    private var s: CGFloat { l.s }
    private var index: Int { console.releaseIndex }
    private var entry: TeleOSRelease { TeleOSRelease.all[index] }
    @AccessibilityFocusState private var spoken: Int?

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [.night.opacity(0.94), .night.opacity(0.55)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 0) {
                HStack(spacing: 18 * s) {
                    Image(systemName: "book.fill").foregroundStyle(Color.ice).accessibilityHidden(true)
                    Text("TeleOS Developer Log").accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text("Help & About").font(l.font(22, .semibold)).foregroundStyle(Color.mist)
                }
                .font(l.font(39, .bold)).frame(height: 116 * s)
                HStack(alignment: .top, spacing: 36 * s) {
                    versions.frame(width: 318 * s)
                    releasePage
                }.frame(height: 573 * s)
                HStack(spacing: 18 * s) {
                    Label("Choose a release", systemImage: "arrow.up.arrow.down")
                    Text("·")
                    Text(console.usingPad ? "L / R   Skip five" : "Click a version to read its notes")
                    Spacer()
                    Button {
                        console.dismissPanel()
                    } label: {
                        HStack(spacing: 12 * s) {
                            Image(systemName: console.usingPad ? "b.circle.fill" : "checkmark")
                            Text("Done")
                        }.font(l.font(22, .bold)).foregroundStyle(Color.night)
                            .padding(.horizontal, 29 * s).frame(height: 52 * s).background(Color.ice, in: Capsule())
                    }.accessibilityLabel("Done")
                }.font(l.font(20, .medium)).foregroundStyle(Color.mist).frame(height: 110 * s)
            }
            .padding(.horizontal, l.margin)
            .buttonStyle(.plain)
        }
    }

    private var versions: some View {
        ScrollViewReader { view in
            ScrollView {
                VStack(spacing: 7 * s) {
                    ForEach(TeleOSRelease.all.indices, id: \.self) { position in
                        let item = TeleOSRelease.all[position]
                        let active = position == index
                        Button {
                            console.showRelease(position)
                        } label: {
                            HStack(spacing: 16 * s) {
                                Image(systemName: position == 0 ? "sparkles" : "clock")
                                    .frame(width: 26 * s).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3 * s) {
                                    Text("Version \(item.version)").font(l.font(23, .bold))
                                    Text(position == 0 ? "Current build" : item.date ?? "Build \(item.build)")
                                        .font(l.font(17, .medium)).opacity(0.83)
                                }
                                Spacer()
                                if active { Image(systemName: "chevron.right").accessibilityHidden(true) }
                            }.monospacedDigit().font(l.font(20, .semibold)).lineLimit(1)
                                .padding(.horizontal, 20 * s).frame(height: 75 * s)
                                .foregroundStyle(active ? Color.night : .white)
                                .background(
                                    active ? Color.ice : .white.opacity(0.07),
                                    in: RoundedRectangle(cornerRadius: 16 * s))
                        }.id(position)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(active ? [.isSelected] : [])
                            .accessibilityFocused($spoken, equals: position)
                    }
                }.padding(.trailing, 8 * s)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: index, initial: true) { _, value in
                view.scrollTo(value)
                spoken = value
            }
            .accessibilityLabel("Versions")
        }
    }

    private var releasePage: some View {
        VStack(alignment: .leading, spacing: 24 * s) {
            HStack {
                Text("Version \(entry.version)").font(l.font(48, .bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Build \(entry.build)").font(l.font(21, .semibold))
                    .padding(.horizontal, 16 * s).padding(.vertical, 8 * s)
                    .foregroundStyle(Color.ice).background(Color.ice.opacity(0.1), in: Capsule())
            }.monospacedDigit()
            Divider()
            ForEach(entry.changes, id: \.self) { change in
                HStack(alignment: .firstTextBaseline, spacing: 16 * s) {
                    Text("•").foregroundStyle(Color.ice).accessibilityHidden(true)
                    Text(verbatim: change).fixedSize(horizontal: false, vertical: true)
                }.font(l.font(25, .semibold)).lineSpacing(3 * s)
            }
            if let detail = entry.detail {
                Text(verbatim: detail)
                    .font(l.font(21)).lineSpacing(5 * s).foregroundStyle(Color.mist)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(22 * s).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 18 * s))
            }
            Spacer(minLength: 0)
            HStack {
                Text(entry.date ?? (index == 0 ? "Installed version" : "TeleOS for Mac"))
                Spacer()
                Text("\(index + 1) of \(TeleOSRelease.all.count)").monospacedDigit()
            }.font(l.font(18)).foregroundStyle(Color.mist)
        }
        .padding(38 * s).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.night.opacity(0.78), in: RoundedRectangle(cornerRadius: 32 * s))
        .overlay(RoundedRectangle(cornerRadius: 32 * s).stroke(.white.opacity(0.16), lineWidth: s))
        .accessibilityElement(children: .contain)
    }
}
