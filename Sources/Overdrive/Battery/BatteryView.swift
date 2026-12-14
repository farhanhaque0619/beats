import AppKit
import SwiftUI

/// The colour used for battery numbers, bars and charts.
enum BatteryTheme: String, CaseIterable, Identifiable {
    case accent, green, blue, plum, gold, rose, graphite, ink

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accent: "Match Overdrive"
        case .green: "Green"
        case .blue: "Blue"
        case .plum: "Plum"
        case .gold: "Gold"
        case .rose: "Rose"
        case .graphite: "Graphite"
        case .ink: "Black & White"
        }
    }

    var color: Color {
        switch self {
        case .accent: Theme.accent
        case .green: Color(red: 0.20, green: 0.70, blue: 0.42)
        case .blue: Color(red: 0.25, green: 0.52, blue: 0.96)
        case .plum: Color(red: 0.58, green: 0.36, blue: 0.80)
        case .gold: Color(red: 0.82, green: 0.62, blue: 0.20)
        case .rose: Color(red: 0.90, green: 0.38, blue: 0.52)
        case .graphite: Color(nsColor: .systemGray)
        case .ink: Color.primary
        }
    }

    static func named(_ name: String) -> BatteryTheme { BatteryTheme(rawValue: name) ?? .accent }
}

/// What's using the battery: AI agents and apps ranked by how fast they drain it, with the
/// switches to do something about it.
struct BatteryView: View {
    @EnvironmentObject private var usage: BatteryUsage
    @AppStorage(SettingsKey.batteryTheme) private var themeName = BatteryTheme.accent.rawValue
    @State private var query = ""
    @State private var showsAllApps = false
    @State private var quitting: OwnerUsage?
    @FocusState private var isSearching: Bool
    @AppStorage(SettingsKey.equalizerOnly) private var equalizerOnly = false

    private static let shortList = 8

    var body: some View {
        if equalizerOnly {
            PageScroll {
                PageHeader(symbol: "battery.75percent", title: "Battery",
                           subtitle: "What each app and AI agent is using.")
                EqualizerOnlyNotice()
                BatteryControlsCard()
            }
            .navigationTitle("Battery")
        } else {
            live
        }
    }

