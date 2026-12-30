import SwiftUI

@MainActor @Observable
final class LiveTVModel {
    var channels: [BaseItem] = []
    var programs: [String: [ProgramInfo]] = [:]   // channelId → programs, by start
    var loading = false
    var error: String?
    var tunerStatus: [String] = []
    var guideLoaded = false
    var hasGuide: Bool { !programs.isEmpty }
    var windowStart = LiveTVModel.halfHourFloor(.now)
    static let windowHours: Double = 6

    var windowEnd: Date { windowStart.addingTimeInterval(Self.windowHours * 3600) }

    static func halfHourFloor(_ d: Date) -> Date {
        let t = d.timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (t / 1800).rounded(.down) * 1800)
    }

    func load(client: JellyfinClient?) async {
        guard let client else { return }
        loading = true
        defer { loading = false }
        do {
            let ch = try await client.liveTvChannels()
            if Task.isCancelled { return }
            channels = ch.sorted(by: Self.channelOrder)
            error = nil
            if ch.isEmpty, let info = await client.liveTvInfo() {
                tunerStatus = info.services
            }
            await loadGuide(client: client)
        } catch {
            if Task.isCancelled { return }
            self.error = error.localizedDescription
        }
    }

    func loadGuide(client: JellyfinClient?) async {
        guard let client, !channels.isEmpty else { return }
        windowStart = Self.halfHourFloor(.now)
        let ids = channels.map(\.id)
        // Chunk the channel list so very large lineups don't produce huge URLs.
        var all: [ProgramInfo] = []
        for chunk in stride(from: 0, to: ids.count, by: 100).map({ Array(ids[$0..<min($0 + 100, ids.count)]) }) {
            do { all += try await client.liveTvPrograms(channelIds: chunk, from: windowStart, to: windowEnd) }
            catch { playbackLog.error("guide load failed: \(error.localizedDescription, privacy: .public)") }
        }
        #if DEBUG
        let any = (try? await client.liveTvPrograms(channelIds: [], from: .distantPast, to: .distantFuture))?.count ?? -1
        playbackLog.info("guide: \(all.count) programs in window for \(ids.count) channels; \(any) overall")
        #endif
        programs = Dictionary(grouping: all, by: { $0.channelId ?? "" })
            .mapValues { $0.sorted { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) } }
        guideLoaded = true
    }

    static func channelOrder(_ a: BaseItem, _ b: BaseItem) -> Bool { BaseItem.channelOrder(a, b) }

    func nowPlaying(on channel: BaseItem, at now: Date = .now) -> ProgramInfo? {
        if let p = programs[channel.id]?.first(where: { $0.isAiring(at: now) }) { return p }
        if let p = channel.currentProgram, p.isAiring(at: now) { return p }
        return nil
    }

    func upNext(on channel: BaseItem, at now: Date = .now) -> ProgramInfo? {
        programs[channel.id]?.first { ($0.start ?? .distantPast) > now }
    }
}

struct LiveTVView: View {
    @Environment(AppModel.self) private var app
    @State private var model = LiveTVModel()
    @State private var tab: Tab = .onNow
    @State private var favoritesOnly = false
    @State private var query = ""
    @State private var showGuideSource = false

    #if DEBUG
    nonisolated(unsafe) static var debugAutoplayed = false
    #endif

    enum Tab: String, CaseIterable { case onNow = "On Now", guide = "Guide" }

