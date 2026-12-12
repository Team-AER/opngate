import Foundation
import OpnGateKit

struct ReportSeries: Identifiable, Equatable {
    struct Sample: Identifiable, Equatable {
        let date: Date
        let value: Double?
        var id: Date { date }
    }

    let id: String
    let label: String
    let unit: String
    let samples: [Sample]

    static func decodePairs(_ values: JSON, scale: Double = 1) -> [Sample] {
        var samples: [Date: Sample] = [:]
        for value in values.list.suffix(2_400) {
            let fields = value.list
            guard fields.count == 2, let milliseconds = reportNumber(fields[0]), milliseconds > 0,
                milliseconds < 33_000_000_000_000
            else { continue }
            let date = Date(timeIntervalSince1970: milliseconds / 1_000)
            let scaled = reportNumber(fields[1]).map { $0 * scale }.flatMap { $0.isFinite ? $0 : nil }
            samples[date] = Sample(date: date, value: scaled)
        }
        return samples.values.sorted { $0.date < $1.date }
    }

    func segments() -> [[Sample]] {
        var runs: [[Sample]] = []
        var current: [Sample] = []
        for sample in samples {
            if sample.value == nil {
                if !current.isEmpty { runs.append(current) }
                current = []
            } else {
                current.append(sample)
            }
        }
        if !current.isEmpty { runs.append(current) }
        return runs
    }
}

struct HealthReportChoice: Identifiable, Hashable {
    let item: String
    let topic: String
    let label: String
    var id: String { "\(item)-\(topic)" }

    static func decode(_ response: JSON) throws -> [HealthReportChoice] {
        guard response["result"].text == "ok", response.fields.keys.contains("data") else {
            throw OperationError.invalid
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-")
        var choices: [HealthReportChoice] = []
        for (topic, items) in response["data"].fields.sorted(by: { $0.key < $1.key }) {
            guard !topic.isEmpty, topic.utf8.count <= 40, topic.rangeOfCharacter(from: allowed.inverted) == nil else {
                continue
            }
            for item in items.list.prefix(100) {
                guard case .string(let name) = item, !name.isEmpty, name.utf8.count <= 90,
                    name.rangeOfCharacter(from: allowed.inverted) == nil
                else { continue }
                let description = response["interfaces"][name]["descr"].text
                choices.append(
                    HealthReportChoice(
                        item: name, topic: topic,
                        label: "\(topic.capitalized) · \(description.isEmpty ? name : description)"))
            }
        }
        var seen: Set<String> = []
        return choices.prefix(300).filter { seen.insert($0.id).inserted }
    }

    static func series(_ response: JSON) throws -> [ReportSeries] {
        guard response["title"].text != "error", case .array(let data) = response["set"]["data"] else {
            throw OperationError.invalid
        }
        var seen: Set<String> = []
        return data.prefix(30).compactMap { series in
            guard case .string(let key) = series["key"], !key.isEmpty, seen.insert(key).inserted else { return nil }
            let unit = response["field_units"][key].text
            let scale = reportNumber(response["field_scales"][key]) ?? 1
            return ReportSeries(
                id: key, label: key, unit: unit, samples: ReportSeries.decodePairs(series["values"], scale: scale))
        }
    }
}

struct ReportRow: Identifiable {
    let id: String
    let label: String
    let value: String
    var detail: String? = nil
}

struct NetFlowCacheRow: Identifiable, Equatable {
    let id: String
    let interface: String
    let destinations: Int?
    let sources: Int?
    let packets: Int?

    static func decode(_ response: JSON) throws -> [NetFlowCacheRow] {
        if response == .array([]) { return [] }
        guard case .object(let entries) = response else { throw OperationError.invalid }
        return entries.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.prefix(250).map {
            key, row in
            NetFlowCacheRow(
                id: key, interface: row["if"].text, destinations: reportCount(row["DstIPaddresses"]),
                sources: reportCount(row["SrcIPaddresses"]), packets: reportCount(row["Pkts"]))
        }
    }
}

func reportNumber(_ value: JSON) -> Double? {
    switch value {
    case .number(let number) where number.isFinite: return number
    case .string(let text): return Double(text).flatMap { $0.isFinite ? $0 : nil }
    default: return nil
    }
}

func reportCount(_ value: JSON) -> Int? {
    guard let number = reportNumber(value), number >= 0 else { return nil }
    return Int(exactly: number)
}

func reportFlag(_ value: JSON) -> Bool? {
    switch value.text {
    case "1": return true
    case "0": return false
    default: return nil
    }
}

func insightSeries(_ response: JSON) throws -> [ReportSeries] {
    guard case .array(let raw) = response else { throw OperationError.invalid }
    var seen: Set<String> = []
    return raw.prefix(60).compactMap { series in
        guard case .string(let key) = series["key"], !key.isEmpty, seen.insert(key).inserted else { return nil }
        let interface = series["interface"].text.isEmpty ? key : series["interface"].text
        let direction =
            switch series["direction"].text {
            case "in": "Inbound"
            case "out": "Outbound"
            default: ""
            }
        let label = direction.isEmpty ? interface : "\(interface) · \(direction)"
        return ReportSeries(id: key, label: label, unit: "bit/s", samples: ReportSeries.decodePairs(series["values"]))
    }
}

func dnsReportSeries(_ response: JSON) throws -> [ReportSeries] {
    if response == .array([]) { return [] }
    guard case .object(let bins) = response else { throw OperationError.invalid }
    let ordered = bins.compactMap { timestamp, row -> (Date, JSON)? in
        guard let seconds = Double(timestamp), seconds.isFinite, seconds > 0, seconds < 33_000_000_000 else {
            return nil
        }
        return (Date(timeIntervalSince1970: seconds), row)
    }.sorted { $0.0 < $1.0 }.suffix(2_400)
    return [("total", "Queries"), ("blocked", "Blocked"), ("cached", "Cached"), ("resolved", "Resolved")].map {
        key, label in
        ReportSeries(
            id: key, label: label, unit: "queries / interval",
            samples: ordered.map { date, row in
                ReportSeries.Sample(date: date, value: reportCount(row[key]).map(Double.init))
            })
    }.filter { $0.samples.contains { $0.value != nil } }
}
