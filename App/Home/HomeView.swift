import Charts
import OpnGateKit
import SwiftUI

@MainActor @Observable
final class Dashboard {
    var device = ""
    var version = ""
    var uptime = ""
    var load = ""
    var memory: Double?
    var disk: Double?
    var temperature: Double?
    var activeStates = ""
    var gateways: [Gateway] = []
    var gatewayIssue: String?
    var issue: String?
    var trafficIssue: String?
    var interfaces = [String: String]()
    var selection = "wan"
    var series = TrafficSeries()
    static func uptimeText(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.lowercased().hasPrefix("up ") ? String(trimmed.dropFirst(3)) : trimmed
    }

    var timeWindow: ClosedRange<Double> {
        let latest = series.samples.last?.id ?? 0
        return (latest - 60)...latest
    }
    var lastRead: Date?
    var trafficAt: Date?
    var paused = false
    var samples: [TrafficPoint] { series.samples }

    func refresh(_ w: Workspace, tick: Int) async {
        let stamp = w.generation
        let chosen = selection
        do {
            let data = try await w.read("diagnostics/traffic/interface")
            guard stamp == w.generation, chosen == selection else { return }
            interfaces = data["interfaces"].fields.mapValues { $0["name"].text }
            if !interfaces.keys.contains(chosen), let first = interfaces.keys.sorted().first { selection = first }
            if w.isReview && series.samples.isEmpty {
                for packet in data["review_history"].list { series.ingest(packet, interface: selection) }
            }
            series.ingest(data, interface: selection)
            trafficAt = .now
            trafficIssue = interfaces.isEmpty ? "No traffic counters available." : nil
        } catch { trafficIssue = error.localizedDescription }
        if tick % 3 == 0 {
            do {
                let response = try await w.read("routes/gateway/status")
                gateways = response["items"].list.map(Gateway.init)
                gatewayIssue = response["status"].text == "ok" ? nil : "No monitoring data"
            } catch { gatewayIssue = error.localizedDescription }
        }
        if tick % 6 == 0 {
            let queries = [
                "system_information", "system_time", "system_resources", "system_disk", "system_temperature",
                "pf_states",
            ]
            var failed = 0
            for key in queries {
                guard stamp == w.generation, !Task.isCancelled else { return }
                do {
                    let path = key == "pf_states" ? "diagnostics/firewall/pf_states" : "diagnostics/system/" + key
                    let v = try await w.read(path)
                    switch key {
                    case "system_information":
                        device = v["name"].text
                        version = v["versions"].list.first?.text ?? ""
                    case "system_time":
                        uptime = Self.uptimeText(v["uptime"].text)
                        load = v["loadavg"].text
                    case "system_resources":
                        let m = v["memory"]
                        if let used = Double(m["used"].text), let total = Double(m["total"].text), total > 0 {
                            memory = used / total * 100
                        }
                    case "system_disk":
                        disk = v["devices"].list.first { $0["mountpoint"].text == "/" }.flatMap {
                            Double($0["used_pct"].text)
                        }
                    case "system_temperature":
                        temperature = v.list.compactMap { Double($0["temperature"].text) }.filter(\.isFinite).max()
                    default: activeStates = v["current"].text
                    }
                } catch { failed += 1 }
            }
            issue =
                failed == 0
                ? nil : "\(failed) system reads failed. Some values may be stale. Check access and connectivity."
            if failed < queries.count { lastRead = .now }
        }
    }
}