    private var visible: [BaseItem] {
        model.channels.filter { c in
            (!favoritesOnly || c.userData?.isFavorite == true) &&
            (query.isEmpty || (c.name ?? "").localizedCaseInsensitiveContains(query)
                || (c.channelNumber ?? "").hasPrefix(query)
                || (model.nowPlaying(on: c)?.name ?? "").localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        Group {
            if model.channels.isEmpty && model.loading {
                LoadingView()
            } else if model.channels.isEmpty, let error = model.error {
                ErrorView(message: error) { Task { await model.load(client: app.client) } }
            } else if model.channels.isEmpty {
                ContentUnavailableView {
                    Label("No Channels", systemImage: "antenna.radiowaves.left.and.right")
                } description: {
                    Text(model.tunerStatus.isEmpty
                         ? "Your server has no Live TV channels. Add your HDHomeRun tuner and a guide source in the Jellyfin Dashboard under Live TV."
                         : "Tuner status: " + model.tunerStatus.joined(separator: ", "))
                } actions: {
                    Button("Refresh") { Task { await model.load(client: app.client) } }
                }
            } else {
                VStack(spacing: 0) {
                    if model.guideLoaded && !model.hasGuide { noGuideBanner }
                    switch tab {
                    case .onNow: OnNowGrid(model: model, channels: visible) { play($0) }
                    case .guide: GuideGrid(model: model, channels: visible) { play($0) }
                    }
                }
            }
        }
        .navigationTitle("Live TV")
        .navigationSubtitle(model.channels.isEmpty ? "" : "\(model.channels.count) channels")
        .searchable(text: $query, placement: .toolbar, prompt: "Channel or show")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            ToolbarItem {
                Toggle(isOn: $favoritesOnly) { Label("Favorites", systemImage: favoritesOnly ? "heart.fill" : "heart") }
                    .help("Show favorite channels only")
            }
        }
        .sheet(isPresented: $showGuideSource) { GuideSourceSheet() }
        .task(id: app.refreshToken) {
            await model.load(client: app.client)
            #if DEBUG
            if ProcessInfo.processInfo.environment["JF_LIVETV"] == "guide" { tab = .guide }
            if ProcessInfo.processInfo.environment["JF_LIVETV"] == "setup" { showGuideSource = true }
            if ProcessInfo.processInfo.environment["JF_LIVETV"] == "play", !LiveTVView.debugAutoplayed,
               let first = visible.first(where: { model.nowPlaying(on: $0) != nil }) ?? visible.first {
                LiveTVView.debugAutoplayed = true
                play(first)
            }
            #endif
        }
        .task {
            // Keep "on now" fresh while the screen is open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                if Task.isCancelled { return }
                await model.loadGuide(client: app.client)
            }
        }
    }

    private var noGuideBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar.badge.exclamationmark").font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("No TV guide data").font(.headline)
                Text("Channels play fine, but your server has no program listings right now. Add an XMLTV guide source to see what's on.")
                    // No fixedSize here: AppKit measures the window's minimum size with a near-zero
                    // width, and a vertically fixed Text then wraps word-per-line and forces the
                    // whole window content ~2400pt tall (sidebar and banner pushed off-screen).
                    .font(.callout).foregroundStyle(.secondary).lineLimit(3)
            }
            Spacer()
            Button("Refresh") { Task { await model.load(client: app.client) } }.buttonStyle(.glass)
            Button("Set Up Guide…") { showGuideSource = true }.buttonStyle(.glassProminent)
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .padding(.horizontal, 28).padding(.top, 16)
    }

    private func play(_ channel: BaseItem) {
        // Attach what's airing so the player can show it beside the channel name.
        let ring = visible.map { c -> BaseItem in
            var c = c
            if let p = model.nowPlaying(on: c) { c.currentProgram = p }
            return c
        }
        let i = ring.firstIndex(where: { $0.id == channel.id }) ?? 0
        app.playback.playChannel(ring.isEmpty ? [channel] : ring, startAt: ring.isEmpty ? 0 : i)
    }
}

// MARK: - On Now

private struct OnNowGrid: View {
    @Environment(AppModel.self) private var app
    let model: LiveTVModel
    let channels: [BaseItem]
    let play: (BaseItem) -> Void

    private let columns = [GridItem(.adaptive(minimum: 280, maximum: 360), spacing: 20, alignment: .top)]

    var body: some View {
        ScrollView {
            TimelineView(.everyMinute) { ctx in
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(channels) { c in
                        ChannelCard(channel: c, now: model.nowPlaying(on: c, at: ctx.date),
                                    next: model.upNext(on: c, at: ctx.date), date: ctx.date) { play(c) }
                    }
                }
                .padding(28)
            }
        }
    }
}

