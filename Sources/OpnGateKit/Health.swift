import Foundation

public struct Gateway: Sendable, Identifiable {
    public let id: String
    public let state: String
    public let measured: Bool
    public let rtt: String
    public let loss: String
    public var healthy: Bool { state == "Online" }
    public init(_ input: JSON) {
        id = input["name"].text
        let raw = input["status"].text.lowercased()
        let delay = input["delay"].text
        let lossValue = input["loss"].text
        let valid = !["", "~"].contains(input["monitor"].text) && !["", "~"].contains(delay)
        measured = valid
        rtt = Self.format(delay, unit: " ms")
        loss = Self.format(lossValue, unit: "%")
        state =
            switch raw {
            case "none", "online": valid ? "Online" : "Unmonitored"
            case "down", "force_down", "offline": "Offline"
            case "delay": "Latency"
            case "loss", "delay+loss": "Packet loss"
            default: "Unknown"
            }
    }
    private static func format(_ value: String, unit: String) -> String {
        if value == "~" || value.isEmpty { return "—" }
        return Double(value) != nil ? value + unit : value
    }
}

public struct TrafficPoint: Sendable, Identifiable {
    public let id: Double
    public let inbound: Double
    public let outbound: Double
    public let segment: Int
    public init(id: Double, inbound: Double, outbound: Double, segment: Int = 0) {
        self.id = id
        self.inbound = inbound
        self.outbound = outbound
        self.segment = segment
    }
}

public struct TrafficSeries: Sendable {
    private var previous: (Double, Double, Double)?
    private var segment = 0
    public private(set) var samples: [TrafficPoint] = []
    public init() {}
    public mutating func ingest(_ packet: JSON, interface: String) {
        let row = packet["interfaces"][interface]
        guard let t = Double(packet["time"].text), t.isFinite,
            let a = Double(row["bytes received"].text), a >= 0, a.isFinite,
            let b = Double(row["bytes transmitted"].text), b >= 0, b.isFinite
        else {
            previous = nil
            segment += 1
            return
        }
        defer { previous = (t, a, b) }
        guard let p = previous else { return }
        let elapsed = t - p.0
        guard elapsed > 0, elapsed <= 15, a >= p.1, b >= p.2 else {
            segment += 1
            if elapsed <= 0 || elapsed > 60 { samples.removeAll() }
            return
        }
        let scale = 8 / elapsed / 1_000_000
        let input = (a - p.1) * scale
        let output = (b - p.2) * scale
        guard input.isFinite, output.isFinite else { return }
        samples.append(.init(id: t, inbound: input, outbound: output, segment: segment))
        samples = Array(samples.filter { $0.id >= t - 60 }.suffix(120))
    }
}