struct HomeView: View {
    @Environment(Workspace.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.dynamicTypeSize) private var type
    private var stacked: Bool { type >= .xxLarge }
    @State private var model = Dashboard()
    @State private var refreshID = UUID()
    @State private var appeared = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !model.version.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            version.fixedSize()
                            Spacer()
                            uptime.fixedSize()
                        }
                        VStack(alignment: .leading) {
                            version
                            uptime
                        }
                    }.font(.footnote.monospacedDigit()).foregroundStyle(Color.bwMuted)
                }
                if let issue = model.issue { Label(issue, systemImage: "exclamationmark.triangle").font(.footnote) }
                traffic
                let metrics = stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
                metrics {
                    metric("Memory", model.memory, "%", icon: "memorychip")
                    metric("Disk", model.disk, "%", icon: "internaldrive")
                    metric("Peak temp", model.temperature, "°C", icon: "thermometer.medium")
                }.fixedSize(horizontal: false, vertical: true)
                if size == .regular && !stacked {
                    HStack(alignment: .top, spacing: 16) {
                        gatewayBlock
                        shortcuts
                    }
                } else {
                    gatewayBlock
                    shortcuts
                }
                VStack(alignment: .leading, spacing: 12) {
                    CopyValue("Firewall", value: model.device.isEmpty ? session.profile.name : model.device, showsLabel: false).font(.headline)
                    if let last = model.lastRead {
                        LabeledContent("System updated") { Text(last, style: .time).monospacedDigit() }.font(
                            .subheadline)
                    }
                    stat("Load average", model.load)
                    stat("Active states", model.activeStates)
                    Divider()
                    NavigationLink(value: "receipts") { Label("Change history", systemImage: "clock.arrow.circlepath") }
                }.surface()
            }
            .frame(maxWidth: 1024).padding(.horizontal, 18).padding(.bottom, 20)
        }
        .background(ThemeFill.canvas).navigationTitle("Dashboard")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(model.paused ? "Resume" : "Pause", systemImage: model.paused ? "play.fill" : "pause.fill") {
                    model.paused.toggle()
                }
            }
        }
        .refreshable { refreshID = UUID() }
        .task(id: "\(refreshID)-\(model.paused)-\(scene)-\(model.selection)") {
            guard scene == .active else { return }
            var tick = 0
            while !Task.isCancelled && !model.paused {
                await model.refresh(session, tick: tick)
                tick = (tick + 1) % 6
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
        .onChange(of: model.selection) { model.series = TrafficSeries() }
    }

    private var version: some View {
        Text(model.version).textSelection(.enabled)
    }
    private var uptime: some View {
        Label(model.uptime.isEmpty ? "Uptime unavailable" : "Up " + model.uptime, systemImage: "clock")
    }
    private var traffic: some View {
        let points = model.samples
        return VStack(alignment: .leading, spacing: 14) {
            let layout =
                stacked
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Menu {
                    ForEach(model.interfaces.keys.sorted(), id: \.self) { key in
                        Button(model.interfaces[key] ?? key) { model.selection = key }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text((model.interfaces[model.selection] ?? model.selection.uppercased()) + " traffic").font(
                            .headline)
                        if model.interfaces.count > 1 { Image(systemName: "chevron.down").font(.caption) }
                    }
                }.foregroundStyle(.primary).disabled(model.interfaces.count < 2)
                if !stacked { Spacer() }
                TimelineView(.periodic(from: .now, by: 5)) { context in
                    let stale = context.date.timeIntervalSince(model.trafficAt ?? .distantPast) > 10
                    let waiting = model.trafficAt == nil && model.trafficIssue == nil
                    let warning = stale || model.trafficIssue != nil
                    let state = model.paused ? "Paused" : waiting ? "Connecting" : warning ? "Stale" : "Live"
                    Label(
                        state,
                        systemImage: model.paused
                            ? "pause.circle" : waiting ? "clock" : warning ? "exclamationmark.triangle" : "waveform"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(
                        model.paused || waiting ? Color.bwMuted : warning ? Color.bwAccent : Color.bwPositive)
                }
            }
            layout {
                rate("Inbound", points.last?.inbound, .bwPositive, "arrow.down")
                rate("Outbound", points.last?.outbound, .bwOutbound, "arrow.up")
            }
            if points.isEmpty {
                Text(model.trafficIssue ?? "Waiting for two traffic samples…").font(.footnote)
                    .foregroundStyle(Color.bwMuted).frame(maxWidth: .infinity, minHeight: 100)
            } else {
                Chart {
                    ForEach(points) { sample in
                        AreaMark(
                            x: .value("Time", sample.id), y: .value("Received", sample.inbound),
                            series: .value("Interval", sample.segment)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color.bwPositive.opacity(0.36), Color.bwPositive.opacity(0.01)],
                                startPoint: .top, endPoint: .bottom))
                        LineMark(
                            x: .value("Time", sample.id), y: .value("Inbound Mb/s", sample.inbound),
                            series: .value("Stream", "in\(sample.segment)")
                        )
                        .foregroundStyle(Color.bwPositive).lineStyle(.init(lineWidth: 2))
                        LineMark(
                            x: .value("Time", sample.id), y: .value("Outbound Mb/s", sample.outbound),
                            series: .value("Stream", "out\(sample.segment)")
                        )
                        .foregroundStyle(Color.bwOutbound).lineStyle(.init(lineWidth: 1.8, dash: [5, 2]))
                    }
                }
                .chartXScale(domain: model.timeWindow)
                .chartXAxis(.hidden).chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine(stroke: .init(dash: [3, 4])).foregroundStyle(Color.bwMuted.opacity(0.32))
                        AxisValueLabel {
                            if let rate = value.as(Double.self), rate > 0 {
                                Text(rate, format: .number.notation(.compactName)).font(.caption2.monospacedDigit())
                                    .foregroundStyle(Color.bwMuted)
                            }
                        }
                    }
                }
                .chartYScale(domain: 0...max(1, (points.map { max($0.inbound, $0.outbound) }.max() ?? 1) * 1.08))
                .frame(height: size == .regular ? 192 : 122)
                .mask(alignment: .leading) {
                    Rectangle().scaleEffect(x: appeared || reduceMotion ? 1 : 0, anchor: .leading)
                }
                .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.5)) { appeared = true } }
                HStack {
                    Text("60s ago")
                    Spacer()
                    Text(model.paused || model.trafficIssue != nil ? "Last sample" : "Now")
                }.font(.caption.monospacedDigit()).foregroundStyle(Color.bwMuted)
                if let issue = model.trafficIssue { Text(issue).font(.caption).foregroundStyle(Color.bwAccent) }
            }
        }.surface()
    }
    private func rate(_ name: String, _ value: Double?, _ color: Color, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(name, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(color)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value?.formatted(.number.precision(.fractionLength(0...1))) ?? "—")
                    .font(.system(.largeTitle, design: .rounded, weight: .semibold)).contentTransition(
                        reduceMotion ? .identity : .numericText()
                    )
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: value)
                Text("Mb/s").font(.caption.weight(.medium))
            }.lineLimit(1).minimumScaleFactor(0.58).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metric(_ title: String, _ amount: Double?, _ unit: String, icon: String) -> some View {
        let layout =
            stacked ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        return layout {
            HStack(spacing: 4) {
                if size == .regular || stacked { Image(systemName: icon).accessibilityHidden(true) }
                Text(title)
            }.font(.caption.weight(.semibold)).foregroundStyle(Color.bwMuted)
            if stacked { Spacer() }
            Text(amount.map { $0.formatted(.number.precision(.fractionLength(0))) + unit } ?? "—")
                .font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit().minimumScaleFactor(0.5)
                .lineLimit(1)
            if !stacked && unit == "%", let amount {
                ProgressView(value: min(1, max(0, amount / 100)))
                    .tint(Color.bwPositive).accessibilityHidden(true)
            }
        }.padding(13)
            .frame(maxWidth: .infinity, maxHeight: stacked ? nil : .infinity, alignment: .topLeading)
            .background(ThemeFill.surface, in: .rect(cornerRadius: 18))
    }
    private var gatewayBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Gateways").font(.headline)
                Spacer()
                if !stacked { Text("RTT · Loss").font(.caption).foregroundStyle(Color.bwMuted) }
            }
            if let issue = model.gatewayIssue { Text(issue).font(.footnote).foregroundStyle(Color.bwAccent) }
            if model.gateways.isEmpty && model.gatewayIssue == nil {
                Text("No measurements").foregroundStyle(Color.bwMuted)
            }
            ForEach(model.gateways) { gateway in
                NavigationLink(value: "/ui/routing/configuration") {
                    let name = Label {
                        Text(gateway.id).font(.subheadline.weight(.semibold))
                    } icon: {
                        Image(systemName: gateway.healthy ? "checkmark.circle.fill" : "exclamationmark.circle")
                            .foregroundStyle(gateway.healthy ? Color.bwPositive : .bwAccent)
                    }
                    let numbers = Text("\(gateway.rtt) · \(gateway.loss)").font(.caption.monospacedDigit())
                        .foregroundStyle(Color.bwMuted)
                    VStack(alignment: .leading, spacing: 4) {
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                name.fixedSize()
                                Spacer()
                                numbers.fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                name
                                numbers
                            }
                        }
                        if !gateway.healthy { Text(gateway.state).font(.caption) }
                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(
                            "\(gateway.id), \(gateway.state), round trip \(gateway.rtt), loss \(gateway.loss)")
                }.buttonStyle(.plain)
            }
        }.surface()
    }
    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Quick access").font(.headline).padding(.bottom, 4)
            quick("Kea DHCP", "network", "kea")
            quick("Firmware", "arrow.down.circle", "firmware")
            quick("Service status", "server.rack", "runtime")
            quick("Firewall log", "list.bullet.rectangle", "events")
        }.surface()
    }
    private func quick(_ name: String, _ symbol: String, _ path: String) -> some View {
        NavigationLink(value: path) {
            HStack {
                Image(systemName: symbol).foregroundStyle(.tint).frame(width: 22)
                Text(name)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func stat(_ label: String, _ value: String) -> some View {
        CopyValue(label, value: value.isEmpty ? "—" : value).font(.subheadline).monospacedDigit()
    }
}
extension View {
    func surface() -> some View {
        padding(16).frame(maxWidth: .infinity, alignment: .leading).background(
            ThemeFill.surface, in: .rect(cornerRadius: 22))
    }
}
