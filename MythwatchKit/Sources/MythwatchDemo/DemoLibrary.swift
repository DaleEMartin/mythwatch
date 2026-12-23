import Foundation
import MythwatchDomain

/// The demo's invented recordings (SPEC §4 "Built-in backend"): two series, one over two
/// seasons, a film and a show without season numbers, with something watched, part-watched and
/// commercial breaks, so every screen has something to show. Every recording is as long as the
/// clip and every position and break falls inside it. Titles, channels and synopses are made up.
enum DemoLibrary {
    private static let credit =
        "The picture is a clip from Big Buck Bunny (© Blender Foundation, www.bigbuckbunny.org, CC BY 3.0)."

    static func make(media: DemoMedia, now: Date) -> [DemoEntry] {
        let length = media.clipLength
        let seconds = Double(length.components.seconds)
        var entries: [DemoEntry] = []
        var nextID = 200

        func add(
            _ title: String, subtitle: String?, line: String, kind: ProgramKind = .series,
            season: Int? = nil, episode: Int? = nil, seriesKey: String?, daysAgo: Double,
            channel: ChannelSummary, watched: Bool = false, resume: Duration? = nil,
            breaks: [(Int, Int)] = [(40, 50)]
        ) {
            nextID += 1
            // Evenings, a set number of days before the demo started.
            let start = Calendar.gregorianUTC.startOfDay(for: now)
                .addingTimeInterval(-daysAgo * 86_400 + 20 * 3_600)
            let end = start.addingTimeInterval(seconds)
            let recording = Recording(
                id: RecordingID(rawValue: nextID), title: title, subtitle: subtitle,
                synopsis: "\(line) \(credit)", kind: kind,
                category: kind == .movie ? "Film" : "Demo", season: season, episode: episode,
                originalAirDate: CalendarDay(start), seriesKey: seriesKey,
                scheduledStart: start, scheduledEnd: end, recordingStart: start, recordingEnd: end,
                lastModified: end.addingTimeInterval(resume == nil ? 0 : 3_600),
                fileSize: 8_000_000, channel: channel, recordingGroup: "Default",
                flags: watched ? [.watched, .commercialsFlagged] : [.commercialsFlagged],
                video: VideoTraits(isHD: false, isWidescreen: true, verticalResolution: 540),
                artwork: [])
            entries.append(DemoEntry(
                recording: recording, resume: resume, bookmark: nil,
                breaks: breaks.compactMap { CommercialBreak(start: .seconds($0.0), end: .seconds($0.1)) }))
        }

        let garden = ChannelSummary(number: "4", callSign: "WDMO", name: "Demo Channel")
        let harbour = ChannelSummary(number: "7", callSign: "WHBR", name: "Harbour TV")
        let films = ChannelSummary(number: "9", callSign: "WFLM", name: "Film Channel")

        add("Garden Tales", subtitle: "Spring Planting", line: "Seeds go in as the frost lifts.",
            season: 1, episode: 1, seriesKey: "DEMO-GARDEN", daysAgo: 20, channel: garden)
        add("Garden Tales", subtitle: "Seedlings", line: "The first green shoots need protecting.",
            season: 1, episode: 2, seriesKey: "DEMO-GARDEN", daysAgo: 19, channel: garden, watched: true)
        add("Garden Tales", subtitle: "First Bloom", line: "A surprise in the far bed.",
            season: 1, episode: 3, seriesKey: "DEMO-GARDEN", daysAgo: 18, channel: garden)
        add("Garden Tales", subtitle: "Autumn Harvest", line: "Everything comes in at once.",
            season: 2, episode: 1, seriesKey: "DEMO-GARDEN", daysAgo: 6, channel: garden,
            resume: .seconds(30))
        add("Garden Tales", subtitle: "Frost", line: "Wrapping the tender plants for winter.",
            season: 2, episode: 2, seriesKey: "DEMO-GARDEN", daysAgo: 5, channel: garden)
        add("Harbour Lights", subtitle: "Low Tide", line: "A boat is stranded on the sandbar.",
            season: 3, episode: 1, seriesKey: "DEMO-HARBOUR", daysAgo: 12, channel: harbour)
        add("Harbour Lights", subtitle: "Fog Bank", line: "The ferry is late and nobody knows why.",
            season: 3, episode: 2, seriesKey: "DEMO-HARBOUR", daysAgo: 8, channel: harbour)
        add("Harbour Lights", subtitle: "The Lighthouse", line: "The keeper has a visitor.",
            season: 3, episode: 3, seriesKey: "DEMO-HARBOUR", daysAgo: 4, channel: harbour,
            resume: .seconds(55))
        // Resumes inside its first break, so resuming it skips that break at once.
        add("The Long Voyage", subtitle: nil, line: "A small crew sails for an island on no map.",
            kind: .movie, seriesKey: "DEMO-VOYAGE", daysAgo: 3, channel: films,
            resume: .seconds(24), breaks: [(20, 32), (50, 62)])
        add("Morning Market", subtitle: "Market Day", line: "Stallholders set up before dawn.",
            kind: .tvShow, seriesKey: nil, daysAgo: 2, channel: garden)
        add("Morning Market", subtitle: "Harvest Fair", line: "The biggest pumpkin contest yet.",
            kind: .tvShow, seriesKey: nil, daysAgo: 1, channel: garden)
        return entries
    }
}

extension Calendar {
    fileprivate static var gregorianUTC: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
}

extension CalendarDay {
    /// The UTC calendar day of `date`.
    fileprivate init(_ date: Date) {
        let parts = Calendar.gregorianUTC.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year!, month: parts.month!, day: parts.day!)!
    }
}
