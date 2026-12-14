import SwiftUI
import AppKit

private let gigabyte = StorageFacts.unit

private func deltaText(_ bytes: Int64) -> String {
    (bytes < 0 ? "−" : bytes > 0 ? "+" : "") + space(abs(bytes))
}

private struct HistoryChart: View {
    let points: [Trend.Sample]
    var target: Int64?
    var compact = false
    var tone: Color = .accentColor
    @Environment(\.accessibilityReduceMotion) var still
    @Environment(\.colorSchemeContrast) var contrast
    @State private var hovered: CGFloat?
    @State private var appeared = false

    private var start: Date { points.first?.date ?? .now }
    private var span: Double { max(1, points.last?.date.timeIntervalSince(start) ?? 0) }
    private func x(_ point: Trend.Sample) -> CGFloat { point.date.timeIntervalSince(start) / span }
    private var nearest: Trend.Sample? {
        guard let hovered else { return nil }
        return points.min { abs(x($0) - hovered) < abs(x($1) - hovered) }
    }

    var body: some View {
        Canvas { context,size in
            guard let first = points.first, let last = points.last else { return }
            let inset: CGFloat = compact ? 2 : 5
            let w = size.width - 2*inset, h = size.height - 2*inset
            let low = Double(points.map(\.free).min() ?? 0)
            let high = Double(points.map(\.free).max() ?? 0)
            let pad = max(0.5e9, (high - low) * 0.18)
            let lower = max(0, low-pad)
            let upper = max(lower + 1, high + pad)
            func y(_ v: Int64) -> CGFloat { inset + h * ((upper - Double(v)) / (upper - lower)) }
            @MainActor func loc(_ s: Trend.Sample) -> CGPoint {
                CGPoint(x: points.count == 1 ? inset : inset + w * x(s), y: y(s.free))
            }
            if !compact {
                for n in 0...3 {
                    let yy = inset + h * CGFloat(n) / 3
                    var grid = Path()
                    grid.move(to:CGPoint(x:inset,y:yy)); grid.addLine(to:CGPoint(x:w + inset,y:yy))
                    context.stroke(grid, with:.color(.secondary.opacity(0.17)), style: StrokeStyle(lineWidth:0.6,dash:[2,3]))
                }
                if let target, Double(target) > lower, Double(target) < upper {
                    var rule = Path()
                    rule.move(to: CGPoint(x:inset,y:y(target))); rule.addLine(to:CGPoint(x:w+inset,y:y(target)))
                    context.stroke(rule,with:.color(.orange),style:StrokeStyle(lineWidth:1.3,dash:[4,3]))
                }
            }
            var line = Path()
            line.move(to: loc(first))
            for s in points.dropFirst() { line.addLine(to:loc(s)) }
            var area = line
            area.addLine(to:CGPoint(x:loc(last).x,y:size.height))
            area.addLine(to:CGPoint(x:inset,y:size.height))
            area.closeSubpath()
            context.fill(area,with:.linearGradient(Gradient(colors:[tone.opacity(0.30), tone.opacity(0.01)]),
                startPoint:.zero,endPoint:CGPoint(x:0,y:size.height)))
            context.stroke(line,with:.color(tone),style:StrokeStyle(lineWidth:compact ? 1.5 : 2.45,lineCap:.round,lineJoin:.round))
            let point = loc(nearest ?? last)
            if nearest != nil {
                var cursor = Path()
                cursor.move(to:CGPoint(x:point.x,y:0))
                cursor.addLine(to:CGPoint(x:point.x,y:size.height))
                context.stroke(cursor,with:.color(tone.opacity(0.65)),lineWidth:1)
            }
            let r: CGFloat = compact ? 2 : 3.65
            context.fill(Path(ellipseIn:CGRect(x:point.x-r,y:point.y-r,width:2*r,height:2*r)),with:.color(tone))
        }
        .onContinuousHover { phase in
            if !compact, case let .active(location) = phase { hovered = location.x / 292 }
            else { hovered = nil }
        }
        .overlay(alignment:.topTrailing) {
            if let nearest {
                Text(nearest.date.formatted(.dateTime.month(.abbreviated).day()) + "   " + space(nearest.free))
                    .monospacedDigit().font(.caption).padding(5).background(.regularMaterial,in:Capsule())
                    .allowsHitTesting(false)
            }
        }
        .opacity(still || appeared ? 1 : 0.65)
        .onAppear { withAnimation(still ? nil : .easeOut(duration:0.22)) { appeared = true } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Free space history")
        .accessibilityValue(points.map { $0.date.formatted(.dateTime.month(.abbreviated).day()) + " " + space($0.free) }.joined(separator:", "))
    }
}

struct ForecastLink: View {
    @Bindable var model: Storage
    @Environment(\.colorScheme) var theme
    var body: some View {
        let log = model.insight
        let points = log.trend.recent(days:14)
        let low = model.targetGap > 0
        let hue = low ? (theme == .dark ? Color.orange : Color(red:0.62,green:0.30,blue:0.025)) : Color.accentColor
        HStack(spacing:9) {
            if points.count > 1 {
                HistoryChart(points:points,compact:true,tone:hue).frame(width:58,height:22)
            } else {
                Image(systemName: "chart.xyaxis.line").font(.body).foregroundStyle(hue)
            }
            if low {
                Text(space(model.targetGap) + " below goal")
            } else if let days = log.trend.daysUntil() {
                Text("Full in about \(days) " + (days == 1 ? "day" : "days"))
            } else {
                Text("Storage forecast")
            }
            Spacer(minLength:0)
            Image(systemName: "chevron.right").font(.system(size:10,weight:.semibold)).foregroundStyle(.secondary)
        }.font(.system(size:12.5,weight:.medium)).lineLimit(1)
            .padding(.horizontal,13).frame(height:38).background(hue.opacity(0.075),in:Capsule())
            .contentShape(Capsule())
    }
}

struct ForecastView: View {
    @Bindable var model: Storage
    let page: Page
    @State private var days = 30
    @State private var copied = false
    @State private var confirmErase = false
    @State private var custom: Set<Kind>?
    @State private var important: Int64?
    @State private var swap: Int64?
    @Environment(\.colorScheme) var theme
    private var monitor: Insight { model.insight }
    private var trend: Trend { monitor.trend }
    private var target: Int64 { model.capacity.map { monitor.target($0) } ?? 0 }
    private var tint: Color { theme == .dark ? Color(red:0.38,green:0.84,blue:0.78) : Color(red:0.03,green:0.42,blue:0.38) }
    private var cap: Capacity? { model.capacity }
    var body: some View {
        switch page {
        case .forecast: overview
        case .system: system
        case .selection: selection
        case .timeline: timeline
        case .goals: goals
        default: EmptyView()
        }
    }

