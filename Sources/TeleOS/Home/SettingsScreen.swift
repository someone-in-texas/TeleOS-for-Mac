import AppKit
import SwiftUI

struct SettingsScreen: View {
    @ObservedObject var console: Console
    let l: Layout
    @Environment(\.colorSchemeContrast) private var contrast
    @AccessibilityFocusState private var spoken: String?

    private var s: CGFloat { l.s }
    private var pad: Bool { console.usingPad }
    private var category: SettingsCategory { console.settingsCategory }
    private var compact: Bool { category == .controllers }
    private func label(_ title: String) -> String {
        #if DEBUG
        if console.testing, let sample = console.settingsLabelSamples[title] { return sample }
        #endif
        return title
    }
    private var onRail: Bool { console.settingsRail }
    private var focused: String {
        let rows = console.settingsChoices
        return onRail || !rows.indices.contains(console.row)
            ? "category-" + category.rawValue : rows[console.row].id
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.night.opacity(0.91), Color.night.opacity(0.73), Color.night.opacity(0.46)],
                startPoint: .topLeading, endPoint: .trailing)
            VStack(spacing: 0) {
                HStack(spacing: 16 * s) {
                    Image(systemName: HomeTool.settings.icon).foregroundStyle(Color.ice).accessibilityHidden(true)
                    Text("Settings").accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { console.dismissPanel() } label: {
                        Image(systemName: "xmark").font(l.font(21, .bold))
                            .frame(width: 46 * s, height: 46 * s).background(.white.opacity(0.13), in: Circle())
                    }
                    .accessibilityLabel("Close Settings")
                }
                .font(l.font(40, .bold))
                .frame(height: 108 * s)
                HStack(spacing: 38 * s) {
                    rail.frame(width: 368 * s)
                    page
                }
                hints.frame(height: 85 * s)
            }
            .padding(.horizontal, l.margin)
            .buttonStyle(.plain)
            .onChange(of: focused, initial: true) { _, id in spoken = id }
        }
        .accessibilityElement(children: .contain)
    }

    private var rail: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 4 * s) {
                    ForEach(SettingsCategory.visible, id: \.self) { item in
                        categoryButton(item).id(item)
                    }
                }
                .padding(.trailing, 5 * s).padding(.vertical, 4 * s)
                .background(SettingsOffset(console: console, key: .rail))
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: category, initial: true) { _, id in scroll.scrollTo(id) }
            .onChange(of: l.size) { _, _ in scroll.scrollTo(category) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Settings categories")
        }
    }

    private func categoryButton(_ item: SettingsCategory) -> some View {
        let selected = item == category
        let active = selected && onRail
        let shape = RoundedRectangle(cornerRadius: 16 * s, style: .continuous)
        let id = "category-" + item.rawValue
        let badge = item == .updates && console.software.count > 0 ? console.software.badge : ""
        return Button {
            console.resetPointer()
            console.chooseCategory(item, enter: true)
            console.audio.play(.select)
        } label: {
            HStack(spacing: 15 * s) {
                Image(systemName: item.icon).font(l.font(24, .medium))
                    .frame(width: 31 * s).foregroundStyle(selected ? Color.ice : Color.mist)
                Text(label(item.title)).font(l.font(23, .semibold)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !badge.isEmpty {
                    Text(badge).font(l.font(16, .bold)).foregroundStyle(Color.night)
                        .padding(.vertical, 4 * s).padding(.horizontal, 9 * s).background(Color.amber, in: Capsule())
                }
                if selected {
                    Image(systemName: "chevron.right").font(l.font(16, .bold)).foregroundStyle(Color.ice)
                }
            }
            .foregroundStyle(active ? .white : selected ? Color.ice : .mist)
            .padding(.horizontal, 18 * s).padding(.vertical, 9 * s)
            .frame(maxWidth: .infinity, minHeight: 55 * s, alignment: .leading)
            .background(shape.fill(selected ? Color.ice.opacity(0.14) : .clear))
            .overlay(shape.strokeBorder(active ? Color.ice : .clear, lineWidth: ring))
            .contentShape(shape)
        }
        .accessibilityLabel(label(item.title))
        .accessibilityValue(badge)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityFocused($spoken, equals: id)
        .onHover { over in
            console.hoverSetting(id, over: over) { c in
                guard !c.settingsRail || c.settingsCategory != item else { return }
                c.chooseCategory(item, enter: false)
                c.audio.play(.move)
            }
        }
    }

    private var ring: CGFloat { contrast == .increased ? max(3, 4 * s) : max(1.6, 2.8 * s) }

    private var page: some View {
        let shape = RoundedRectangle(cornerRadius: 30 * s, style: .continuous)
        return ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: (compact ? 16 : 26) * s) {
                    Text(category.title).font(l.font(39, .bold)).accessibilityAddTraits(.isHeader)
                    if category == .system { systemInfo }
                    VStack(spacing: (compact ? 9 : 12.5) * s) {
                        ForEach(Array(console.settingsChoices.enumerated()), id: \.element.id) { index, choice in
                            control(choice, index: index).id(choice.id)
                        }
                    }
                    if let note {
                        Text(note).font(l.font(20)).foregroundStyle(Color.mist)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 40 * s)
                .padding(.vertical, (compact ? 24 : 40) * s)
                .background(SettingsOffset(console: console, key: .page(category)))
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: focused, initial: true) { _, id in if !onRail { scroll.scrollTo(id) } }
            .onChange(of: l.size) { _, _ in if !onRail { scroll.scrollTo(focused) } }
            .background {
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.13, green: 0.21, blue: 0.41),
                            Color(red: 0.08, green: 0.12, blue: 0.29),
                            Color(red: 0.067, green: 0.078, blue: 0.22),
                        ], startPoint: .topLeading, endPoint: .bottomTrailing)
                ).opacity(contrast == .increased ? 1 : 0.92)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(contrast == .increased ? 0.8 : 0.23), lineWidth: max(1, 1.4 * s)))
            .shadow(color: .black.opacity(0.23), radius: 40 * s, y: 14 * s)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(category.title)
        }
        .id(category)
    }

    private var note: String? {
        switch category {
        case .keyboard: return "Right-click a cover for game details. Move the pointer to the top of a game to reach Home."
        case .accessibility: return "TeleOS also follows the Reduce Motion setting on your Mac."
        case .shops: return "Use a keyboard or mouse in a window to add a shop or change permissions."
        case .updates:
            return console.suspended ? "Close your suspended game before installing updates."
                : "Open an item to review its source and choose when it alerts you."
        case .help: return "TeleOS for Mac  ·  \(Resources.copyright)"
        default: return nil
        }
    }

    private var systemInfo: some View {
        #if arch(arm64)
        let platform = "macOS  ·  Apple silicon"
        #else
        let platform = "macOS  ·  Intel"
        #endif
        return VStack(spacing: 18 * s) {
            info("Platform", platform)
            info("Game runtime", "WebKit")
            info("Display mode", console.isFullscreen ? "Full screen" : "Windowed")
        }
    }

    private func info(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Color.mist)
            Spacer()
            Text(value).fontWeight(.semibold)
        }.font(l.font(22)).accessibilityElement(children: .combine)
    }

    private func control(_ item: Choice, index: Int) -> some View {
        let active = !onRail && console.row == index
        let shape = RoundedRectangle(cornerRadius: 19 * s, style: .continuous)
        return HStack(spacing: 9 * s) {
            Button {
                console.activateSetting(item.id)
            } label: {
                HStack(spacing: 19 * s) {
                    Image(systemName: item.icon).font(l.font(27, .medium)).frame(width: 34 * s)
                        .foregroundStyle(active ? Color.ice : Color.mist)
                    VStack(alignment: .leading, spacing: 4 * s) {
                        Text(label(item.title)).font(l.font(25, .semibold))
                        if let detail = item.detail {
                            Text(detail).font(l.font(19)).foregroundStyle(Color.mist)
                        }
                    }
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if item.adjust == nil { indicator(item) }
                }
                .padding(.leading, 22 * s).padding(.trailing, item.adjust == nil ? 22 * s : 0)
                .padding(.vertical, (compact ? 7 : 18) * s)
                .frame(minHeight: (compact ? 72 : 96) * s)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(label(item.title))
            .accessibilityValue(item.value ?? "")
            .accessibilityHint(item.detail ?? "")
            .accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityFocused($spoken, equals: item.id)
            if item.adjust != nil { volume(item) }
        }
        .background(shape.fill(active ? Color.ice.opacity(0.14) : Color.white.opacity(0.07)))
        .overlay(shape.strokeBorder(active ? Color.ice : .clear, lineWidth: ring).allowsHitTesting(false))
        .disabled(!item.enabled)
        .opacity(item.available(toPad: pad) ? 1 : 0.76)
        .onHover { over in
            console.hoverSetting(item.id, over: over) { c in
                guard (c.settingsRail || c.row != index), c.settingsChoices.indices.contains(index),
                    c.settingsChoices[index].id == item.id, item.enabled else { return }
                c.focusSetting(index)
                c.audio.play(.move)
            }
        }
    }

    @ViewBuilder private func indicator(_ item: Choice) -> some View {
        if let value = item.value {
            let on = value == "On"
            HStack(spacing: 12 * s) {
                Text(value).font(l.font(21, .semibold)).foregroundStyle(on ? Color.ice : .mist).fixedSize()
                if on || value == "Off" {
                    Capsule().fill(on ? Color.ice : .white.opacity(0.26))
                        .frame(width: 51 * s, height: 30 * s)
                        .overlay(alignment: on ? .trailing : .leading) {
                            Circle().fill(on ? Color.night : .white).frame(width: 21 * s).padding(4.5 * s)
                        }
                }
            }
        } else if item.desktopOnly {
            Image(systemName: "macwindow").font(l.font(23, .medium)).foregroundStyle(Color.mist)
        } else {
            Image(systemName: "chevron.right").font(l.font(15, .bold)).foregroundStyle(Color.mist.opacity(0.75))
        }
    }

    private func volume(_ item: Choice) -> some View {
        HStack(spacing: 9 * s) {
            volumeStep(-1)
            HStack(spacing: 4 * s) {
                ForEach(0..<5, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 3 * s)
                        .fill(i < console.music ? Color.ice : Color.white.opacity(0.22))
                        .frame(width: 27 * s, height: 9 * s)
                }
            }.accessibilityHidden(true)
            Text(item.value ?? "").font(l.font(21, .semibold)).monospacedDigit()
                .frame(minWidth: 60 * s).accessibilityHidden(true)
            volumeStep(1)
        }.padding(.trailing, 18 * s)
    }

    private func volumeStep(_ amount: Int) -> some View {
        Button {
            console.activateSetting("music", adjustment: amount)
        } label: {
            Image(systemName: amount < 0 ? "minus.circle" : "plus.circle").font(l.font(30))
                .frame(width: 50 * s, height: 50 * s).contentShape(Rectangle())
        }
        .foregroundStyle(Color.mist)
        .accessibilityLabel(amount < 0 ? "Quieter" : "Louder")
    }

    private var hints: some View {
        let adjust = focused == "music"
        let action = onRail ? "Open" : adjust ? "Cycle"
            : ["chimes", "fullscreen", "tvScale", "menuHaptics", "restoreLights", "motion"].contains(focused)
                ? "Toggle" : "Select"
        return HStack(spacing: 30 * s) {
            HStack(spacing: 8 * s) {
                Legend(l: l, pad: pad, key: pad ? "L" : "[", label: "") { console.handle(.previous) }
                    .accessibilityLabel("Previous category")
                Legend(l: l, pad: pad, key: pad ? "R" : "]", label: "") { console.handle(.next) }
                    .accessibilityLabel("Next category")
                Text("Categories")
            }
            Spacer()
            if adjust { Text("← →  Volume") }
            Legend(l: l, pad: pad, key: pad ? "A" : "↵", label: action) { console.handle(.select) }
            Legend(l: l, pad: pad, key: pad ? "B" : "Esc", label: onRail ? "Exit" : "Back") {
                console.handle(.back)
            }
        }.font(l.font(21, .semibold)).foregroundStyle(Color.mist)
    }
}

/// ScrollViewReader reveals the focused row. Keep the exact in-between
/// wheel position as well when a child screen replaces a pane on macOS 14.
struct SettingsOffset: NSViewRepresentable {
    let console: Console
    let key: SettingsScroll

    func makeNSView(context: Context) -> Observer {
        let observer = Observer()
        observer.console = console
        observer.key = key
        return observer
    }

    func updateNSView(_ view: Observer, context: Context) {}

    final class Observer: NSView {
        weak var console: Console?
        var key = SettingsScroll.rail

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, let scroll = self.enclosingScrollView else { return }
                let clip = scroll.contentView
                if let saved = self.console?.settingsOffsets[self.key], saved.size == clip.bounds.size {
                    let origin = clip.constrainBoundsRect(saved).origin
                    clip.scroll(to: origin)
                    scroll.reflectScrolledClipView(clip)
                }
                clip.postsBoundsChangedNotifications = true
                NotificationCenter.default.addObserver(
                    self, selector: #selector(self.moved), name: NSView.boundsDidChangeNotification, object: clip)
            }
        }

        @objc private func moved(_ notification: Notification) {
            guard let clip = notification.object as? NSClipView, window != nil else { return }
            console?.settingsOffsets[key] = clip.bounds
        }
    }
}
