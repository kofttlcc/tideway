import Foundation

/// App scheduling semantics: day-of-month and weekday restrictions both apply (AND), explicit App difference.
/// Nonexistent DST times are skipped and repeated local times are emitted only once per civil day.
public struct CronExpression: Sendable {
    public let source: String
    public let hasSeconds: Bool
    private let fields: [Set<Int>]
    public init(_ source: String) throws {
        let parts=source.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard parts.count==5 || parts.count==6 else { throw TidewayError.invalid("cron requires five or six fields") }
        self.source=source;hasSeconds=parts.count==6
        let normalized=parts.count==5 ? ["0"]+parts : parts
        let limits=[0...59,0...59,0...23,1...31,1...12,0...7]
        let months=["JAN":1,"FEB":2,"MAR":3,"APR":4,"MAY":5,"JUN":6,"JUL":7,"AUG":8,"SEP":9,"OCT":10,"NOV":11,"DEC":12]
        let days=["SUN":0,"MON":1,"TUE":2,"WED":3,"THU":4,"FRI":5,"SAT":6]
        fields=try normalized.enumerated().map { index,text in
            let names=index==4 ? months : index==5 ? days : [:]
            var values=Set<Int>()
            for component in text.uppercased().split(separator:",",omittingEmptySubsequences:false) {
                let stepParts=component.split(separator:"/",omittingEmptySubsequences:false)
                guard stepParts.count<=2,!stepParts[0].isEmpty else { throw TidewayError.invalid("cron list/step") }
                let step=stepParts.count==2 ? Int(stepParts[1]) : 1
                guard let step,step>0,step<=limits[index].count else { throw TidewayError.invalid("cron step") }
                let rangeText=String(stepParts[0])
                let bounds: ClosedRange<Int>
                func number(_ value: Substring) throws -> Int {
                    guard let n=Int(value) ?? names[String(value)],limits[index].contains(n) else { throw TidewayError.invalid("cron range") }
                    return n
                }
                if rangeText=="*" { bounds=limits[index] }
                else {
                    let range=rangeText.split(separator:"-",omittingEmptySubsequences:false)
                    guard range.count<=2 else { throw TidewayError.invalid("cron range") }
                    let low=try number(range[0])
                    let high=range.count==2 ? try number(range[1]) : stepParts.count==2 ? limits[index].upperBound : low
                    guard low<=high else { throw TidewayError.invalid("reversed cron range") }
                    bounds=low...high
                }
                for n in stride(from:bounds.lowerBound,through:bounds.upperBound,by:step) { values.insert(index==5 && n==7 ? 0 : n) }
            }
            guard !values.isEmpty else { throw TidewayError.invalid("empty cron field") }
            return values
        }
    }
    public var hasDOMAndDOWRestriction: Bool { fields[3].count<31 && fields[5].count<7 }
    public func matches(_ date: Date, timeZone: TimeZone) -> Bool {
        var calendar=Calendar(identifier:.gregorian);calendar.timeZone=timeZone
        let c=calendar.dateComponents([.second,.minute,.hour,.day,.month,.weekday],from:date)
        let values=[c.second!,c.minute!,c.hour!,c.day!,c.month!,c.weekday!-1]
        return zip(fields,values).allSatisfy { $0.contains($1) }
    }
    public func next(after date: Date, timeZone: TimeZone) -> Date? {
        var cal=Calendar(identifier:.gregorian);cal.timeZone=timeZone
        // Jump day-by-day, then use Foundation's strict DST matching for the allowed times.
        // A Gregorian 400-year cycle covers sparse weekday/leap-day intersections as well as impossible dates.
        var day=cal.startOfDay(for:date)
        for _ in 0...146097 {
            let components=cal.dateComponents([.year,.month,.day,.weekday],from:day)
            if fields[4].contains(components.month!),fields[3].contains(components.day!),fields[5].contains(components.weekday!-1) {
                let currentDay=cal.isDate(day,inSameDayAs:date)
                let now=cal.dateComponents([.hour,.minute,.second],from:date)
                for h in fields[2].sorted() {
                    if currentDay && h<now.hour! { continue }
                    for m in fields[1].sorted() {
                        if currentDay && h==now.hour! && m<now.minute! { continue }
                        for sec in fields[0].sorted() {
                            if currentDay && h==now.hour! && m==now.minute! && sec<=now.second! { continue }
                            var matching=DateComponents();matching.year=components.year;matching.month=components.month;matching.day=components.day
                            matching.hour=h;matching.minute=m;matching.second=sec
                            if let candidate=cal.nextDate(after:day.addingTimeInterval(-1),matching:matching,matchingPolicy:.strict,repeatedTimePolicy:.first),
                               cal.isDate(candidate,inSameDayAs:day),candidate>date { return candidate }
                        }
                    }
                }
            }
            guard let next=cal.date(byAdding:.day,value:1,to:day) else { return nil };day=next
        }
        return nil
    }
}
public struct CronScheduleState: Codable, Sendable {
    public enum WakePolicy: String, Codable, Sendable { case skipMissed, catchUpOnce }
    public var wakePolicy: WakePolicy
    public var timeZoneID: String
    public private(set) var lastChecked: Date?
    public private(set) var lastCivilDay: String?
    public private(set) var emittedLocalTimes: Set<String> = []
    public init(timeZone: TimeZone = .current, wakePolicy: WakePolicy = .skipMissed) {
        timeZoneID=timeZone.identifier;self.wakePolicy=wakePolicy
    }
    /// Keep the later observation and union same-day deduplication when switching data roots.
    public mutating func mergeForRestore(_ other:Self) {
        let saved=self
        if (other.lastChecked ?? .distantPast) > (lastChecked ?? .distantPast) {self=other}
        let alternate=(other.lastChecked ?? .distantPast) > (saved.lastChecked ?? .distantPast) ? saved:other
        if timeZoneID==alternate.timeZoneID,lastCivilDay==alternate.lastCivilDay {emittedLocalTimes.formUnion(alternate.emittedLocalTimes)}
    }
    /// Persist this state with the selected script revision before dispatch. Completed runs are never replayed.
    public mutating func due(_ expression: CronExpression, at now: Date, resumedFromSleep: Bool = false) throws -> Bool {
        if let lastChecked, now < lastChecked { return false } // Reject rollback before changing any deduplication state.
        guard let tz=TimeZone(identifier:timeZoneID) else { throw TidewayError.invalid("timezone") }
        var cal=Calendar(identifier:.gregorian);cal.timeZone=tz
        defer { lastChecked=now }
        // Normal timer jitter must not lose an occurrence between polls. Coalesce multiple missed ticks once.
        let intervalAllowed = !resumedFromSleep || wakePolicy == .catchUpOnce
        let intervalDue=intervalAllowed ? lastChecked.flatMap {expression.next(after:$0,timeZone:tz)}.flatMap {$0<=now ? $0:nil}:nil
        guard let occurrence=intervalDue ?? (expression.matches(now,timeZone:tz) ? now:nil) else {return false}
        let c=cal.dateComponents([.year,.month,.day,.hour,.minute,.second],from:occurrence)
        let day="\(timeZoneID):\(c.year!)-\(c.month!)-\(c.day!)"
        let clock="\(c.hour!):\(c.minute!):\(c.second!)"
        if day != lastCivilDay { emittedLocalTimes=[];lastCivilDay=day }
        guard !emittedLocalTimes.contains(clock) else { return false }
        emittedLocalTimes.insert(clock)
        return true
    }
}