private struct ChannelCard: View {
    @Environment(AppModel.self) private var app
    let channel: BaseItem
    let now: ProgramInfo?
    let next: ProgramInfo?
    let date: Date
    let action: () -> Void
    @State private var hovering = false
    @State private var favorite: Bool?

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    LinearGradient(colors: [.white.opacity(0.08), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom)
                    RemoteImage(channel.posterURL(app.client, width: 360), contentMode: .fit) {
                        Text(channel.name ?? "").font(.system(size: 22, weight: .heavy)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 40).padding(.vertical, 22)
                    if hovering {
                        Color.black.opacity(0.35)
                        Image(systemName: "play.fill").font(.system(size: 30)).foregroundStyle(.white)
                    }
                }
                .frame(height: 130)
                .overlay(alignment: .topLeading) {
                    if let n = channel.channelNumber {
                        Text(n).font(.system(size: 11, weight: .bold)).monospacedDigit()
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.black.opacity(0.5), in: .capsule)
                            .padding(10)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if favorite ?? channel.userData?.isFavorite == true {
                        Image(systemName: "heart.fill").font(.system(size: 11)).foregroundStyle(.pink).padding(10)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if let tag = now?.tag {
                            Text(tag).font(.system(size: 9, weight: .heavy))
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 3).fill(tag == "LIVE" ? .red : Theme.accent.opacity(0.7)))
                        }
                        Text(now?.name ?? channel.name ?? "").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    }
                    Text(now.map(timeRange) ?? "No guide data").font(.system(size: 11)).foregroundStyle(.secondary)
                    ProgressBar(value: now?.progress(at: date) ?? 0).opacity(now == nil ? 0 : 1)
                    Text(next.map { "Next: \(Self.time.string(from: $0.start ?? date))  \($0.name ?? "")" } ?? " ")
                        .font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1)
                }
                .padding(12)
            }
            .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.05)))
            .clipShape(.rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(hovering ? 0.25 : 0.06)))
            .scaleEffect(hovering ? 1.02 : 1)
            .animation(.smooth(duration: 0.2), value: hovering)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(now?.overview ?? "")
        .contextMenu {
            Button("Watch", systemImage: "play.fill", action: action)
            let fav = favorite ?? channel.userData?.isFavorite == true
            Button(fav ? "Remove from Favorites" : "Add to Favorites", systemImage: fav ? "heart.slash" : "heart") {
                Task {
                    try? await app.client?.setFavorite(channel.id, !fav)
                    favorite = !fav
                }
            }
        }
    }

    static let time: DateFormatter = { let f = DateFormatter(); f.timeStyle = .short; return f }()

    private func timeRange(_ p: ProgramInfo) -> String {
        guard let s = p.start, let e = p.end else { return "" }
        let left = Int(e.timeIntervalSince(date) / 60)
        return "\(Self.time.string(from: s)) – \(Self.time.string(from: e))" + (left > 0 ? " · \(left)m left" : "")
    }
}

// MARK: - Guide

private struct GuideGrid: View {
    @Environment(AppModel.self) private var app
    let model: LiveTVModel
    let channels: [BaseItem]
    let play: (BaseItem) -> Void
    @State private var selected: ProgramInfo?

