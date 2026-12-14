import SwiftUI

enum LocationGlyph {
    case folder, archive, downloads, cloud, tools, npx, playwright, symbols, duplicate, installer

    var symbol: String {
        switch self {
        case .folder: "folder.fill"
        case .archive: "archivebox.fill"
        case .downloads: "arrow.down.circle.fill"
        case .cloud: "icloud.fill"
        case .tools: "hammer.fill"
        case .npx: "shippingbox.fill"
        case .playwright: "safari.fill"
        case .symbols: "iphone"
        case .installer: "shippingbox.fill"
        case .duplicate: "doc.on.doc.fill"
        }
    }

    var tint: Color {
        switch self {
        case .folder: Color(red:0.11,green:0.53,blue:0.53)
        case .archive: Color(red:0.84,green:0.44,blue:0.14)
        case .downloads: Color(red:0.31,green:0.43,blue:0.55)
        case .cloud: Color(red:0.21,green:0.54,blue:0.65)
        case .npx: Color(red:0.86,green:0.18,blue:0.25)
        case .tools, .symbols: Color(red:0.50,green:0.35,blue:0.51)
        case .playwright, .duplicate: Color(red:0.02,green:0.65,blue:0.50)
        case .installer: Color(red:0.78,green:0.46,blue:0.16)
        }
    }

    init(_ reason: Suggestion.Reason) {
        switch reason {
        case .installer: self = .installer
        case .duplicate: self = .duplicate
        case .npx: self = .npx
        case .symbols: self = .symbols
        case .playwright: self = .playwright
        case .cloud: self = .cloud
        }
    }
}

struct LocationIcon: View {
    let glyph: LocationGlyph
    var edge: CGFloat = 34
    var body: some View {
        let rounded = RoundedRectangle(cornerRadius: edge * 0.26,style:.continuous)
        Image(systemName:glyph.symbol)
            .font(.system(size:edge * 0.51, weight:.medium))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.10), radius: 1, y: 1)
            .frame(width:edge,height:edge)
            .background(glyph.tint.gradient,in:rounded)
            .overlay(rounded.strokeBorder(LinearGradient(colors:[.white.opacity(0.48),.black.opacity(0.08)],
                                                         startPoint:.top,endPoint:.bottom),lineWidth:0.8))
            .shadow(color:glyph.tint.opacity(0.15),radius:3,y:1)
            .accessibilityHidden(true)
    }
}

private struct PlaceStyle: ButtonStyle {
    let focused: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth:.infinity, minHeight:61, alignment:.leading)
            .padding(.horizontal,12)
            .contentShape(Rectangle())
            .background(Color.primary.opacity(configuration.isPressed ? 0.12 : (focused ? 0.055 : 0)))
            .scaleEffect(still || !configuration.isPressed ? 1 : 0.986)
            .animation(still ? nil : .smooth(duration:0.125),value:configuration.isPressed)
            .animation(still ? nil : .easeOut(duration:0.125),value:focused)
    }
}

struct FindSpace: View {
    @Bindable var model: Storage
    let screen: Page
    @State private var focus: Int?
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorScheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    private var cloud: Bool { screen == .cloud }
    private var tools: Bool { screen == .tools }
    private var files: [Suggestion] { model.items(for:screen) }
    private var activeTool: String {
        ToolFolders(locations:model.locations).choices.first { $0.1 == model.toolsURL?.path }?.0.title ?? "Developer files"
    }

    @ViewBuilder var body: some View {
        switch screen {
        case .more: hub
        case .developers: developerList
        case .reviewHelp: help
        case .cloud, .tools, .downloads: results
        default: EmptyView()
        }
    }

