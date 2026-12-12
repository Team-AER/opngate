import Foundation
import OpnGateKit
import Testing

@Test func countersResetAndGap() {
    var series = TrafficSeries()
    func packet(_ t: Double, _ bytes: Double) -> JSON {
        [
            "time": .number(t),
            "interfaces": ["wan": ["bytes received": .number(bytes), "bytes transmitted": .number(bytes / 2)]],
        ]
    }
    series.ingest(packet(10, 0), interface: "wan")
    series.ingest(packet(12, 2_000_000), interface: "wan")
    #expect(series.samples.first?.inbound == 8)
    #expect(series.samples.first?.outbound == 4)
    series.ingest(packet(13, 0), interface: "wan")
    series.ingest(packet(40, 10), interface: "wan")
    #expect(series.samples.count == 1)
    series.ingest(packet(41, 20), interface: "wan")
    #expect(series.samples.last?.segment == 2)
    series.ingest(packet(1, 0), interface: "wan")
    #expect(series.samples.isEmpty)
}
@Test func absenceOfMonitoringIsNotOnline() {
    #expect(!Gateway(["status": "none", "monitor": "~", "delay": "~"]).healthy)
    #expect(Gateway(["status": "none", "monitor": "example", "delay": "12.0"]).healthy)
    #expect(Gateway(["status": "down"]).state == "Offline")
}
@Test func selectMapsAndPatchEnvelope() throws {
    var j: JSON = ["rule": ["interface": ["wan": ["selected": 0], "lan": ["selected": "1"]]]]
    #expect(j.nested("rule.interface").selectedValue == "lan")
    j.insert("1", at: "rule.log")
    #expect(j["rule"]["log"].flag)
    #expect(try JSONDecoder().decode(JSON.self, from: JSONEncoder().encode(j)) == j)
    #expect(JSON.sensitive("server.privkey"))
    #expect(JSON.sensitive("user.password"))
}
@Test func apiRoutes() throws {
    let rule = try #require(FormAPI.lookup("Firewall/dialogFilterRule"))
    #expect(rule.search == "firewall/filter/search_rule")
    #expect(rule.route("set", id: "abc") == "firewall/filter/set_rule/abc")
    #expect(FormAPI.lookup("Unbound/dnsbl")?.search == "unbound/settings/search_dnsbl")
    #expect(FormAPI.lookup("Relayd/host")?.route("add") == "relayd/settings/set/host")
    #expect(FormAPI.lookup("Community/Unknown") == nil)
}
