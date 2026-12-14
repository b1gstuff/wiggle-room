import SwiftUI
import AppKit
import ServiceManagement

private struct HoverRow: ButtonStyle {
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 7).padding(.vertical, 7)
            .contentShape(Rectangle())
            .background(Color.primary.opacity(configuration.isPressed ? 0.12 : (hovered ? 0.065 : 0)), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, -7)
            .onHover { hovered = $0 }
    }
}

struct ActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let high = contrast == .increased
        let tone = high ? Color(red: 0.38, green: 0.17, blue: 0.08) : Color(red: 0.57, green: 0.27, blue: 0.135)
        let highlight = high ? tone : Color(red: 0.653, green: 0.332, blue: 0.170)
        configuration.label
            .frame(maxWidth: .infinity, minHeight: 40)
            .foregroundStyle(.white)
            .background(LinearGradient(colors: [highlight, tone], startPoint: .top, endPoint: .bottom), in: Capsule())
            .overlay {
                Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .black.opacity(0.12)], startPoint: .top, endPoint: .bottom),lineWidth:1)
            }
            .overlay(Capsule().fill(Color.black.opacity(configuration.isPressed ? 0.16 : (hovered ? 0.06 : 0))))
            .contentShape(Capsule())
            .shadow(color: tone.opacity(0.13),radius: 4,y: 2)
            .opacity(enabled ? 1 : 0.62)
            .scaleEffect(still || !configuration.isPressed ? 1 : 0.987)
            .animation(still ? nil : .easeOut(duration: 0.1),value: configuration.isPressed)
            .onHover { hovered = $0 }
    }
}

private struct CornerGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        if #available(macOS 26, *), !solid, contrast != .increased {
            content.glassEffect(.regular.interactive(), in: Circle())
        } else { content }
    }
}