    private var live: some View {
        let tint = BatteryTheme.named(themeName).color
        return PageScroll {
            BatteryBrief(tint: tint, themeName: $themeName)

            if let message = usage.message {
                Label(message, systemImage: "info.circle")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassSurface(cornerRadius: 100)
                    .transition(.opacity)
            }

            if !usage.paused.isEmpty {
                PausedCard()
            }

            searchField

            if usage.usage.isEmpty {
                Text("Taking the first reading. This takes a couple of seconds.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            } else {
                agentsCard(tint)
                appsCard(tint)
            }

            HStack(alignment: .top, spacing: 16) {
                SessionCard()
                BatteryControlsCard()
            }
            BatteryHistoryCard(tint: tint)
        }
        .navigationTitle("Battery")
        .tint(tint)
        .animation(.smooth(duration: 0.3), value: usage.paused)
        .animation(.smooth(duration: 0.3), value: usage.message)
        .onAppear { usage.start("battery-page") }
        .onDisappear { usage.stop("battery-page") }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isSearching = true
                } label: {
                    Label("Find an App", systemImage: "magnifyingglass")
                }
                .keyboardShortcut("f", modifiers: .command)
                .help("Find an app (⌘F)")
            }
        }
        .confirmationDialog(
            "Quit \(quitting?.name ?? "this app")?",
            isPresented: Binding(get: { quitting != nil }, set: { if !$0 { quitting = nil } })
        ) {
            Button("Quit") {
                if let owner = quitting { usage.quit(owner) }
                quitting = nil
            }
        } message: {
            Text(quitting?.bundlePath == nil
                 ? "It’s asked to stop, the same as closing it in Terminal. Anything it was in the middle of is interrupted."
                 : "It quits normally, so it can ask you to save first.")
        }
    }

    // MARK: Search

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespaces) }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Find an app or agent", text: $query)
                .textFieldStyle(.plain)
                .focused($isSearching)
                .onExitCommand {
                    query = ""
                    isSearching = false
                }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear")
            } else {
                Text("⌘F")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .glassSurface(cornerRadius: 14)
    }

    private func matches(_ owner: OwnerUsage) -> Bool {
        let wanted = trimmedQuery
        guard !wanted.isEmpty else { return true }
        if owner.name.localizedCaseInsensitiveContains(wanted) { return true }
        return owner.processes.contains { $0.name.localizedCaseInsensitiveContains(wanted) }
    }

    /// Running apps that match the search but use too little to be on the list.
    private var quietMatches: [OwnerUsage] {
        let wanted = trimmedQuery
        guard !wanted.isEmpty else { return [] }
        let listed = Set(usage.usage.owners.map(\.id))
        var found: [OwnerUsage] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let path = app.bundleURL?.path, let name = app.localizedName,
                  name.localizedCaseInsensitiveContains(wanted) else { continue }
            let bundleName = app.bundleURL?.deletingPathExtension().lastPathComponent ?? name
            let rule = AgentRule.forApp(named: bundleName)
            let key = rule?.owner.key ?? path
            guard !listed.contains(key), !found.contains(where: { $0.id == key }) else { continue }
            found.append(OwnerUsage(id: key, name: rule?.name ?? name, kind: rule == nil ? .app : .agent, bundlePath: path, watts: 0, processes: []))
        }
        return found
    }

    // MARK: Lists

    private func agentsCard(_ tint: Color) -> some View {
        let quiet = quietMatches
        let agents = usage.agents.filter(matches) + quiet.filter { usage.isAgent($0) }
        let top = usage.usage.owners.first?.watts ?? 0
        return Card(title: "AI Agents", symbol: "sparkles",
                    info: "Assistants and coding agents, each with everything it started: a build that Claude Code or Codex kicks off counts toward that agent, not toward Terminal. Only work done on your Mac is counted; what an agent does on its company’s servers doesn’t touch your battery. Right-click any app below to count it as an agent too.",
                    trailing: {
            Text(usage.format(usage.agentWatts))
                .font(.callout.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
        }) {
            if agents.isEmpty {
                Text(trimmedQuery.isEmpty ? "No AI agents are running right now." : "No agents match “\(trimmedQuery)”.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 12) {
                    ForEach(agents) { owner in
                        UsageRow(owner: owner, top: top, tint: tint) { quitting = $0 }
                    }
                }
            }
        }
    }

    private func appsCard(_ tint: Color) -> some View {
        let quiet = quietMatches
        let all = usage.apps.filter(matches) + quiet.filter { !usage.isAgent($0) }
        let isFiltering = !trimmedQuery.isEmpty
        let shown = showsAllApps || isFiltering ? all : Array(all.prefix(Self.shortList))
        let top = usage.usage.owners.first?.watts ?? 0
        return Card(title: "Apps", symbol: "square.grid.2x2",
                    info: "Every app with its helper processes, ranked by how fast it’s using the battery. Things you run in a terminal count toward that terminal. Pause freezes an app for a minute; Quit closes it the normal way. Overdrive’s own row splits into the equalizer and the window and readings; while this page is open it reads your Mac every ten seconds, so Overdrive measures itself working harder than usual.",
                    trailing: {
            Text(usage.format(usage.appWatts))
                .font(.callout.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
        }) {
            if all.isEmpty {
                Text(isFiltering ? "Nothing running matches “\(trimmedQuery)”." : "Nothing is using enough to measure.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 12) {
                    ForEach(shown) { owner in
                        UsageRow(owner: owner, top: top, tint: tint) { quitting = $0 }
                    }
                }
            }
            if !isFiltering, let system = usage.usage.systemWatts {
                Divider()
                SystemRow(watts: system, top: max(top, system), tint: tint)
            }
            if !isFiltering, all.count > Self.shortList {
                Button(showsAllApps ? "Show Fewer" : "Show All \(all.count)") {
                    withAnimation(.smooth(duration: 0.3)) { showsAllApps.toggle() }
                }
                .buttonStyle(.borderless)
            }
        }
    }
}

// MARK: - The brief

/// The top card: charge, time left, and where the battery is going in one line.
private struct BatteryBrief: View {
    @EnvironmentObject private var usage: BatteryUsage
    let tint: Color
    @Binding var themeName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 18) {
                BatteryGlyph(percent: usage.reading?.percent, isPlugged: usage.reading?.onAC ?? true, tint: tint)
                    .frame(width: 92, height: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(headline)
                        .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                    Text(status)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                Menu {
                    Picker("Colour", selection: $themeName) {
                        ForEach(BatteryTheme.allCases) { theme in
                            Text(theme.title).tag(theme.rawValue)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: "paintpalette")
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Choose a colour for the battery page")
                InfoButton("Your Mac counts the energy each app’s processor work uses, and the battery reports how fast it’s draining. Overdrive compares the two. “%/hr” is how many points of a full battery something would use in an hour if it carried on like this, so 4%/hr means four points an hour. Graphics, the screen and system services can’t be pinned on one app, so they’re shown together as Screen & System. These are estimates.")
            }

            if !usage.usage.isEmpty {
                split
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 26)
    }

    private var headline: String {
        if let reading = usage.reading { return "\(reading.percent)%" }
        if let total = usage.usage.totalWatts { return Format.watts(total) }
        return "Power"
    }

    private var status: String {
        guard let reading = usage.reading else { return "This Mac has no battery. Showing what each app draws." }
        if reading.isCharging {
            return reading.minutesRemaining.map { "Charging · full in \(Format.minutes($0))" } ?? "Charging"
        }
        if reading.onAC { return reading.percent >= 100 ? "Fully charged" : "Plugged in, not charging" }
        if let minutes = usage.minutesLeft { return "About \(Format.minutes(minutes)) left" }
        return "On battery"
    }

    private var split: some View {
        let snapshot = usage.usage
        let agents = usage.agentWatts
        let apps = usage.appWatts
        let system = snapshot.systemWatts ?? 0
        return VStack(alignment: .leading, spacing: 12) {
            Text(sentence(snapshot))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SplitBar(parts: [agents, apps, system], tint: tint)
                .frame(height: 10)
            HStack(alignment: .top, spacing: 28) {
                SplitLegend(title: "AI agents", value: usage.format(agents), color: tint)
                SplitLegend(title: "Other apps", value: usage.format(apps), color: tint.opacity(0.55))
                if snapshot.systemWatts != nil {
                    SplitLegend(title: "Screen & system", value: usage.format(system), color: tint.opacity(0.25))
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func sentence(_ snapshot: UsageSnapshot) -> String {
        var text: String
        if let total = snapshot.totalWatts {
            let amount = usage.format(total)
            if !usage.hasBattery {
                text = "Your Mac is drawing \(amount) right now."
            } else if snapshot.onBattery {
                text = "Your Mac is using \(amount) of its battery right now."
            } else {
                text = "Plugged in. On battery, what’s running now would use \(amount)."
            }
        } else {
            text = "What each app is using right now."
        }
        if !snapshot.isMeasured { text += " This Mac’s chip doesn’t report energy per app, so these are rougher estimates from processor time." }
        return text
    }
}

/// A battery outline filled to the charge level.
private struct BatteryGlyph: View {
    let percent: Int?
    let isPlugged: Bool
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let nub = geo.size.width * 0.05
            let bodyWidth = geo.size.width - nub - 3
            let level = CGFloat(min(max(percent ?? 100, 0), 100)) / 100
            let low = (percent ?? 100) <= 20 && !isPlugged
            HStack(spacing: 3) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: geo.size.height * 0.26, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.35), lineWidth: 2)
                    RoundedRectangle(cornerRadius: geo.size.height * 0.16, style: .continuous)
                        .fill(low ? Color.orange : tint)
                        .frame(width: max((bodyWidth - 10) * level, 6))
                        .padding(5)
                    if isPlugged, percent != nil {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: geo.size.height * 0.42, weight: .bold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.35), radius: 1.5)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(width: bodyWidth)
                Capsule()
                    .fill(Color.primary.opacity(0.35))
                    .frame(width: nub, height: geo.size.height * 0.36)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Battery")
        .accessibilityValue(percent.map { "\($0) percent" } ?? "None")
    }
}

/// One bar divided between agents, apps and the system.
private struct SplitBar: View {
    let parts: [Double]
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let total = max(parts.reduce(0, +), 0.000_1)
            let opacities: [Double] = [1, 0.55, 0.25]
            HStack(spacing: 2) {
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    let width = max((geo.size.width - 4) * CGFloat(part / total), part > 0 ? 3 : 0)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(tint.opacity(opacities[min(index, opacities.count - 1)]))
                        .frame(width: width)
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct SplitLegend: View {
    let title: String
    let value: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
        }
    }
}

// MARK: - Rows

/// The icon for an app, agent or background process.
struct OwnerIcon: View {
    let bundlePath: String?
    let kind: OwnerKind
    var size: CGFloat = 28

    var body: some View {
        Group {
            if let bundlePath {
                Image(nsImage: IconCache.icon(forFile: bundlePath)).resizable()
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.55))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }

    private var symbol: String {
        switch kind {
        case .agent: "sparkles"
        case .app: "app"
        case .process: "gearshape"
        case .other: "ellipsis.circle"
        }
    }
}

/// One app or agent: its share as a bar, its rate, and Pause, Quit and a breakdown.
private struct UsageRow: View {
    @EnvironmentObject private var usage: BatteryUsage
    let owner: OwnerUsage
    /// Watts of the biggest user, which gets the full-width bar.
    let top: Double
    let tint: Color
    let onQuit: (OwnerUsage) -> Void
    @State private var isExpanded = false

    var body: some View {
        let isPaused = usage.isPaused(owner.id)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                OwnerIcon(bundlePath: owner.bundlePath, kind: owner.kind)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(owner.name)
                            .lineLimit(1)
                        if isPaused { Tag(text: "PAUSED") }
                    }
                    ShareBar(fraction: top > 0 ? owner.watts / top : 0, tint: tint)
                }
                Spacer(minLength: 8)
                Text(usage.format(owner.watts))
                    .font(.callout.monospacedDigit().weight(.medium))
                    .frame(minWidth: 76, alignment: .trailing)
                controls(isPaused: isPaused)
            }
            if isExpanded {
                breakdown
                    .transition(.opacity)
            }
        }
        .contextMenu { menu(isPaused: isPaused) }
    }

    @ViewBuilder
    private func controls(isPaused: Bool) -> some View {
        HStack(spacing: 2) {
            if usage.canControl(owner) {
                Button {
                    if isPaused { usage.resume(owner.id) } else { usage.pause(owner) }
                } label: {
                    Image(systemName: isPaused ? "play.circle" : "pause.circle")
                }
                .help(isPaused ? "Resume \(owner.name)" : "Pause \(owner.name) for a minute")
                Button {
                    onQuit(owner)
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .help("Quit \(owner.name)")
            }
            Button {
                withAnimation(.smooth(duration: 0.25)) { isExpanded.toggle() }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 16)
            }
            .help("Show what it’s made of")
            .opacity(owner.processes.isEmpty ? 0 : 1)
            .disabled(owner.processes.isEmpty)
        }
        .buttonStyle(.borderless)
        .frame(width: 78, alignment: .trailing)
    }

    private var breakdown: some View {
        VStack(spacing: 5) {
            ForEach(owner.processes.prefix(8)) { process in
                HStack {
                    Text(process.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(usage.format(process.watts))
                        .monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if owner.processes.count > 8 {
                Text("and \(owner.processes.count - 8) more")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.leading, 40)
        .padding(.trailing, 78)
    }

    @ViewBuilder
    private func menu(isPaused: Bool) -> some View {
        if usage.canControl(owner) {
            Button(isPaused ? "Resume" : "Pause for a Minute") {
                if isPaused { usage.resume(owner.id) } else { usage.pause(owner) }
            }
            Button("Quit…") { onQuit(owner) }
        }
        if owner.kind == .app {
            let counts = usage.isAgent(owner)
            Button(counts ? "Stop Counting as an AI Agent" : "Count as an AI Agent") {
                usage.setCountsAsAgent(owner.name, !counts)
            }
        }
        if let path = owner.bundlePath {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
        }
    }
}

/// Screen, system and everything that can't be pinned on one app.
private struct SystemRow: View {
    @EnvironmentObject private var usage: BatteryUsage
    let watts: Double
    let top: Double
    let tint: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "display")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("Screen & System")
                    InfoButton("The display, graphics, Wi-Fi, speakers and macOS’s own services. This is the total the battery reports minus what the apps above account for. A brighter screen is usually the biggest part of it.")
                }
                ShareBar(fraction: top > 0 ? watts / top : 0, tint: tint.opacity(0.45))
            }
            Spacer(minLength: 8)
            Text(usage.format(watts))
                .font(.callout.monospacedDigit().weight(.medium))
                .frame(minWidth: 76, alignment: .trailing)
            Color.clear.frame(width: 78, height: 1)
        }
    }
}