    private func card<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        VStack(alignment:.leading,spacing:9,content:content)
            .frame(maxWidth:.infinity,alignment:.leading).padding(14)
            .background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:16,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(.primary.opacity(0.06)))
    }

    private func explain(_ s: String) -> some View {
        Text(s).font(.system(size:12)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    }

    private func go(_ name: String,_ symbol: String,_ route: Page,_ value: String = "") -> some View {
        Button { model.go(route) } label: {
            HStack(spacing:9) {
                Image(systemName:symbol).foregroundStyle(.secondary).frame(width:19)
                Text(name).fontWeight(.medium)
                Spacer(minLength:1)
                if !value.isEmpty { Text(value).monospacedDigit().foregroundStyle(.secondary) }
                Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold)).foregroundStyle(.tertiary)
            }.font(.system(size:13)).lineLimit(1).frame(height:26).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!model.idle)
    }

    private var range: some View {
        Picker("Time period", selection:$days) {
            Text("2 weeks").tag(14)
            Text("30 days").tag(30)
            Text("4 months").tag(120)
        }.labelsHidden().pickerStyle(.segmented).controlSize(.small)
    }

    private var forecastHeader: String {
        if !monitor.recordHistory { return "History paused" }
        if let n = trend.daysUntil() {
            if n == 0 { return "Disk full" }
            return "About \(n) " + (n == 1 ? "day left" : "days left")
        }
        guard let speed = trend.dailyUse else { return "Learning your pace" }
        if speed == 0 { return "Holding steady" }
        return speed < 0 ? "Free space is growing" : "Over a year left"
    }

    private var forecastDetail: String {
        guard monitor.recordHistory else { return "Enable history in Goals and alerts to see a forecast." }
        guard let speed = trend.dailyUse else {
            return "\(trend.recent(days:14).count) of 5 days recorded in the last two weeks."
        }
        if speed == 0 { return "No typical daily change over the past two weeks." }
        let rate = space(abs(speed)) + (speed > 0 ? " used per day" : " gained per day")
        if let n = trend.daysUntil(), n > 0, let date = Calendar.current.date(byAdding:.day,value:n,to:.now) {
            return rate + " · Full around " + date.formatted(.dateTime.month(.abbreviated).day())
        }
        return rate + " over the last two weeks."
    }

    private var overview: some View {
        let history = trend.recent(days:days)
        return VStack(alignment:.leading,spacing:14) {
            card {
                Text(forecastHeader).font(.system(size:24,weight:.semibold,design:.rounded)).tracking(-0.45)
                explain(forecastDetail)
                if history.count > 1, let first = history.first, let last = history.last {
                    HistoryChart(points:history,target:target,tone:tint).frame(height:91)
                    HStack {
                        Text(first.date.formatted(.dateTime.month(.abbreviated).day()) + " · " + space(first.free))
                        Spacer()
                        Text(last.date.formatted(.dateTime.month(.abbreviated).day()) + " · " + space(last.free))
                    }.font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    range
                } else if let cap {
                    ProgressView(value:Double(cap.free),total:Double(max(1,cap.total))).tint(tint)
                    explain(space(cap.free) + " free of " + space(cap.total))
                }
            }
            card {
                go("What changed", "arrow.up.arrow.down", .timeline)
                Divider()
                go("System storage","internaldrive", .system)
                Divider()
                go("Goals and alerts","bell",.goals,space(target))
            }
            Button { model.go(.selection) } label: {
                Text(model.targetGap > 0 ? "Plan for \(space(model.targetGap)) more" : "Review your cleanup plan").fontWeight(.semibold)
            }.buttonStyle(ActionStyle()).disabled(!model.idle)
        }
    }

    private var timeline: some View {
        let changes = trend.changes(days:days).filter { $0.value != 0 }.sorted { abs($0.value) > abs($1.value) }
        let samples = trend.recent(days:days)
        return VStack(alignment:.leading,spacing:12) {
            range
            if let start = samples.first, let end = samples.last, start.date != end.date {
                card {
                    Text(end.free == start.free ? "No net change" : space(abs(end.free - start.free)) + (end.free < start.free ? " less free" : " more free")).font(.system(size:22,weight:.semibold,design:.rounded))
                    explain(start.date.formatted(date:.abbreviated,time:.omitted) + " to " + end.date.formatted(date:.abbreviated,time:.omitted))
                    if let lowest = samples.min(by: { $0.free < $1.free }) {
                        explain("Lowest reading   " + space(lowest.free) + " on " + lowest.date.formatted(.dateTime.month(.abbreviated).day()))
                    }
                }
            }
            if let pair = trend.comparison(days:days) {
                Text("Cache size changes").fontWeight(.semibold)
                explain(pair.from.date.formatted(.dateTime.month(.abbreviated).day()) + " to " +
                        pair.to.date.formatted(.dateTime.month(.abbreviated).day()) + " · Eligible and busy caches")
                if changes.isEmpty { explain("No change in tracked cache sizes.") }
                else {
                    ScrollView {
                        VStack(spacing:11) {
                            ForEach(changes,id:\.key) { change in
                                if let name = Kind(rawValue: change.key)?.title {
                                    HStack {
                                        Text(name)
                                        Spacer()
                                        Text(deltaText(change.value)).monospacedDigit().foregroundStyle(change.value < 0 ? tint : Color.primary)
                                    }
                                }
                            }
                        }.padding(.vertical,4)
                    }.frame(height:min(150,CGFloat(changes.count)*29))
                }
            } else { explain("Cache changes appear after complete scans on two different days. Your disk can also change outside these folders.") }
            card { go("Explore a folder","folder",.lens) }
        }
    }

    private var selection: some View {
        let picked = (custom ?? model.suggested).intersection(Set(model.included.map(\.kind)))
        let bytes = model.included.filter { picked.contains($0.kind) }.reduce(Int64.zero){$0 + $1.bytes}
        let gap = max(0,model.targetGap - bytes)
        return VStack(alignment:.leading,spacing:12) {
            card {
                Text(space(min(cap?.total ?? 0, (cap?.free ?? 0) + bytes)) + " free after cleanup")
                    .font(.system(size:18,weight:.semibold,design:.rounded)).lineLimit(1).minimumScaleFactor(0.75)
                explain(model.targetGap == 0 ? "You’ve reached your goal. No cleanup needed." :
                     gap > 0 ? "Estimate · You’d still need \(space(gap)) to reach your goal." :
                     "Estimate · Enough to reach your \(space(target)) goal.")
            }
            if !model.included.isEmpty {
                ScrollView {
                    VStack(alignment:.leading,spacing:11) {
                        ForEach(model.included) { row in
                            HStack {
                                Toggle(row.kind.title,isOn:Binding(get:{picked.contains(row.kind)},set:{ on in
                                    var next = picked
                                    if on { next.insert(row.kind) } else { next.remove(row.kind) }
                                    custom = next
                                })).toggleStyle(.checkbox)
                                Spacer()
                                Text(space(row.bytes)).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }.padding(3)
                }.frame(height:min(154,CGFloat(model.included.count)*30))
                explain("Selected caches are permanently deleted. Finish builds and installs first. Apps may need to download files again.")
                Button { custom = picked; model.clean(kinds:picked) } label: {
                    Text(model.idle ? "Clear \(space(bytes))" : model.working).fontWeight(.semibold)
                }.buttonStyle(ActionStyle()).disabled(picked.isEmpty || !model.idle)
            } else { explain("No idle caches selected. Check Find more space for other options.") }
            go("Find more space","magnifyingglass",.more)
            Button {
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(model.shareText(for: picked), forType:.string)
            } label: { Label(copied ? "Copied · No names or paths" : "Copy anonymous summary for an agent",systemImage:"doc.on.doc") }
                .buttonStyle(.link).font(.callout).help("Copies broad cache groups and size ranges from the displayed selection. Nothing is sent.")
        }.disabled(!model.idle)
        .onChange(of: picked) { copied = false }
    }

    private var goals: some View {
        @Bindable var info = monitor
        return VStack(alignment:.leading,spacing:12) {
            card {
                HStack {
                    Text("Keep free").fontWeight(.medium)
                    Spacer()
                    Text(space(target)).monospacedDigit().fontWeight(.semibold)
                    Stepper("Goal in GB", value:$info.goal,in:1...maximumGoal).labelsHidden()
                }
                Slider(value:Binding(get:{ Double(min(maximumGoal,info.goal)) },set:{ info.goal = Int($0) }),in:1...Double(maximumGoal),step:1)
                    .accessibilityLabel("Free space goal in gigabytes")
                if model.targetGap > 0 { explain("You’re \(space(model.targetGap)) below your goal.") }
                else if let count = trend.daysUntil(target:target), count > 0 {
                    explain("At this pace, you’ll reach your goal in about \(count) days.")
                } else { explain("You have enough free space for this goal.") }
            }
            card {
                Toggle("Warn me about low space",isOn:Binding(get:{info.warnings},set:{info.configure(false,enabled:$0)}))
                explain("Below your goal, within a week of it, or critically low.")
                Divider()
                Toggle("Weekly storage review",isOn:Binding(get:{info.weekly},set:{info.configure(true,enabled:$0)}))
                explain("Get a reminder if a weekly scan finds at least 1 GB of idle caches. This reminder only checks sizes.")
                if let error = info.notificationError { explain(error) }
                if info.warnings || info.weekly {
                    Button((info.paused ?? .distantPast) > Date() ? "Resume alerts" : "Pause for 24 hours") {
                        info.paused = (info.paused ?? .distantPast) > Date() ? nil : .now.addingTimeInterval(86400)
                    }.buttonStyle(.link)
                }
            }.disabled(info.deciding)
            card {
                Toggle("Save daily history",isOn: $info.recordHistory)
                explain("Up to 120 days of space and cache totals on this Mac. Turning this off clears history.")
                Button("Clear history…") { confirmErase = true }.buttonStyle(.link)
                    .alert("Clear local storage history?",isPresented:$confirmErase) {
                        Button("Cancel",role:.cancel) {}
                        Button("Clear history",role:.destructive) { info.erase() }
                    } message: { Text("This also clears saved folder comparisons. The forecast will need five new days of readings.") }
            }
        }.toggleStyle(.switch).controlSize(.small)
    }
    private var maximumGoal: Int { max(2,min(2000,Int((cap?.total ?? 1000*gigabyte)/gigabyte))) }

    private var system: some View {
        VStack(alignment:.leading,spacing:11) {
            if let cap {
                card {
                    Text("\(StorageFacts.percent(cap))% free").font(.system(size:21,weight:.semibold,design:.rounded))
                    ProgressView(value:Double(cap.total-cap.free),total:Double(max(1,cap.total))).tint(tint)
                    explain(space(cap.total - cap.free) + " used · " + space(cap.free) + " free now")
                    if let important, important > cap.free {
                        explain("macOS estimates up to \(space(important-cap.free)) more may be available for important writes. This isn’t counted as free.")
                    }
                }
            }
            card {
                HStack { Text("Memory swap").fontWeight(.medium); Spacer(); Text(swap.map { space($0) } ?? "Unavailable") }
                explain("macOS uses disk space when memory is busy. Close unused apps to reduce demand.")
                Divider()
                Text("System Data").fontWeight(.medium)
                explain("Local snapshots, indexes and temporary files change as macOS works. Their exact sizes aren’t visible here. Let macOS manage them.")
                Button("Open Storage Settings…") {
                    if let url = URL(string:"x-apple.systempreferences:com.apple.settings.Storage") {
                        NSWorkspace.shared.open(url)
                    }
                }.buttonStyle(.link)
            }
            card {
                go("Older files","archivebox",.archive)
                Divider()
                go("Explore a folder","folder",.lens)
            }
        }.onAppear {
            important = StorageFacts.importantCapacity()
            swap = StorageFacts.swapUsed()
        }
    }
}
