import CartridgeKit
import SwiftUI

extension ShopScreen {
    @ViewBuilder var detail: some View {
        if let item = store.selected {
            HStack(alignment: .top, spacing: 47) {
                VStack(alignment: .leading, spacing: store.detailButtons.count > 4 ? 11 : 15) {
                    HStack(spacing: 23) {
                        cover(item, size: 116).clipShape(RoundedRectangle(cornerRadius: 21))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: store.title(item)).font(type(39, .bold)).lineLimit(2).minimumScaleFactor(
                                0.66)
                            if let name = item.package?.developer {
                                Text(verbatim: "By " + name).font(type(21, .semibold)).foregroundStyle(muted)
                                    .lineLimit(1)
                            }
                        }
                    }
                    HStack(spacing: 12) {
                        let facts = store.facts(item)
                        if let next = store.update(item), let installed = store.package(item) {
                            Text("Installed \(installed.displayVersion)  →  \(next)").monospacedDigit()
                                .foregroundStyle(Color.amber)
                        } else if let state = store.status(item) {
                            Text(verbatim: state).foregroundStyle(store.update(item) != nil ? Color.amber : accent)
                        }
                        if !facts.isEmpty {
                            if store.status(item) != nil {
                                Rectangle().fill(muted.opacity(0.55)).frame(width: 1.5, height: 18)
                            }
                            Text(verbatim: facts).font(type(20, .semibold)).foregroundStyle(muted)
                        }
                    }.font(type(20, .bold)).lineLimit(2).minimumScaleFactor(0.79)
                    // Keep the controls and version requirement in view.
                    // About always has the full text, including long summaries.
                    ShopExcerpt(
                        text: store.caption(item), size: 23, width: panelWidth * 0.41,
                        lines: store.detailButtons.count > 4 ? 3 : 5
                    ).layoutPriority(-1)
                    if let minimum = store.requiredUpgrade(item) {
                        Label(
                            "Requires TeleOS \(minimum) or later. Open Settings\u{00a0}→\u{00a0}Updates.",
                            systemImage: "lock.fill"
                        )
                        .font(type(20, .bold)).foregroundStyle(Color.amber).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    } else if let requirement = item.package?.info.shopListing?.requirements.first {
                        Label(requirement, systemImage: "gamecontroller").font(type(19)).foregroundStyle(muted)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 6)
                    if let access = item.access, !store.installed(item) {
                        Label(access.purpose.title, systemImage: "safari").font(type(18, .bold)).foregroundStyle(
                            Color.amber)
                    }
                    if item.kind == .game, store.trusted, item.access == nil {
                        if let info = item.package?.info {
                            Label(
                                info.allowsHTTPS ? "Requests HTTPS access" : "Plays offline",
                                systemImage: info.allowsHTTPS ? "network" : "gamecontroller")
                                .lineLimit(1).font(type(18, .semibold)).foregroundStyle(muted)
                        }
                    } else if case .repository(let repo) = item.source {
                        Label(repo.slug, systemImage: "link").lineLimit(1).font(type(18, .semibold))
                            .foregroundStyle(muted)
                    } else if case .folder = item.source {
                        Label(source?.source ?? "Local folder", systemImage: "folder").font(type(19))
                            .foregroundStyle(muted)
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible())], spacing: 17) {
                        ForEach(Array(store.detailButtons.enumerated()), id: \.element.id) { index, action in
                            actionButton(action, index)
                        }
                    }.padding(.top, 7)
                }
                .frame(width: panelWidth * 0.41, height: 540, alignment: .leading)
                previews(item, width: panelWidth * 0.59 - 47)
            }.frame(width: panelWidth, height: 550, alignment: .topLeading).position(x: 720, y: 414)
        }
    }

    func actionButton(_ button: ShopButton, _ index: Int) -> some View {
        let reason = store.restriction(button.action)
        let active = store.focusedTool == nil && store.focusedAction == index
        return Button {
            store.tool = nil
            store.preferredAction = button.action
            store.perform(button.action, pad: false)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: reason == nil ? button.symbol : "lock.fill")
                Text(verbatim: button.title).lineLimit(1).minimumScaleFactor(0.76)
            }
            .font(type(21, .bold)).foregroundStyle(active ? ink : paper)
            .padding(.horizontal, 17).frame(maxWidth: .infinity, minHeight: 55)
            .background(active ? accent : paper.opacity(0.12), in: RoundedRectangle(cornerRadius: 17))
            .overlay(focusBorder(active, radius: 17))
        }.buttonStyle(.plain)
            .disabled(reason != nil)
            .help(reason ?? button.title)
            .onHover { over in
                if over && reason == nil && console.pointerNavigation {
                    store.tool = nil
                    store.preferredAction = button.action
                }
            }
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder func previews(_ item: ShopEntry, width: CGFloat) -> some View {
        let frames = store.pictures
        let count = frames.count
        let index = store.photo
        let height = min(389, width * 9 / 16)
        if frames.indices.contains(index) {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    store.perform(.picture, pad: false)
                } label: {
                    // Round the image itself. A fixed backing rectangle
                    // would peek out as dark rails on other aspect ratios.
                    if let image = store.image(frames[index]) {
                        Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .padding(12).background(ink.opacity(0.78), in: Circle()).padding(14)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .frame(width: width, height: height)
                    }
                }.buttonStyle(.plain).accessibilityLabel("Enlarge preview \(index + 1) of \(count)")
                Text(verbatim: photoCaption).font(type(20)).foregroundStyle(muted).lineLimit(2)
                    .frame(width: width, height: 51, alignment: .topLeading)
                HStack(spacing: 15) {
                    if count > 1 { icon("chevron.left", "Previous preview") { store.cyclePhoto(-1) } }
                    ForEach(
                        Array(frames.indices.dropFirst(max(0, min(index - 1, count - 4))).prefix(4)), id: \.self
                    ) { i in
                        Button {
                            store.photo = i
                        } label: {
                            bitmap(frames[i], width: 96, height: 54, fit: false)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8).stroke(
                                        paper.opacity(i == index ? 0.85 : 0.16), lineWidth: i == index ? 2.5 : 1))
                        }.buttonStyle(.plain)
                            .accessibilityLabel("Preview \(i + 1) of \(count). \(caption(at: i))")
                            .accessibilityAddTraits(i == index ? .isSelected : [])
                    }
                    Spacer()
                    Text("\(index + 1) / \(count)").font(type(19, .bold)).monospacedDigit()
                    if count > 1 { icon("chevron.right", "Next preview") { store.cyclePhoto(1) } }
                }.frame(width: width)
            }
        } else {
            VStack(spacing: 21) {
                cover(item, size: 388).clipShape(RoundedRectangle(cornerRadius: 39, style: .continuous))
                if store.working.contains(store.key(item)) {
                    ProgressView().controlSize(.small)
                } else if let controls = item.package?.controls {
                    Text(verbatim: controls).foregroundStyle(muted).font(type(20))
                        .lineLimit(4).multilineTextAlignment(.center).frame(maxWidth: 598)
                }
            }.frame(width: width, height: 530)
        }
    }

    func caption(at index: Int) -> String {
        store.captions.indices.contains(index) ? store.captions[index] : "Preview \(index + 1)"
    }

    var photoCaption: String { caption(at: store.photo) }

    @ViewBuilder var viewer: some View {
        if store.pictures.indices.contains(store.photo) {
            VStack(spacing: 12) {
                Button {
                    store.back()
                } label: {
                    bitmap(store.pictures[store.photo], width: panelWidth, height: 610, fit: true)
                }.buttonStyle(.plain).accessibilityLabel("Return to details")
                HStack(spacing: 24) {
                    if store.pictures.count > 1 {
                        icon("chevron.left", "Previous preview") { store.cyclePhoto(-1) }
                    }
                    Text(verbatim: photoCaption).font(type(21)).lineLimit(2).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                    if store.pictures.count > 1 {
                        Text("\(store.photo + 1) / \(store.pictures.count)").font(type(20, .bold)).monospacedDigit()
                        icon("chevron.right", "Next preview") { store.cyclePhoto(1) }
                    }
                    icon("xmark", "Close preview") { store.back() }
                }.frame(width: panelWidth, height: 56)
            }.position(x: 720, y: 360)
        }
    }

    @ViewBuilder var reader: some View {
        if let text = store.text {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 15) {
                    Text(verbatim: text.heading).font(type(38, .bold)).lineLimit(1).minimumScaleFactor(0.62)
                    Spacer()
                    if store.textCount > 1 {
                        icon("chevron.left", "Previous page") { store.handle(.left, fromController: false) }
                        Text("\(store.textPage + 1) / \(store.textCount)").font(type(20, .bold)).monospacedDigit()
                        icon("chevron.right", "Next page") { store.handle(.right, fromController: false) }
                    }
                }
                VStack(alignment: .leading, spacing: 7) {
                    let lines = Array(text.lines.dropFirst(store.textPage * 11).prefix(11))
                    ForEach(lines.indices, id: \.self) { i in
                        Text(verbatim: lines[i]).font(type(24)).lineLimit(1).minimumScaleFactor(0.57)
                            .frame(height: 32)
                    }
                }
                Spacer()
            }.padding(40).frame(width: 1150, height: 562, alignment: .leading)
                .background(ink.opacity(0.83), in: RoundedRectangle(cornerRadius: 25))
                .overlay(focusBorder(false)).position(x: 720, y: 403)
        }
    }

    var manager: some View {
        VStack(alignment: .leading, spacing: 21) {
            HStack(alignment: .top, spacing: 46) {
                VStack(spacing: 14) {
                    let list = store.shops
                    let first = max(0, min(store.cursor - 2, list.count - 4))
                    ForEach(Array(list.indices.dropFirst(first).prefix(4)), id: \.self) { i in
                        let shop = list[i]
                        Button {
                            store.choose(i)
                        } label: {
                            HStack(spacing: 18) {
                                badge(shop.catalog?.theme?.logo, size: 53)
                                Text(verbatim: shop.name).font(type(23, .bold)).lineLimit(2)
                                Spacer()
                                if shop.id == store.source {
                                    Image(systemName: "checkmark").foregroundStyle(accent)
                                }
                            }.padding(.horizontal, 22).frame(maxWidth: .infinity, minHeight: 85)
                                .background(
                                    paper.opacity(shop.id == store.source ? 0.17 : 0.07),
                                    in: RoundedRectangle(cornerRadius: 17))
                        }.buttonStyle(.plain)
                    }
                    if list.count > 4 {
                        HStack {
                            icon("chevron.up", "Previous shop") { store.handle(.up, fromController: false) }
                            Text("\(store.cursor + 1) / \(list.count)")
                            icon("chevron.down", "Next shop") { store.handle(.down, fromController: false) }
                        }
                    }
                }.frame(width: panelWidth * 0.39)
                if let source {
                    VStack(alignment: .leading, spacing: 15) {
                        Text(verbatim: source.name).font(type(34, .bold)).lineLimit(2)
                        Text(verbatim: source.reviewed?.revision.source.url ?? source.source)
                            .font(type(20, .bold)).foregroundStyle(accent).lineLimit(2).minimumScaleFactor(0.7)
                        Text(
                            verbatim: source.registration.record.shopID + "  ·  v"
                                + source.registration.record.version
                        )
                        .font(type(20)).foregroundStyle(muted).lineLimit(2)
                        if let revision = source.reviewed {
                            Text(
                                verbatim:
                                    "\(revision.revision.branch)  ·  \(revision.revision.short)  ·  \(source.registration.record.policy.rawValue) policy"
                            )
                            .font(type(19)).lineLimit(2)
                        }
                        if let error = source.error {
                            Text(verbatim: error).foregroundStyle(Color.amber).lineLimit(2)
                        }
                        if !source.sample {
                            Label(
                                store.trusted ? "Trusted for game installs and updates" : "Review each game’s source",
                                systemImage: store.trusted ? "checkmark.shield.fill" : "shield"
                            ).font(type(20, .bold)).foregroundStyle(accent)
                        }
                        if source.reviewed != nil && store.padEnabled {
                            Label(
                                "Individual controller approvals enabled",
                                systemImage: "gamecontroller"
                            ).font(type(20, .bold)).foregroundStyle(accent)
                        }
                        if store.refreshing.contains(source.id) { ProgressView("Checking shop…") }
                        Text(
                            source.sample
                                ? "Explore a sample game and controller without an internet connection."
                                : "Removing a shop leaves your games, saves, controller profiles and project files on this Mac."
                        )
                        .font(type(21)).foregroundStyle(muted).lineLimit(3)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if let count = source?.catalog?.pendingSources.count, count > 0 {
                Label(
                    "Source changes pending (\(count)). Choose Sources to review the games.",
                    systemImage: "arrow.triangle.branch"
                )
                .font(type(20, .bold)).foregroundStyle(accent)
            } else {
                Text(
                    console.allowsDesktop && !pad
                        ? (source?.sample == false
                            ? "Trust a shop to install and update games with a controller. You’ll still confirm each download."
                            : "Review a GitHub repository or choose a local shop folder.")
                        : "Use a keyboard or mouse in a normal window to change sources."
                )
                .font(type(20, .semibold)).foregroundStyle(muted)
            }
            HStack(spacing: 12) {
                ForEach(Array(store.manageButtons.enumerated()), id: \.element.id) { index, button in
                    actionButton(button, index)
                }
            }
        }.frame(width: panelWidth, height: 540).position(x: 720, y: 405)
    }
}