private struct IconControl: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 30)
                .contentShape(Circle())
                .background(Color.primary.opacity(hovered ? 0.12 : 0.055), in: Circle())
        }
        .foregroundStyle(.secondary)
        .buttonStyle(.plain)
        .modifier(CornerGlass())
        .onHover { hovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

struct Panel: View {
    @Bindable var model: Storage
    @Environment(\.colorScheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorSchemeContrast) private var contrast
    private var accent: Color { theme == .dark ? Color(red: 0.41, green: 0.89, blue: 0.77) : Color(red: 0.01, green: 0.40, blue: 0.32) }
    private var page: Page { model.page }

    private var pageTransition: AnyTransition {
        if still || model.keyboardNavigation { return .opacity }
        let offset: CGFloat = model.goingBack ? -16 : 16
        return .asymmetric(insertion: .offset(x: offset).combined(with: .opacity),
                           removal: .offset(x: -offset).combined(with: .opacity))
    }

    var body: some View {
        ZStack(alignment: .top) {
            content.id(page).transition(pageTransition)
        }
        .animation(model.keyboardNavigation ? nil : (still ? .easeOut(duration: 0.125) : .smooth(duration: 0.23)), value: page)
        .frame(width: 320, alignment: .leading)
        .padding(.horizontal, 18).padding(.top, 15).padding(.bottom, 16)
        .background {
            if solid || contrast == .increased {
                Color(nsColor: .windowBackgroundColor)
            } else {
                Color(red: 0.70, green: 0.42, blue: 0.24).opacity(theme == .dark ? 0.065 : 0.04)
            }
            if !solid, contrast != .increased, [.home, .more, .report].contains(page) {
                RadialGradient(colors: [Color(red: 1.0, green: 0.60, blue: 0.27).opacity(theme == .dark ? 0.135 : 0.13), Color.clear],
                               center: .init(x: 0.48,y: 0.13), startRadius: 2, endRadius: 165)
            }
        }
        .tint(theme == .dark ? Color(red: 1.0, green: 0.69, blue: 0.45) : Color(red: 0.55, green: 0.25, blue: 0.10))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let error = model.error { note(error, symbol: "exclamationmark.triangle") }
            switch page {
            case .weekly: MaintenanceView(model:model)
            case .home: dashboard
            case .lens: FolderLensView(model: model)
            case .archive: ArchiveView(model: model)
            case .forecast, .system, .selection, .goals, .timeline: ForecastView(model: model, page: page)
            case .included: cacheDetails
            case .busy: busyView
            case .more, .developers, .reviewHelp, .downloads, .cloud, .tools:
                FindSpace(model: model, screen: page)
            case .settings: settings
            case .consent: consent
            case .report: if let last = model.last { report(last) }
            }
        }
    }

    private var title: String {
        switch page {
        case .weekly: "Weekly maintenance"
        case .home: "Free on this Mac"
        case .forecast: "Storage forecast"
        case .goals: "Goals and alerts"
        case .system: "System storage"
        case .timeline: "What changed"
        case .selection: "Your cleanup plan"
        case .lens: "Explore a folder"
        case .archive: "Older files"
        case .included: "Choose caches"
        case .busy: "In use"
        case .more: ""
        case .developers: "Developer Tools"
        case .downloads: "Downloads"
        case .tools: "Developer Tools"
        case .reviewHelp: "How reviews work"
        case .cloud: "iCloud downloads"
        case .settings: "Settings"
        case .consent: "Connect Codex"
        case .report: "Cleanup report"
        }
    }

    private var header: some View {
        ZStack {
            Text(title).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(page == .home ? .secondary : .primary)
                .lineLimit(1).padding(.horizontal, 36)
            HStack {
                if page != .home {
                    IconControl(symbol: "chevron.left", label: "Back") {
                        model.go(page.parent)
                    }.disabled(!model.idle && model.stage != .scanning)
                } else { refreshControl }
                Spacer()
                if page == .home {
                    IconControl(symbol: "gearshape", label: "Settings") { model.go(.settings) }
                        .disabled(!model.idle)
                } else if page == .more && model.idle {
                    IconControl(symbol: "questionmark", label: "How reviews work") { model.go(.reviewHelp) }
                } else if [.tools,.downloads,.busy,.included].contains(page) || !model.idle {
                    refreshControl
                }
            }
        }.frame(height: 30)
    }

    @ViewBuilder private var refreshControl: some View {
        if model.idle {
            IconControl(symbol: "arrow.clockwise", label: "Rescan", action: model.refresh)
        } else {
            ProgressView().controlSize(.small).frame(width: 30,height: 30).accessibilityLabel(model.working)
        }
    }

    @ViewBuilder private var dashboard: some View {
        let amount = model.capacity.map { space($0.free) } ?? "—"
        let pieces = amount.split(separator: " ")
        VStack(spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(pieces[0])).font(.system(size: 50,weight: .semibold,design: .rounded))
                    .tracking(-1.6).monospacedDigit()
                    .contentTransition(still ? .identity : .numericText())
                    .animation(still ? nil : .easeOut(duration: 0.2), value: amount)
                if pieces.count > 1 {
                    Text(String(pieces[1])).font(.system(size: 25,weight: .medium,design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }.lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityElement(children: .combine)
                .help(model.capacity.map { space($0.total) + " total storage" } ?? "Free space unavailable")
            if let next = model.next, model.amount > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .bold)).accessibilityHidden(true)
                    Text("About " + space(next) + " after cleanup").monospacedDigit()
                        .contentTransition(still ? .identity : .numericText())
                        .animation(still ? nil : .smooth(duration:0.2),value:next)
                }.foregroundStyle(accent).font(.system(size: 13,weight: .medium))
            } else {
                Text(model.capacity.map { space($0.total) + " total storage" } ?? "Free space unavailable")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity).padding(.top, -12).padding(.bottom, 7)

        Button { model.go(.forecast) } label: {
            ForecastLink(model: model)
        }.buttonStyle(.plain).disabled(!model.idle).padding(.top,-6)
        .help("See history, free space goal and storage breakdown")

        if model.scan == nil {
            Text("Checking caches and running apps…").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 116)
        } else {
            VStack(spacing: 0) {
                if model.scan?.activityAvailable == false {
                    note("Couldn’t check running apps. Cleanup is paused.", symbol: "lock")
                        .padding(.vertical, 12)
                } else if model.ready.isEmpty {
                    link("No idle caches", icon: "checkmark.circle", action: {}).disabled(true)
                } else {
                    link("Ready to clear", icon: "square.stack.3d.up", trailing: space(model.amount)) { model.go(.included) }
                }
                if model.inUse > 0 {
                    Divider().padding(.leading, 32)
                    link("In use", icon: "lock", trailing: space(model.inUse)) { model.go(.busy) }
                }
                Divider().padding(.leading, 32)
                link("Find more space", icon: "magnifyingglass",
                     trailing: model.more.isEmpty ? "" : "\(model.more.count) to review") { model.go(.more) }
            }
            .padding(.horizontal, 13).padding(.vertical, 2)
            .background((theme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.5)), in: RoundedRectangle(cornerRadius: 17))
            .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(Color.primary.opacity(contrast == .increased ? 0.4 : 0.075)))
            .disabled(!model.idle)
            if model.scan?.incomplete == true {
                note("Partial scan. Only verified caches are included.", symbol: "info.circle")
            }
        }

        VStack(spacing: 11) {
            if model.amount > 0 || !model.idle {
                primary(model.idle ? "Free up \(space(model.amount))" : model.working,
                        disabled: !model.idle, action: model.clean)
            } else {
                primary(model.ready.isEmpty ? "Scan again" : "Choose caches") {
                    if model.ready.isEmpty { model.refresh() } else { model.go(.included) }
                }
            }
            Button { model.go(.settings) } label: {
                Label(model.codex ? "Caches only · Codex planning" : "Caches only · On this Mac", systemImage: model.codex ? "sparkles" : "lock.shield")
                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
            }.buttonStyle(.plain).disabled(!model.idle).help("Privacy and settings")
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
    }

    private func link(_ title: String, icon: String, trailing: String = "", action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary).frame(width: 22, height: page == .home ? 28 : 19)
                Text(title).lineLimit(1)
                Spacer()
                if !trailing.isEmpty { Text(trailing).foregroundStyle(title == "Ready to clear" ? .primary : .secondary)
                        .fontWeight(title == "Ready to clear" ? .semibold : .regular).monospacedDigit().lineLimit(1) }
                chevron
            }
        }.buttonStyle(HoverRow())
    }

    private func note(_ text: String, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).frame(width: 16)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }.font(.callout).foregroundStyle(.secondary)
    }

    @ViewBuilder private func primary(_ text: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.system(size: 14, weight: .semibold)).lineLimit(1)
        }.buttonStyle(ActionStyle()).disabled(disabled)
    }

    @ViewBuilder private var cacheDetails: some View {
        Text("Selected cache files are permanently removed. Apps can rebuild or download them again. Finish any builds or installs first.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                ForEach(model.ready) { line in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Toggle(line.kind.title, isOn: Binding(get: { !model.excluded.contains(line.kind) },
                                                                 set: { _ in model.toggle(line.kind) }))
                                .toggleStyle(.checkbox).fontWeight(.medium)
                            Spacer()
                            Text(space(line.bytes)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        Text(line.kind.impact).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true).padding(.leading, 19)
                        if let path = line.paths.first {
                            Button("Show in Finder") { model.reveal(path) }.buttonStyle(.link)
                                .font(.caption).help(path).padding(.leading, 19)
                        }
                    }
                }
            }.padding(.vertical, 3).padding(.horizontal, 2)
        }.frame(height: min(315, max(58, CGFloat(model.ready.count) * 76)))
        primary("Done") { model.go(.home) }
    }

    @ViewBuilder private var busyView: some View {
        if let cap = model.capacity {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(space(model.inUse)) in active caches").font(.title3).fontWeight(.semibold)
                Text("Up to \(space(min(cap.total, cap.free + model.amount + model.inUse))) free if all caches become available.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        ScrollView {
            VStack(spacing: 13) {
                ForEach(model.held) { line in
                    HStack(spacing: 10) {
                        Image(systemName: line.kind.symbol).foregroundStyle(.secondary).frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.kind.title).fontWeight(.medium)
                            Text(line.reason ?? "In use").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 3)
                        Text(space(line.bytes)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }.padding(.vertical, 3)
        }.frame(height: min(320, CGFloat(model.held.count) * 49))
        note("Save your work first. Rescan after quitting apps to update the estimate.", symbol: "info.circle")
        primary(model.idle ? "Rescan" : model.working, disabled: !model.idle) {
            model.go(.home)
            model.refresh()
        }
    }

    private func setting(_ label: String, _ binding: Binding<Bool>) -> some View {
        HStack {
            Text(label).font(.body)
            Spacer()
            Toggle(label, isOn: binding).labelsHidden().accessibilityLabel(label)
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Menu bar", selection: Binding(get: { model.number ? (model.insight.barPercent ? 1 : 0) : 2 }, set: { mode in
                model.insight.barPercent = mode == 1
                model.number = mode != 2
            })) {
                Text("GB free").tag(0)
                Text("% free").tag(1)
                Text("Icon").tag(2)
            }.pickerStyle(.segmented)
            link("Goals and alerts", icon: "bell") { model.go(.goals) }
            link("Weekly maintenance", icon: "calendar",trailing: model.upkeep.plan == nil ? "Off" : "On") { model.go(.weekly) }
            setting("Open at login", Binding(get: { model.launches }, set: { _ in model.toggleLogin() }))
            if model.pendingLogin {
                Button("Approve in Login Items…") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(.link)
            }
            Divider()
            setting("Plan with Codex", Binding(get: { model.codex }, set: { on in
                if on { model.go(.consent) } else { model.codex = false }
            }))
            Text(model.codex ? "Sends broad cache types and size ranges to OpenAI when you clean. Switch off for local cleanup." :
                    "Cleanup runs on this Mac. Connect your own ChatGPT account to let Codex sort the selected caches.")
                .fixedSize(horizontal: false, vertical: true).font(.callout).foregroundStyle(.secondary)
            Divider()
            if model.codex || model.hasLogin {
                Button("Sign out of Wiggle Room’s Codex connection") { model.disconnect() }.buttonStyle(.link)
            }
            if model.last != nil { link("Last cleanup", icon: "clock") { model.go(.report) } }
            note("Wiggle Room keeps your preferences and latest totals on this Mac. It never empties Trash.", symbol: "lock.shield")
            HStack {
                Button("Quit Wiggle Room") { NSApp.terminate(nil) }.keyboardShortcut("q")
                Spacer()
                Text("Wiggle Room 1.5").font(.caption).foregroundStyle(.secondary)
            }
        }.disabled(!model.idle).toggleStyle(.switch).controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var consent: some View {
        if model.signingIn {
            if let code = model.deviceCode {
                Text("Enter this one-time code only at auth.openai.com. Never share it with anyone.")
                    .fixedSize(horizontal: false, vertical: true)
                Text(code).font(.system(size: 24,weight: .semibold,design: .monospaced))
                    .frame(maxWidth: .infinity)
                primary("Open OpenAI sign-in") {
                    if let url = URL(string: Ranking.deviceLink) { NSWorkspace.shared.open(url) }
                }
                note("Return to Wiggle Room after signing in. The code expires in a few minutes.", symbol: "clock")
            } else {
                HStack { ProgressView().controlSize(.small); Text("Checking your connection…") }
            }
            Button("Cancel") { model.cancelSignIn() }.frame(maxWidth: .infinity)
        } else {
            Text("Codex can sort the caches you choose and suggest one to review. It can’t add files or run cleanup commands.")
                .fixedSize(horizontal: false, vertical: true)
            note("When you click Free up, OpenAI gets broad cache types and size ranges. Your account’s usage limits apply.", symbol: "arrow.up.circle")
            note("The planner runs separately. It has no access to the cache folders. Sign in with your own ChatGPT account.", symbol: "lock.shield")
            note("Requires ChatGPT in Applications and device login on your account. If planning fails, cleanup continues locally.", symbol: "internaldrive")
            primary("Connect my account") { model.connect() }
            Button("Keep it local") { model.go(.settings) }.buttonStyle(.plain).frame(maxWidth: .infinity)
        }
    }

    private func report(_ receipt: Receipt) -> some View {
        let parts = receipt.parts.sorted { $0.value > $1.value }
        return VStack(alignment: .leading, spacing: 12) {
            if receipt.action == .cache, let delta = receipt.delta, delta > 0, receipt.count > 0 {
                VStack(spacing:4) {
                    Text("+" + space(delta))
                        .font(.system(size:39,weight:.semibold,design:.rounded)).tracking(-1).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Label("More free space",systemImage:"checkmark.circle.fill")
                        .font(.system(size:13,weight:.medium)).foregroundStyle(accent)
                }.frame(maxWidth:.infinity).padding(.top,-8)
            } else {
                Label(receipt.title, systemImage:receipt.count > 0 ? "checkmark.circle.fill" : "info.circle")
                    .font(.title3).fontWeight(.semibold).foregroundStyle(receipt.count > 0 ? accent : Color.secondary)
            }
            HStack {
                Text(receipt.date.formatted(date:.abbreviated,time:.shortened))
                Spacer()
                Text(receipt.count == 1 ? "1 item" : "\(receipt.count.formatted()) items")
            }.font(.callout).foregroundStyle(.secondary)
            VStack(spacing:9) {
                if let before = receipt.before, let after = receipt.after, let delta = receipt.delta {
                    HStack { Text("Free space"); Spacer(); Text("\(space(before)) → \(space(after))").monospacedDigit() }
                    if receipt.action != .cache || delta <= 0 || receipt.count == 0 {
                        HStack {
                            Text("Disk change")
                            Spacer()
                            Text(delta == 0 ? "No change" : (delta > 0 ? "+" : "−") + space(abs(delta))).fontWeight(.medium)
                        }
                    }
                }
                if !parts.isEmpty {
                    Divider()
                    HStack {
                        Text("Caches cleared")
                        Spacer()
                        Text(space(receipt.bytes)).monospacedDigit()
                    }.fontWeight(.semibold)
                    ForEach(parts.prefix(4), id: \.key) { piece in
                        HStack {
                            Text(Kind(rawValue:piece.key)?.title ?? "Caches")
                            Spacer()
                            Text(space(piece.value)).monospacedDigit()
                        }.font(.callout).foregroundStyle(.secondary)
                    }
                    if parts.count > 4 { Text("Plus \(parts.count - 4) other caches").font(.caption).foregroundStyle(.secondary) }
                }
            }.padding(13).background(.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:16))
            if receipt.skipped > 0 {
                note("Skipped \(receipt.skipped) items that changed, were busy or couldn’t be removed.", symbol: "info.circle")
            }
            if receipt.action == .trash {
                note("Files in Trash still take up space. You can restore them in Finder.", symbol: "trash")
            } else if receipt.action == .cloud {
                note("iCloud may take a moment to remove local downloads. Reopen files in Finder to download again.", symbol: "icloud")
            } else {
                note("Shared files and other apps can affect the final amount of free space.", symbol: "internaldrive")
            }
            if receipt.planner == .fallback { note("Codex was unavailable. Wiggle Room used your local selection.", symbol: "info.circle") }
            if receipt.planner == .codex {
                note("Codex prioritized the selected caches.", symbol: "sparkles")
            }
            if let kind = receipt.suggestion, model.held.contains(where: { $0.kind == kind }) {
                link("Review " + kind.title, icon: "lock") { model.go(.busy) }
            }
            if receipt.action == .cache && !model.more.isEmpty {
                link("Review optional items", icon: "folder", trailing: String(model.more.count)) { model.go(.more) }
                    .disabled(!model.idle)
            }
            primary("Done") { model.go(.home) }
        }
    }
}