/// A thin bar showing one row's share of the biggest user.
private struct ShareBar: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let clamped = CGFloat(min(max(fraction, 0), 1))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.07))
                Capsule()
                    .fill(tint)
                    .frame(width: max(geo.size.width * clamped, clamped > 0 ? 4 : 0))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// Apps that are frozen, kept at the top so Resume is always in reach.
private struct PausedCard: View {
    @EnvironmentObject private var usage: BatteryUsage

    var body: some View {
        Card(title: "Paused", symbol: "pause.circle",
             info: "A paused app is frozen: it uses no processor and may look like it has stopped responding. It carries on by itself after a minute, even if Overdrive quits in the meantime.") {
            VStack(spacing: 10) {
                ForEach(usage.paused) { entry in
                    HStack(spacing: 12) {
                        OwnerIcon(bundlePath: entry.bundlePath, kind: .agent, size: 24)
                        Text(entry.name)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text("Resumes in")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Text(entry.until, style: .timer)
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button("Resume Now") { usage.resume(entry.id) }
                    }
                }
            }
        }
    }
}

// MARK: - Since unplugged

/// A running total of what has used the battery since the charger came out.
private struct SessionCard: View {
    @EnvironmentObject private var usage: BatteryUsage

    private struct Line: Identifiable {
        let id: String
        let name: String
        let value: String
        var isAgent = false
    }

