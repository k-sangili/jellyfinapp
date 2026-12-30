import SwiftUI

/// Set up the server's XMLTV guide source. Shared by the Mac, iPhone and Apple TV apps.
struct GuideSourceView: View {
    @Environment(AppModel.self) private var app
    @State private var model = GuideSetupModel()
    @State private var address = ""
    @State private var assigning: Assignment?
    @State private var removing: GuideSource?

    struct Assignment: Identifiable {
        let source: GuideSource
        let channel: GuideMatches.TunerChannel
        var id: String { source.id + channel.id }
    }

    private var busy: Bool { model.activity != nil }

    var body: some View {
        Form {
            if model.isAdmin == true {
                addSection
                if !model.sources.isEmpty { statusSection }
                ForEach(model.sources) { sourceSection($0) }
            } else if model.isAdmin == false {
                Section {
                    Label("Only a server administrator can change the TV guide source. Sign in with an administrator account, or ask whoever runs the server.", systemImage: "lock")
                        .foregroundStyle(.secondary)
                }
            } else if let error = model.error {
                Section {
                    Text(error).foregroundStyle(.red)
                    Button("Try Again") { Task { await model.load(client: app.client) } }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .formStyle(.grouped)
        #if !os(tvOS)
        .navigationTitle("TV Guide Source")
        #endif
        .task {
            model.onGuideUpdated = { [app] in app.refreshToken += 1 }
            await model.load(client: app.client)
        }
        .sheet(item: $assigning) { a in
            GuideChannelPicker(channel: a.channel, options: model.matches[a.source.id]?.providerChannels ?? []) { id in
                Task { await model.assign(a.channel, to: id, in: a.source, client: app.client) }
            }
        }
        .confirmationDialog("Remove this guide source?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { s in
            Button("Remove", role: .destructive) { Task { await model.remove(s, client: app.client) } }
        } message: { _ in Text("Its listings and channel matches are removed from the server for everyone.") }
    }

    private var addSection: some View {
        Section {
            TextField("XMLTV link or file path", text: $address, prompt: Text(verbatim: "https://example.com/guide.xml.gz"))
                .autocorrectionDisabled()
                #if !os(macOS)
                .keyboardType(.URL).textInputAutocapitalization(.never)
                #endif
                .onSubmit(add)
            Button(action: add) {
                HStack(spacing: 10) {
                    if let activity = model.activity { ProgressView().controlSize(.small); Text(activity) } else { Text("Add Source") }
                }
            }
            .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || busy)
        } header: { Text("Add XMLTV") } footer: {
            Text(model.error ?? "Your Jellyfin server downloads the listings and shares them with every app. A file path is read on the server, not on this device.")
                .foregroundStyle(model.error == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
        }
    }

    private var statusSection: some View {
        Section("Listings") {
            if model.refreshing {
                HStack(spacing: 12) {
                    Text("Updating guide…")
                    Spacer()
                    if let p = model.refreshProgress { ProgressView(value: p).frame(maxWidth: 200) } else { ProgressView().controlSize(.small) }
                }
            } else {
                if let r = model.refreshResult { Text(r).foregroundStyle(.secondary) }
                Button("Refresh Guide Now") { Task { await model.refreshGuide(client: app.client) } }.disabled(busy)
            }
        }
    }

    @ViewBuilder private func sourceSection(_ s: GuideSource) -> some View {
        Section {
            if !s.isXMLTV {
                Text("Managed in the Jellyfin Dashboard.").foregroundStyle(.secondary)
            } else {
                if let m = model.matches[s.id] {
                    // Channels without listings first: those are the ones to fix.
                    ForEach(m.tunerChannels.filter { $0.providerChannelId == nil } + m.tunerChannels.filter { $0.providerChannelId != nil }) { c in
                        Button { assigning = Assignment(source: s, channel: c) } label: { channelRow(c) }
                            .disabled(busy)
                            #if os(macOS)
                            .buttonStyle(.plain)
                            #endif
                    }
                } else if let e = model.matchErrors[s.id] {
                    Text(e).foregroundStyle(.red)
                    Button("Check Again") { Task { if let c = app.client { await model.loadMatches(s, client: c) } } }
                } else {
                    HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Loading channels…").foregroundStyle(.secondary) }
                }
                Button("Remove Source", role: .destructive) { removing = s }.disabled(busy)
            }
        } header: { Text(verbatim: s.displayName).textCase(nil) } footer: {
            if let m = model.matches[s.id] {
                Text(m.tunerChannels.isEmpty ? "The server has no tuner channels to match."
                     : "\(m.matched) of \(m.tunerChannels.count) channels have listings. Select a channel to choose its listings yourself.")
            }
        }
    }

    private func channelRow(_ c: GuideMatches.TunerChannel) -> some View {
        HStack {
            Text(c.name ?? "Channel").lineLimit(1)
            Spacer()
            if c.providerChannelId != nil {
                Text(c.providerChannelName ?? c.providerChannelId ?? "").foregroundStyle(.secondary).lineLimit(1)
            } else {
                Label("No match", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
        #if os(macOS)
        .contentShape(.rect)
        #elseif os(iOS)
        .foregroundStyle(Color.primary)   // not the button tint
        #endif
    }

    private func add() {
        Task { if await model.add(address, client: app.client) { address = "" } }
    }
}

/// `GuideSourceView` with its own navigation bar and Done button (Mac sheet, Apple TV cover).
struct GuideSourceSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        #if os(tvOS)
        // A tvOS navigation title stays put while the form scrolls underneath it, so use a plain header.
        VStack(spacing: 30) {
            Text("TV Guide Source").font(.title2.bold())
            GuideSourceView().frame(maxWidth: 1200)
        }
        .frame(maxWidth: .infinity)
        .background(Theme.background.ignoresSafeArea())
        #else
        NavigationStack {
            GuideSourceView()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(width: 580, height: 620)
        #endif
        #endif
    }
}

/// Feeds can list thousands of channels, so this is a filterable list instead of a menu.
private struct GuideChannelPicker: View {
    @Environment(\.dismiss) private var dismiss
    let channel: GuideMatches.TunerChannel
    let options: [NameIdPair]
    let choose: (String?) -> Void
    @State private var filter = ""

    private var shown: [(offset: Int, element: NameIdPair)] {
        Array(options.enumerated()).filter { _, o in
            filter.isEmpty || (o.name ?? "").localizedCaseInsensitiveContains(filter) || (o.id ?? "").localizedCaseInsensitiveContains(filter)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                TextField("Filter channels", text: $filter).autocorrectionDisabled()
                Button("Match Automatically") { choose(nil); dismiss() }
                ForEach(shown, id: \.offset) { _, o in
                    Button { choose(o.id); dismiss() } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(o.name ?? o.id ?? "").lineLimit(1)
                                Text(o.id ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if o.id != nil && o.id == channel.providerChannelId { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                        #if os(macOS)
                        .contentShape(.rect)
                        #endif
                    }
                }
            }
            #if os(macOS)
            .buttonStyle(.plain)
            #endif
            .navigationTitle(channel.name ?? "Channel")
            #if !os(tvOS)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            #endif
        }
        #if os(macOS)
        .frame(width: 460, height: 520)
        #endif
    }
}