    private let ppm: CGFloat = 6          // points per minute
    private let rowHeight: CGFloat = 62
    private let channelWidth: CGFloat = 170
    private var totalWidth: CGFloat { CGFloat(LiveTVModel.windowHours * 60) * ppm }

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: 34)
                        ForEach(channels) { c in channelCell(c).frame(height: rowHeight) }
                    }
                    .frame(width: channelWidth)
                    .background(Theme.background)
                    .zIndex(1)

                    ScrollView(.horizontal) {
                        VStack(alignment: .leading, spacing: 0) {
                            timeHeader
                            ForEach(channels) { c in
                                programRow(c, now: ctx.date).frame(height: rowHeight)
                            }
                        }
                        .frame(width: totalWidth, alignment: .leading)
                        .overlay(alignment: .topLeading) { nowLine(ctx.date) }
                    }
                    .scrollIndicators(.visible)
                }
                .padding(.vertical, 12)
            }
        }
        .popover(item: $selected) { p in programDetail(p) }
    }

    private func x(_ d: Date) -> CGFloat {
        CGFloat(d.timeIntervalSince(model.windowStart) / 60) * ppm
    }

    private var timeHeader: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<Int(LiveTVModel.windowHours * 2), id: \.self) { i in
                let t = model.windowStart.addingTimeInterval(Double(i) * 1800)
                Text(ChannelCard.time.string(from: t))
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    .padding(.leading, 6)
                    .frame(width: 30 * ppm, height: 34, alignment: .leading)
                    .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.1)).frame(width: 1) }
                    .offset(x: CGFloat(i) * 30 * ppm)
            }
        }
        .frame(width: totalWidth, height: 34, alignment: .topLeading)
    }

    private func nowLine(_ now: Date) -> some View {
        let px = x(now)
        return Rectangle().fill(.red).frame(width: 2)
            .frame(maxHeight: .infinity)
            .offset(x: px)
            .opacity(px >= 0 && px <= totalWidth ? 1 : 0)
            .allowsHitTesting(false)
    }

    private func channelCell(_ c: BaseItem) -> some View {
        Button { play(c) } label: {
            HStack(spacing: 8) {
                Text(c.channelNumber ?? "").font(.system(size: 11, weight: .bold)).monospacedDigit()
                    .foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
                RemoteImage(c.posterURL(app.client, width: 160), contentMode: .fit) {
                    Text(c.name ?? "").font(.system(size: 11, weight: .semibold)).lineLimit(2)
                }
                .frame(width: 90, height: 40)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.04)).padding(2))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Watch \(c.name ?? "")")
    }

    private func programRow(_ c: BaseItem, now: Date) -> some View {
        let items = model.programs[c.id] ?? []
        return ZStack(alignment: .topLeading) {
            if items.isEmpty {
                Text(c.name ?? "No guide data")
                    .font(.system(size: 12)).foregroundStyle(.tertiary)
                    .padding(.horizontal, 10)
                    .frame(width: totalWidth - 4, height: rowHeight - 4, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.03)))
                    .offset(x: 2, y: 2)
                    .onTapGesture { play(c) }
            }
            ForEach(items) { p in
                if let s = p.start, let e = p.end {
                    let x0 = max(x(s), 0), x1 = min(x(e), totalWidth)
                    if x1 > x0 + 4 {
                        block(p, channel: c, airing: p.isAiring(at: now))
                            .frame(width: x1 - x0 - 3, height: rowHeight - 4)
                            .offset(x: x0 + 1.5, y: 2)
                    }
                }
            }
        }
        .frame(width: totalWidth, height: rowHeight, alignment: .topLeading)
    }

    private func block(_ p: ProgramInfo, channel: BaseItem, airing: Bool) -> some View {
        Button {
            if airing { play(channel) } else { selected = p }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if let tag = p.tag {
                        Text(tag).font(.system(size: 8, weight: .heavy))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 3).fill(tag == "LIVE" ? .red : .white.opacity(0.2)))
                    }
                    Text(p.name ?? "").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                }
                Text([p.start.map { ChannelCard.time.string(from: $0) }, p.episodeTitle].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(airing ? Theme.accent.opacity(0.28) : .white.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(airing ? Theme.accent.opacity(0.6) : .clear))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Details", systemImage: "info.circle") { selected = p }
            if airing { Button("Watch", systemImage: "play.fill") { play(channel) } }
        }
        .help(airing ? "Watch now" : (p.name ?? ""))
    }

    private func programDetail(_ p: ProgramInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(p.name ?? "").font(.title3.bold())
            if let e = p.episodeTitle { Text(e).font(.headline).foregroundStyle(.secondary) }
            if let s = p.start, let e = p.end {
                Text("\(s.formatted(date: .abbreviated, time: .shortened)) – \(ChannelCard.time.string(from: e))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let o = p.overview { Text(o).font(.callout).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(18)
        .frame(width: 340, alignment: .leading)
    }
}