    private func surface<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        let shape = RoundedRectangle(cornerRadius:18,style:.continuous)
        let fill = theme == .dark ? Color.white.opacity(0.075) : Color.white.opacity(0.62)
        return VStack(spacing:0,content:content)
            .background(solid ? Color(nsColor:.controlBackgroundColor) : fill)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.36 : 0.08),lineWidth:0.8)
                .allowsHitTesting(false))
    }

    private func choice(_ id: Int, _ icon: LocationGlyph, _ title: String, _ detail: String,
                        action: @escaping () -> Void) -> some View {
        Button(action:action) {
            HStack(spacing:11) {
                LocationIcon(glyph:icon)
                VStack(alignment:.leading,spacing:3) {
                    Text(title).font(.system(size:14,weight:.semibold)).lineLimit(1)
                    Text(detail).font(.system(size:12)).foregroundStyle(.secondary)
                        .lineLimit(2).fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength:0)
                Image(systemName:"chevron.right").font(.system(size:11,weight:.semibold))
                    .foregroundStyle(.secondary.opacity(focus == id ? 1 : 0.68))
                    .offset(x:(!still && focus == id) ? 2 : 0).accessibilityHidden(true)
            }
        }
        .buttonStyle(PlaceStyle(focused:focus == id))
        .onHover { inside in
            if inside { focus = id }
            else if focus == id { focus = nil }
        }
        .accessibilityElement(children:.combine)
        .accessibilityLabel(title).accessibilityHint(detail)
    }

    private var divider: some View { Divider().padding(.leading,57) }

    private func summary(_ page: Page) -> String {
        let group = model.items(for:page)
        if !model.idle { return "Checking files…" }
        if group.isEmpty { return "Checked · No matches" }
        let bytes = group.reduce(Int64(0)) { $0 + $1.file.stamp.allocated }
        return space(bytes) + " to review · " + (group.count == 1 ? "1 item" : "\(group.count) items")
    }

    private var hub: some View {
        VStack(spacing:0) {
            FindArtwork(focus:focus)
            Text("Find more space")
                .font(.system(size:21,weight:.semibold)).tracking(-0.22).padding(.top,14)
                .accessibilityAddTraits(.isHeader)
            surface {
                choice(0,.downloads,"Downloads", model.downloads ? summary(.downloads) : "Old installers and duplicate ZIPs") {
                    if model.downloads { model.go(.downloads) }
                    else { model.chooseFolder(Locations.account + "/Downloads") }
                }
                divider
                choice(1,.cloud,"iCloud Drive","Free space, keep files in iCloud") { model.chooseCloudFiles() }
                divider
                choice(2,.tools,"Developer Tools",model.toolsURL == nil ? "npx, Playwright and Xcode" : summary(.tools)) {
                    model.go(model.toolsURL == nil ? .developers : .tools)
                }
                divider
                choice(3,.archive,"Older files","Build files, logs and downloads") { model.go(.archive) }
                divider
                choice(4,.folder,"Explore a folder","Largest items and recent growth") { model.go(.lens) }
            }.disabled(!model.idle).padding(.top,17)
            Label(model.idle ? "You confirm every change." : model.working,
                  systemImage:model.idle ? "hand.raised" : "magnifyingglass")
                .font(.system(size:12,weight:.regular)).foregroundStyle(.secondary)
                .padding(.top,15).accessibilityElement(children:.combine)
        }
        .padding(.top,model.error == nil ? -33 : 0)
    }

    private var developerList: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Choose one folder to check. Finish active builds and tests first.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false, vertical:true)
            surface {
                let locations = ToolFolders(locations:model.locations).choices
                ForEach(Array(locations.enumerated()),id:\.offset) { index, pair in
                    let (reason, path) = pair
                    if index != 0 { divider }
                    choice(index,LocationGlyph(reason),reason.title,toolDetail(reason)) {
                        model.chooseFolder(path,forTools:true)
                    }
                    .help(path)
                }
            }.disabled(!model.idle)
            quiet("Review the whole folder before moving it to Trash.", icon:"folder")
        }
    }

    private func toolDetail(_ reason: Suggestion.Reason) -> String {
        switch reason {
        case .npx: "Tool downloads over 7 days old"
        case .playwright: "Browser builds over 14 days old"
        case .symbols: "Device files over 30 days old"
        default: ""
        }
    }

    private var help: some View {
        VStack(alignment:.leading,spacing:16) {
            guidance("You choose the location","The Mac file picker gives Wiggle Room read and write access to what you select. Choose only the files or folder you want checked.", "folder.badge.plus")
            guidance("You choose what goes","Downloads and developer files go to Trash after you confirm. They still use space until you empty Trash yourself.", "trash")
            guidance("iCloud keeps the original","Wiggle Room checks for a finished upload first. You can download synced files again in Finder.", "icloud")
            quiet("These files stay out of automatic cleanup and Codex planning.",icon:"lock.shield")
            Button("Done") { model.go(.more) }.buttonStyle(ActionStyle())
        }
    }

    private func guidance(_ title: String, _ detail: String, _ icon: String) -> some View {
        HStack(alignment:.top,spacing:12) {
            Image(systemName:icon).font(.system(size:17,weight:.medium)).frame(width:24).foregroundStyle(.secondary)
            VStack(alignment:.leading,spacing:4) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }
    }

    private func quiet(_ text: String, icon: String) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:7) {
            Image(systemName:icon).frame(width:16)
            Text(text).fixedSize(horizontal:false,vertical:true)
        }.font(.system(size:11.5)).foregroundStyle(.secondary)
    }

    private var results: some View {
        let items = files
        let issues = cloud ? model.cloudErrors : (tools ? [] : model.scan?.extraErrors ?? [])
        let selected = items.filter { model.selected.contains($0.id) }
        let total = selected.reduce(Int64(0)) { $0 + $1.file.stamp.allocated }
        return VStack(alignment:.leading,spacing:13) {
            if !model.idle && items.isEmpty {
                status("Checking files…","Any matches will appear here.","magnifyingglass")
            } else if items.isEmpty {
                status(issues.isEmpty ? "No matches" : "Nothing to review",emptyText, "checkmark.circle")
            } else {
                VStack(alignment:.leading,spacing:4) {
                    Text(space(items.reduce(Int64(0)) { $0 + $1.file.stamp.allocated }) + " to review")
                        .font(.system(size:21,weight:.semibold,design:.rounded)).monospacedDigit()
                        .accessibilityAddTraits(.isHeader)
                    Text(cloud ? "Select local copies. Originals stay in iCloud." :
                        (tools ? "Check folder contents before moving to Trash." : "Choose the files you want to move to Trash."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                surface {
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:0) {
                            ForEach(items) { item in
                                if item.id != items.first?.id { Divider().padding(.leading,38) }
                                reviewRow(item)
                            }
                        }
                    }
                    .frame(height:min(222,CGFloat(items.count)*74))
                    .scrollBounceBehavior(.basedOnSize)
                }
                HStack {
                    Text("\(selected.count) selected")
                    Spacer()
                    Text(space(total)).monospacedDigit().fontWeight(.semibold)
                }
                .font(.system(size:12.5)).foregroundStyle(.secondary)
                .contentTransition(still ? .identity : .numericText()).animation(still ? nil : .smooth(duration:0.2),value:total)
            }
            ForEach(issues,id:\.self) { quiet($0,icon:"info.circle") }
            if !items.isEmpty {
                Button(action:model.confirmReview) {
                    Text(cloud ? "Remove Local Downloads…" : "Move to Trash…").font(.system(size:14, weight:.semibold))
                }.buttonStyle(ActionStyle()).disabled(selected.isEmpty || !model.idle)
            }
            if !cloud {
                Button(tools ? "Stop checking " + activeTool : "Stop checking Downloads") {
                    model.stopReview(tools)
                }.buttonStyle(.plain).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth:.infinity).help("End access to this folder")
            } else if items.isEmpty && model.idle {
                Button("Choose another location") { model.go(.more) }.buttonStyle(ActionStyle())
            }
        }.disabled(!model.idle)
    }

    private var emptyText: String {
        if cloud { return "Only fully synced files with a local copy qualify." }
        if tools { return "No older folders matched the checks for " + activeTool + "." }
        return "No old installers or identical ZIP files turned up in Downloads."
    }

    private func status(_ title: String,_ description: String,_ symbol: String) -> some View {
        VStack(spacing:8) {
            Image(systemName:symbol).font(.system(size:32,weight:.medium)).foregroundStyle(.secondary)
            Text(title).font(.system(size:18,weight:.semibold))
            Text(description).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal:false,vertical:true)
        }.frame(maxWidth:.infinity,minHeight:175).padding(.horizontal,12)
    }

    private func reviewRow(_ item: Suggestion) -> some View {
        HStack(alignment:.center,spacing:8) {
            Toggle(isOn:Binding(get:{ model.selected.contains(item.id) },set:{ isOn in
                guard model.page == screen, model.idle else { return }
                if isOn { model.selected.insert(item.id) } else { model.selected.remove(item.id) }
            })) {
                VStack(alignment:.leading,spacing:3) {
                    HStack(spacing:5) {
                        Text(item.file.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength:0)
                        Text(space(item.file.stamp.allocated)).font(.callout).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    }
                    Text(item.reason == .installer ? "Installer · Over 14 days old" : item.reason.title).font(.system(size:11.5)).foregroundStyle(.secondary).lineLimit(1)
                    Text(item.reason == .installer ? "Check the contents before moving it." : item.detail).font(.system(size:11.5)).foregroundStyle(.secondary)
                        .lineLimit(2).truncationMode(.middle).fixedSize(horizontal:false,vertical:true)
                }.contentShape(Rectangle())
            }.toggleStyle(.checkbox).help(item.file.path)
            Button { model.reveal(item.file.path) } label: {
                Image(systemName:"arrow.up.forward.square").font(.system(size:14,weight:.medium)).frame(width:24,height:28)
            }.buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Show in Finder").accessibilityLabel("Show " + item.file.name + " in Finder")
        }
        .padding(.horizontal,12).frame(height:73)
    }
}
