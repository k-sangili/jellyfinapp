import SwiftUI

/// One-click preset chips: Off, Rock, Pop, … The selected one is highlighted.
struct EQPresetStrip: View {
    @Environment(AppModel.self) private var app
    var compact = false

    var body: some View {
        let eq = app.playback.equalizer
        FlowLayout(spacing: 6) {
            chip("Off", symbol: "power", selected: !eq.enabled) { eq.enabled = false }
            ForEach(EQPreset.all.filter { $0.id != "flat" }) { p in
                chip(p.name, symbol: p.symbol, selected: eq.enabled && eq.presetId == p.id) {
                    withAnimation(.snappy) {
                        if eq.enabled && eq.presetId == p.id { eq.enabled = false } else { eq.select(p) }
                    }
                }
            }
            if eq.enabled && eq.presetId == "custom" {
                chip("Custom", symbol: "slider.vertical.3", selected: true) {}
            }
        }
    }

    private func chip(_ title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .font(.system(size: compact ? 11 : 12, weight: .semibold))
                .padding(.horizontal, compact ? 9 : 11)
                .padding(.vertical, compact ? 5 : 6)
                .foregroundStyle(selected ? .white : .secondary)
                .background(Capsule().fill(selected ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(.white.opacity(0.08))))
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}

/// Full equalizer: presets, a 10-band graphic EQ curve with draggable sliders, and on/off.
struct EQPanel: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let eq = app.playback.equalizer
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Equalizer", systemImage: "slider.vertical.3").font(.system(size: 15, weight: .bold))
                Spacer()
                Toggle("", isOn: Binding(get: { eq.enabled }, set: { eq.enabled = $0 }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(EQPreset.all) { p in
                    let selected = eq.enabled && eq.presetId == p.id
                    Button { withAnimation(.snappy) { eq.select(p) } } label: {
                        Text(p.name)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .foregroundStyle(selected ? .white : .primary)
                            .background(RoundedRectangle(cornerRadius: 7)
                                .fill(selected ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(.white.opacity(0.07))))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(alignment: .bottom, spacing: 0) {
                VStack(alignment: .trailing) {
                    Text("+12"); Spacer(); Text("0"); Spacer(); Text("-12")
                }
                .font(.system(size: 9, weight: .medium)).foregroundStyle(.tertiary)
                .frame(width: 24, height: 150).padding(.bottom, 18)
                ForEach(Equalizer.frequencies.indices, id: \.self) { band in
                    BandSlider(band: band)
                }
            }
            .opacity(eq.enabled ? 1 : 0.45)

            if !app.playback.music.eqAvailable {
                Label("This track is being transcoded by the server, so the equalizer can't be applied to it.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(width: 400)
    }
}

private struct BandSlider: View {
    @Environment(AppModel.self) private var app
    let band: Int
    @State private var hovering = false

    var body: some View {
        let eq = app.playback.equalizer
        let gain = eq.gains[band]
        let range = Equalizer.range
        VStack(spacing: 4) {
            GeometryReader { geo in
                let h = geo.size.height
                let y = CGFloat((range.upperBound - gain) / (range.upperBound - range.lowerBound)) * h
                ZStack(alignment: .top) {
                    Capsule().fill(.white.opacity(0.1)).frame(width: 4)
                    Rectangle().fill(.white.opacity(0.15)).frame(width: 14, height: 1).offset(y: h / 2)
                    Capsule().fill(Theme.accentGradient)
                        .frame(width: 4, height: abs(y - h / 2))
                        .offset(y: min(y, h / 2))
                    Circle().fill(.white).frame(width: 13, height: 13)
                        .shadow(radius: 2)
                        .offset(y: y - 6.5)
                        .scaleEffect(hovering ? 1.15 : 1)
                }
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    let frac = Float(min(max(g.location.y / h, 0), 1))
                    let v = range.upperBound - frac * (range.upperBound - range.lowerBound)
                    eq.setGain((v * 2).rounded() / 2, band: band)
                })
                .onTapGesture(count: 2) { eq.setGain(0, band: band) }
            }
            .frame(height: 150)
            .onHover { hovering = $0 }
            .help(String(format: "%+.1f dB — double-click to reset", gain))

            Text(label).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary).monospacedDigit()
                .frame(height: 14)
        }
        .frame(maxWidth: .infinity)
    }

    private var label: String {
        let f = Equalizer.frequencies[band]
        return f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))"
    }
}

/// Compact toggle for the mini player: click for the full panel; the icon lights up when on.
struct EQButton: View {
    @Environment(AppModel.self) private var app
    @State private var showPanel = false

    var body: some View {
        let eq = app.playback.equalizer
        Button { showPanel.toggle() } label: {
            Image(systemName: "slider.vertical.3")
                .foregroundStyle(eq.enabled ? Theme.accent : .secondary)
        }
        .buttonStyle(.plain)
        .help("Equalizer: \(eq.displayName)")
        .popover(isPresented: $showPanel, arrowEdge: .top) { EQPanel() }
        .contextMenu {
            Button("Off") { eq.enabled = false }
            Divider()
            ForEach(EQPreset.all) { p in
                Button { eq.select(p) } label: {
                    if eq.enabled && eq.presetId == p.id { Label(p.name, systemImage: "checkmark") } else { Text(p.name) }
                }
            }
        }
    }
}

/// Lays children out left to right, wrapping to new lines; each line is centred.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [[(Int, CGSize)]] {
        var rows: [[(Int, CGSize)]] = [[]]
        var x: CGFloat = 0
        for (i, v) in subviews.enumerated() {
            let size = v.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { rows.append([]); x = 0 }
            rows[rows.count - 1].append((i, size))
            x += size.width + spacing
        }
        return rows
    }

    private func width(of row: [(Int, CGSize)]) -> CGFloat {
        var w: CGFloat = 0
        for (_, size) in row { w += size.width }
        return w + spacing * CGFloat(max(row.count - 1, 0))
    }

    private func height(of row: [(Int, CGSize)]) -> CGFloat {
        var h: CGFloat = 0
        for (_, size) in row { h = max(h, size.height) }
        return h
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rs = rows(proposal.width ?? .infinity, subviews)
        var h: CGFloat = spacing * CGFloat(max(rs.count - 1, 0))
        var w: CGFloat = 0
        for r in rs { h += height(of: r); w = max(w, width(of: r)) }
        return CGSize(width: proposal.width ?? w, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for r in rows(bounds.width, subviews) {
            let rowW = width(of: r)
            let rowH = height(of: r)
            var x = bounds.minX + (bounds.width - rowW) / 2
            for (i, size) in r {
                subviews[i].place(at: CGPoint(x: x, y: y + (rowH - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += rowH + spacing
        }
    }
}