    var body: some View {
        let session = usage.session
        Card(title: session?.ended == nil ? "Since Unplugged" : "Last Time on Battery", symbol: "clock.arrow.circlepath",
             info: "Overdrive adds up what each app used while your Mac ran on battery, as points of a full charge. On battery it takes one light reading a minute for this, even with its window closed. You can turn that off in Settings › Battery.") {
            if let session, session.percentUsed > 0 || session.awakeSeconds > 60 {
                Text(headline(session))
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 8) {
                    ForEach(lines(session)) { line in
                        HStack {
                            Text(line.name)
                                .lineLimit(1)
                            if line.isAgent { Tag(text: "AI") }
                            Spacer(minLength: 8)
                            Text(line.value)
                                .font(.callout.monospacedDigit().weight(.medium))
                        }
                    }
                }
            } else {
                Text(usage.hasBattery
                     ? "Unplug your Mac and Overdrive keeps a running total of what uses the battery."
                     : "This Mac has no battery to keep a total for.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func headline(_ session: BatterySession) -> String {
        let minutes = Int(session.duration / 60)
        return "Used \(session.percentUsed)% in \(Format.minutes(max(minutes, 1)))"
    }

    private func lines(_ session: BatterySession) -> [Line] {
        func text(_ wattHours: Double) -> String {
            guard let percent = session.percent(of: wattHours) else { return String(format: "%.1f Wh", wattHours) }
            return percent < 0.1 ? "<0.1%" : String(format: "%.1f%%", percent)
        }
        let ranked = session.entries.sorted { $0.value.wattHours > $1.value.wattHours }
        var lines = ranked.prefix(5).map { key, entry in
            Line(id: key, name: entry.name, value: text(entry.wattHours),
                 isAgent: entry.kind == .agent || usage.customAgents.contains(entry.name.lowercased()))
        }
        let rest = ranked.dropFirst(5).reduce(0) { $0 + $1.value.wattHours }
        if rest > 0 { lines.append(Line(id: "rest", name: "Everything else", value: text(rest))) }
        if session.systemWattHours > 0 {
            lines.append(Line(id: "system", name: "Screen & system", value: text(session.systemWattHours)))
        }
        // Whatever the battery lost that wasn't measured: mostly sleep.
        let measured = session.entries.values.reduce(session.systemWattHours) { $0 + $1.wattHours }
        if let accounted = session.percent(of: measured), Double(session.percentUsed) - accounted >= 1 {
            lines.append(Line(id: "asleep", name: "Asleep or not measured",
                              value: String(format: "%.0f%%", Double(session.percentUsed) - accounted)))
        }
        return lines
    }
}

// MARK: - Controls

/// Low Power Mode and the way to macOS's own charge limit.
private struct BatteryControlsCard: View {
    @EnvironmentObject private var usage: BatteryUsage

    var body: some View {
        Card(title: "Controls", symbol: "switch.2") {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Low Power Mode")
                    Text(usage.skipsPassword
                         ? "Dims the screen slightly and slows background work."
                         : "Dims the screen slightly and slows background work. macOS asks for your password to switch it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if usage.isChangingLowPowerMode {
                    ProgressView().controlSize(.small)
                }
                Toggle("Low Power Mode", isOn: Binding(
                    get: { usage.isLowPowerMode },
                    set: { usage.setLowPowerMode($0) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(usage.isChangingLowPowerMode)
            }
            if usage.hasBattery {
                Divider()
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Charge Limit")
                        Text(chargeDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("Battery Settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                if let reading = usage.reading {
                    Divider()
                    HStack(spacing: 24) {
                        if let health = reading.healthPercent { StatValue(title: "Health", value: "\(health)%") }
                        if let cycles = reading.cycleCount { StatValue(title: "Cycles", value: "\(cycles)") }
                        if let temperature = reading.temperature { StatValue(title: "Temperature", value: Format.temperature(temperature)) }
                    }
                }
            }
        }
    }

    private var chargeDetail: String {
        if let reading = usage.reading, reading.onAC, !reading.isCharging, reading.percent < 100 {
            return "macOS is holding the charge at \(reading.percent)%. The limit itself is set in Battery settings, under Charging."
        }
        return "Stopping below 100% helps the battery last more years. macOS keeps this setting to itself: it’s in Battery settings, under Charging, on macOS 26.4 or later."
    }
}

// MARK: - History

private struct BatteryHistoryCard: View {
    @EnvironmentObject private var usage: BatteryUsage
    let tint: Color
    @State private var confirmingClear = false

    var body: some View {
        let points = usage.history
        Card(title: "Last 24 Hours", symbol: "chart.xyaxis.line",
             info: "Your charge level over the last day. Shaded stretches are time on the charger. It’s kept in a small file on this Mac and nothing older than a day is stored.",
             trailing: {
            if points.count > 1 {
                Button("Clear") { confirmingClear = true }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
        }) {
            if points.count > 1 {
                HStack(alignment: .top, spacing: 8) {
                    VStack {
                        Text("100%")
                        Spacer()
                        Text("0")
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: 34, alignment: .trailing)
                    ZStack {
                        VStack {
                            Divider().opacity(0.5)
                            Spacer()
                            Divider().opacity(0.3)
                            Spacer()
                            Divider().opacity(0.5)
                        }
                        BatteryHistoryChart(points: points, tint: tint)
                    }
                }
                .frame(height: 120)
                HStack {
                    Text("24 hours ago")
                    Spacer()
                    Text(summary(points))
                    Spacer()
                    Text("Now")
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.leading, 42)
            } else {
                Text("The chart fills in as your Mac is used.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("Clear the battery history?", isPresented: $confirmingClear) {
            Button("Clear History", role: .destructive) { usage.clearHistory() }
        } message: {
            Text("This removes the last 24 hours and the running total since unplugging.")
        }
    }

    private func summary(_ points: [BatteryHistoryPoint]) -> String {
        let drains = points.compactMap(\.drain)
        guard !drains.isEmpty else { return "" }
        let average = drains.reduce(0, +) / Double(drains.count)
        return "Average on battery \(BatteryUsage.formatRate(average))"
    }
}

/// Charge level over the last 24 hours, with time on the charger shaded.
private struct BatteryHistoryChart: View {
    let points: [BatteryHistoryPoint]
    let tint: Color

    var body: some View {
        Canvas { context, size in
            guard points.count > 1, let last = points.last else { return }
            let end = Date()
            let start = end.addingTimeInterval(-BatteryStore.historyLength)
            let span = BatteryStore.historyLength
            func x(_ date: Date) -> CGFloat {
                CGFloat(min(max(date.timeIntervalSince(start) / span, 0), 1)) * size.width
            }
            func y(_ percent: Int) -> CGFloat {
                size.height - CGFloat(min(max(percent, 0), 100)) / 100 * (size.height - 2) - 1
            }

            for index in points.indices where points[index].plugged {
                let from = x(points[index].date)
                let to = index + 1 < points.count ? x(points[index + 1].date) : size.width
                guard to > from else { continue }
                context.fill(Path(CGRect(x: from, y: 0, width: to - from, height: size.height)), with: .color(tint.opacity(0.08)))
            }

            var line = Path()
            line.move(to: CGPoint(x: x(points[0].date), y: y(points[0].percent)))
            for point in points.dropFirst() {
                line.addLine(to: CGPoint(x: x(point.date), y: y(point.percent)))
            }
            line.addLine(to: CGPoint(x: size.width, y: y(last.percent)))
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: x(points[0].date), y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(
                Gradient(colors: [tint.opacity(0.20), tint.opacity(0.02)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
            ))
            context.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
