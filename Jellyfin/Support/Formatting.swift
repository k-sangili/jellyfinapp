import Foundation

enum Fmt {
    static func runtime(_ seconds: TimeInterval?) -> String? {
        guard let s = seconds, s > 0 else { return nil }
        let mins = Int(s / 60)
        if mins < 60 { return "\(mins)m" }
        return mins % 60 == 0 ? "\(mins / 60)h" : "\(mins / 60)h \(mins % 60)m"
    }

    static func remaining(_ item: BaseItem) -> String? {
        guard let total = item.runTimeTicks, let pos = item.userData?.playbackPositionTicks, pos > 0 else { return nil }
        let left = TimeInterval(total - pos) / 10_000_000
        guard left > 60 else { return nil }
        return (runtime(left) ?? "") + " left"
    }

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func year(_ item: BaseItem) -> String? {
        guard let y = item.productionYear else { return nil }
        if item.kind == .series {
            if item.status == "Continuing" { return "\(y) – Present" }
            if let end = item.endDate?.prefix(4), let e = Int(end), e != y { return "\(y) – \(e)" }
        }
        return "\(y)"
    }

    static func airDate(_ iso: String?) -> String? {
        guard let iso, iso.count >= 10 else { return nil }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = .gmt
        guard let d = f.date(from: String(iso.prefix(10))) else { return nil }
        return d.formatted(date: .abbreviated, time: .omitted)
    }
}
