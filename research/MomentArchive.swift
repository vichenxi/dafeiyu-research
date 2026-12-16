import Foundation

private struct MomentPage: Encodable {
    let day, timeZone: String
    let days: [String]
    let moments: [Moment]
}

/// Used only on ResearchWeb's serial read queue. The SQLite journal is the source of truth.
final class MomentArchive {
    private var revision = ""
    private var entries: [(day:String, moments:[Moment])] = []

    private func moments(_ journal: Journal, for day: Journal.CalendarDay) throws -> [Moment] {
        if let saved = entries.first(where:{ $0.day == day.name }) { return saved.moments }
        let rows = try journal.momentRows(on:day,including:MomentProjector.eventKinds)
        let value = MomentProjector.project(rows,onDay:day.contains)
        entries.insert((day.name,value),at:0)
        if entries.count > 3 { entries.removeLast() }
        return value
    }
    func page(_ journal: Journal, day requested: String?, search: String, reference: String?) throws -> Data {
        let current = try journal.momentRevision()
        if current != revision { entries.removeAll(); revision = current }
        let ref = reference?.isEmpty == false ? reference : (UUID(uuidString:search) != nil ? search : nil)
        let sourceDay = try ref.flatMap { try journal.recordedDay(forEvent:$0) }
        var day = try journal.calendarDay(sourceDay ?? requested)
        var result: [Moment]
        if let ref {
            result = sourceDay == nil ? [] : try moments(journal,for:day).filter { $0.id == ref || $0.sourceIDs.contains(ref) }
            if let first = result.first, !day.contains(first.timestamp), let ownerDay = try journal.recordedDay(forEvent:first.id) {
                day = try journal.calendarDay(ownerDay)
            }
        } else {
            result = try moments(journal,for:day).filter { day.contains($0.timestamp) }
            let needle = search.trimmingCharacters(in:.whitespacesAndNewlines)
            if !needle.isEmpty {
                result = result.filter { item in
                    let fields: [String?] = [item.title,item.behavior,item.mood,item.emotion,item.thought,item.speech,item.source,item.reviewEmotion,item.reviewMood,item.invitationStatus]
                    return fields.compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(needle) }
                }
            }
        }
        let days = try journal.recordedDays()
        return try JSONEncoder().encode(MomentPage(day:day.name,timeZone:journal.recordingTimeZone,days:days,moments:result))
    }
}
