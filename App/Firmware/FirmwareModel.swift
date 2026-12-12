import Foundation
import Observation
import OpnGateKit

@MainActor @Observable
final class FirmwareModel {
    static let shared = FirmwareModel()
    private(set) var generation: UUID?
    private(set) var status: JSON = .null
    private(set) var info: JSON = .null
    private var system: JSON = .null
    private var processor: JSON = .null
    private(set) var execution = ""
    private(set) var safety: FirmwareSafety?
    private(set) var job: FirmwareJob?
    private(set) var activity = ""
    private(set) var externalActivity = ""
    private(set) var previousLog = ""
    private(set) var audits: [FirmwareOperation: String] = [:]
    private(set) var loading = false
    private(set) var following = false
    private var followID: UUID?
    private(set) var submitting = false
    var issue = ""
    var offer: FirmwareOffer? { FirmwareOffer(status) }
    var facts: FirmwareFacts { .init(status: status, info: info, system: system, processorRecord: processor) }
    var build: String { facts.build }
    var packages: [FirmwarePackage] { info["package"].list.map(FirmwarePackage.init).filter { firmwareSegment($0.id) } }
    var pluginRows: [FirmwarePackage] {
        info["plugin"].list.map(FirmwarePackage.init).filter { firmwareSegment($0.id) }
    }
    var plugins: [FirmwarePackage] { pluginRows.filter(\.appearsInStandardInventory) }
    var catalogReported: Bool { info["plugin"] != .null }
    var installedPackages: [FirmwarePackage] {
        let standardNames = Set(plugins.map(\.id))
        return packages.filter { $0.installed && (!$0.id.hasPrefix("os-") || standardNames.contains($0.id)) }
    }
    var idle: Bool { execution == "ready" && !submitting && !loading && !journalBlocked && job?.resolved != false }
    private let journalFolder: URL

    init(journalFolder: URL = URL.applicationSupportDirectory.appending(path: "Firmware")) {
        self.journalFolder = journalFolder
    }

    func activate(_ workspace: Workspace) async {
        if generation != workspace.generation {
            generation = workspace.generation
            status = .null
            info = .null
            system = .null
            processor = .null
            execution = ""
            safety = nil
            journalBlocked = false
            job = protectedJob(workspace.profile.id)
            if job?.phase == .submitting { job?.phase = .acknowledgmentUnknown }
            activity = ""
            externalActivity = ""
            previousLog = ""
            audits = [:]
            issue = ""
            following = false
            followID = nil
            loading = false
        }
        await refresh(workspace)
    }

    func refresh(_ workspace: Workspace) async {
        guard !loading, !submitting, generation == workspace.generation else { return }
        let stamp = workspace.generation
        loading = true
        defer { if generation == stamp { loading = false } }
        issue = ""
        async let runningRead = try? read(workspace, "running")
        async let statusRead = try? read(workspace, "status")
        async let infoRead = try? read(workspace, "info")
        async let systemRead = try? workspace.read("diagnostics/system/system_information")
        async let processorRead = try? workspace.read("diagnostics/cpu_usage/getcputype")
        let (running, currentStatus, currentInfo, currentSystem, currentProcessor) =
            await (runningRead, statusRead, infoRead, systemRead, processorRead)
        guard !Task.isCancelled, stamp == generation, stamp == workspace.generation else { return }
        let runningStatus = running?["status"].text ?? ""
        execution = ["ready", "busy"].contains(runningStatus) ? runningStatus : ""
        status = currentStatus ?? .null
        info = currentInfo ?? .null
        system = currentSystem ?? .null
        processor = currentProcessor ?? .null
        if status["status"].text.isEmpty && info == .null {
            issue = "Firmware information is unavailable. Check the connection and firmware permissions."
        } else if info["package"] == .null {
            issue = "The appliance did not provide its package inventory."
        }
        if workspace.canWrite, let currentInfo {
            let snapshot = try? await capture(workspace, info: currentInfo)
            guard !Task.isCancelled, stamp == generation, stamp == workspace.generation else { return }
            safety = snapshot
        }
        if execution == "busy" || job != nil {
            let current = try? await read(workspace, "upgradestatus")
            guard !Task.isCancelled, stamp == generation, stamp == workspace.generation, let current else { return }
            let log = current["log"].text
            if execution == "busy", job?.resolved != false { externalActivity = firmwarePlain(log) }
            if job?.recognizes(log) == true { activity = firmwarePlain(log) }
        }
    }

    func read(_ workspace: Workspace, _ endpoint: String, body: JSON? = nil) async throws -> JSON {
        return try await workspace.read("core/firmware/\(endpoint)", body: body)
    }

    func notes(_ workspace: Workspace, version: String) async throws -> String {
        guard firmwareSegment(version) else {
            throw FirmwareIssue(message: "The release has no usable version identifier.")
        }
        let response = try await read(workspace, "changelog/\(version)", body: [:])
        return try nonempty(response["html"].text, fallback: "Release notes were unavailable for this version.")
    }

    func details(_ workspace: Workspace, package: String, license: Bool = false) async throws -> String {
        guard firmwareSegment(package) else { throw FirmwareIssue(message: "The package identifier is unavailable.") }
        let field = license ? "license" : "details"
        return try nonempty(
            try await read(workspace, "\(field)/\(package)", body: [:])[field].text,
            fallback: "The repository did not supply package \(field).")
    }

    func loadPrevious(_ workspace: Workspace) async {
        do {
            let result = try await read(workspace, "log/0", body: [:])
            guard result["status"].text == "ok" else {
                throw FirmwareIssue(message: "The prior upgrade log is unavailable.")
            }
            let value = firmwarePlain(result["log"].text)
            previousLog = value.isEmpty ? "No prior upgrade log is available on the firewall." : value
        } catch { previousLog = readable(error, fallback: "The prior upgrade log could not be read.") }
    }

    func reconcileAllowed(_ operation: FirmwareOperation) -> Bool {
        Self.reconcileAllowed(operation, rows: pluginRows)
    }

    static func reconcileAllowed(_ operation: FirmwareOperation, rows: [FirmwarePackage]) -> Bool {
        // Both endpoints are global. Prevent changes to configured or installed plugins outside this catalog.
        let affected = rows.filter {
            operation == .syncPlugins ? $0.configured && !$0.installed : $0.configured || $0.installed
        }
        return !affected.isEmpty && affected.allSatisfy(\.standard)
            && (operation == .syncPlugins || affected.contains { $0.configured != $0.installed })
    }

    func submit(_ request: FirmwareRequest, _ workspace: Workspace) async {
        guard workspace.canWrite, idle, generation == workspace.generation else { return }
        guard request.generation == workspace.generation else {
            issue = "The connection changed after review. Open the operation again."
            return
        }
        let stamp = workspace.generation
        issue = ""
        submitting = true
        defer { submitting = false }
        let endpoint = [request.operation.endpoint, request.package?.id].compactMap { $0 }.joined(separator: "/")
        var recorded: FirmwareJob?
        do {
            let receipt = try await workspace.mutate("core/firmware/\(endpoint)", title: request.operation.title) {
                let current = try await self.capturePreflight(request, workspace)
                try self.save(current)
                recorded = current
                self.job = current
                self.activity = ""
            }
            if var current = recorded {
                let result = receipt["status"].text.lowercased()
                let ack = receipt["msg_uuid"].text
                current.lastContact = Date()
                if ["failure", "failed", "error"].contains(result) && !request.operation.synchronous {
                    current.phase = .rejected
                    current.findings = ["The firmware controller explicitly rejected the request."]
                } else if let uuid = UUID(uuidString: ack), result == "ok" {
                    current.uuid = uuid.uuidString
                    current.phase = .queued
                } else {
                    current.phase = .acknowledgmentUnknown
                }
                saveUpdate(current, stamp: stamp)
            }
        } catch {
            if var current = recorded {
                if let connection = error as? ConnectionError,
                    [.credentialsRejected, .denied, .unknownRoute].contains(connection)
                {
                    current.phase = .rejected
                    current.lastContact = Date()
                    current.findings = [connection.localizedDescription]
                } else if (error as? OperationError) == .storage {
                    current.phase = .rejected
                    current.findings = ["The app could not save the dispatch receipt. The request was never sent."]
                } else {
                    current.phase = .acknowledgmentUnknown
                    current.findings = [
                        "The dispatch outcome is unknown. The app will observe the appliance without resubmitting the request."
                    ]
                }
                saveUpdate(current, stamp: stamp)
            } else if generation == stamp {
                issue = readable(
                    error,
                    fallback: "The request could not be submitted. Review the current connection and permissions.")
            }
        }
    }

    private func capturePreflight(_ request: FirmwareRequest, _ workspace: Workspace) async throws -> FirmwareJob {
        guard request.generation == workspace.generation,
            request.operation.packageAction == (request.package != nil),
            request.operation.offersFirmware == (request.offer != nil),
            request.offer == nil || request.offer?.kind == request.operation
        else { throw OperationError.changed }
        let state = try await read(workspace, "running")["status"].text
        guard state == "ready" else {
            throw FirmwareIssue(message: "Firmware is busy or its state is unknown. Refresh to observe the active job.")
        }
        let currentStatus = try await read(workspace, "status")
        let currentInfo = try await read(workspace, "info")
        let baseline = try await capture(workspace, info: currentInfo)
        guard !baseline.node.isEmpty, !baseline.build.isEmpty, baseline.build != "unknown", !baseline.edition.isEmpty,
            !baseline.architecture.isEmpty
        else {
            throw FirmwareIssue(message: "The node, installed build, edition or architecture could not be verified.")
        }
        if request.mayReboot && baseline.boot.isEmpty {
            throw FirmwareIssue(message: "The current boot could not be verified for this rebooting operation.")
        }
        if let reviewed = request.safety,
            reviewed.node != baseline.node || reviewed.architecture != baseline.architecture
        {
            throw OperationError.changed
        }
        if let offered = request.offer {
            guard offered == FirmwareOffer(currentStatus), request.safety?.matchesReview(baseline) == true else {
                throw FirmwareIssue(
                    message:
                        "The offer, appliance identity or recovery baseline changed. Refresh and review the current plan."
                )
            }
            guard currentStatus["connection"].text == "ok", currentStatus["repository"].text == "ok" else {
                throw FirmwareIssue(message: "Repository connectivity or trust is unverified.")
            }
            if offered.kind == .upgrade && offered.target == nil {
                throw FirmwareIssue(message: "The major upgrade target could not be verified.")
            }
        } else if request.requiresRecovery, request.safety?.matchesReview(baseline) != true {
            throw FirmwareIssue(message: "The appliance or recovery baseline changed. Refresh before continuing.")
        }
        if let selected = request.package {
            let list = currentInfo[selected.standard ? "plugin" : "package"].list.map(FirmwarePackage.init)
            guard firmwareSegment(selected.id), list.contains(selected), request.operation.supports(selected),
                selected.standard || selected.trusted && !selected.id.hasPrefix("os-")
            else {
                throw FirmwareIssue(
                    message: "Package availability, eligibility or metadata changed. Refresh and review it again.")
            }
        }
        if request.operation.synchronous {
            let current = currentInfo["plugin"].list.map(FirmwarePackage.init)
            guard currentInfo["plugin"] != .null, Self.reconcileAllowed(request.operation, rows: current),
                current == pluginRows
            else {
                throw FirmwareIssue(
                    message:
                        "The configured plugin set changed or reconciliation could affect packages outside the standard catalog."
                )
            }
        }
        let prior = try await read(workspace, "upgradestatus")
        guard try await read(workspace, "running")["status"].text == "ready" else {
            throw FirmwareIssue(message: "Another firmware job started during review.")
        }
        return makeJob(
            request, workspace, baseline: baseline, prior: prior["log"].text,
            lastCheck: firmwareLastCheck(status: currentStatus, info: currentInfo))
    }

    private func makeJob(
        _ request: FirmwareRequest, _ workspace: Workspace, baseline: FirmwareSafety, prior: String, lastCheck: String
    ) -> FirmwareJob {
        FirmwareJob(
            id: UUID(), profileID: workspace.profile.id, started: Date(), operation: request.operation,
            package: request.package?.id, expectedPackageVersion: request.package?.version, offer: request.offer,
            baseline: baseline, priorLog: firmwareDigest(prior), priorCheck: lastCheck, mayReboot: request.mayReboot,
            phase: .submitting)
    }

    private func capture(_ workspace: Workspace, info: JSON) async throws -> FirmwareSafety {
        let plugins = info["plugin"].list.map(FirmwarePackage.init)
        let product = info["product"]
        let identity = try await workspace.read("diagnostics/system/system_information")
        let time = try? await workspace.read("diagnostics/system/system_time")
        let service = try? await workspace.read(
            "core/service/search", body: ["current": 1, "rowCount": -1, "searchPhrase": ""])
        let gateway = try? await workspace.read("routes/gateway/status")
        let vip = try? await workspace.read(
            "diagnostics/interface/get_vip_status",
            body: ["current": 1, "rowCount": -1, "searchPhrase": "", "mode": ["carp"]])
        try Task.checkCancellation()
        let services = service.flatMap {
            $0["rows"] == .null ? nil : indexed($0.rows, key: "id") { $0["running"].flag ? "running" : "stopped" }
        }
        let gateways = gateway.flatMap {
            $0["status"].text != "ok" ? nil : indexed($0["items"].list, key: "name", value: firmwareGatewayState)
        }
        let roles = vip.flatMap { value in
            value["rows"] == .null
                ? nil
                : Dictionary(
                    value.rows.map {
                        (
                            [$0["interface"].text, $0["vhid"].text, $0["subnet"].text].joined(separator: "/"),
                            $0["status"].text
                        )
                    }, uniquingKeysWith: { _, new in new })
        }
        let probes = await captureProbes(workspace, services: services)
        try Task.checkCancellation()
        return .init(
            node: identity["name"].text, architecture: product["product_arch"].text, edition: info["product_id"].text,
            build: info["product_version"].text, boot: time?["boottime"].text ?? "", services: services,
            gateways: gateways, roles: roles,
            extensions: plugins.filter(\.installed).map(\.id).sorted(),
            expectedPlugins: plugins.filter(\.configured).map(\.id).sorted(),
            hardware: firstFirmwareText(product["product_device"], product["product_platform"]), probes: probes,
            packageFingerprint: packageInventoryFingerprint(info))
    }

    private func packageInventoryFingerprint(_ info: JSON) -> String {
        let rows = info["package"].list.map(FirmwarePackage.init).filter(\.installed).sorted { $0.id < $1.id }
        let devices = rows.map { [$0.id, $0.version, $0.repository, String($0.locked)] }
        return firmwareDigest(devices)
    }

    private func captureProbes(_ workspace: Workspace, services: [String: String]?) async -> [String: Int]? {
        guard let services else { return nil }
        let running = Set(
            services.filter { $0.value == "running" }.keys.compactMap {
                $0.split(separator: "/").first.map(String.init)
            })
        let grid: JSON = ["current": 1, "rowCount": -1, "searchPhrase": ""]
        var probes: [String: Int] = [:]
        if running.contains("unbound") {
            let response = try? await workspace.read("unbound/diagnostics/stats")
            probes["Unbound statistics"] = response?["status"].text == "ok" ? 1 : -1
        }
        if running.contains("wireguard") {
            let response = try? await workspace.read("wireguard/service/show", body: grid)
            probes["WireGuard online peers"] =
                response?["rows"] == nil || response?["rows"] == JSON.null
                ? -1 : response?.rows.filter { $0["peer-status"].text == "online" }.count
        }
        if running.contains("strongswan") {
            let response = try? await workspace.read("ipsec/sessions/search_phase1", body: grid)
            probes["IPsec connected associations"] =
                response?["rows"] == nil || response?["rows"] == JSON.null
                ? -1 : response?.rows.filter { $0["connected"].flag }.count
        }
        if running.contains("openvpn") {
            let response = try? await workspace.read("openvpn/service/search_sessions", body: grid)
            probes["OpenVPN reported sessions"] =
                response?["rows"] == nil || response?["rows"] == JSON.null
                ? -1 : response?.rows.filter { !$0["connected_since"].text.isEmpty || $0["is_client"].flag }.count
        }
        return probes
    }

    private func indexed(_ values: [JSON], key: String, value: (JSON) -> String) -> [String: String] {
        Dictionary(
            values.filter { !$0[key].text.isEmpty }.map { ($0[key].text, value($0)) },
            uniquingKeysWith: { _, new in new })
    }

    private func protectedJob(_ profile: UUID) -> FirmwareJob? {
        do {
            let data = try Data(contentsOf: jobURL(profile))
            return try JSONDecoder().decode(FirmwareJob.self, from: data)
        } catch CocoaError.fileReadNoSuchFile { return nil } catch {
            journalBlocked = true
            return nil
        }
    }

    private(set) var journalBlocked = false

    func forgetJournal(for profile: UUID) {
        try? FileManager.default.removeItem(at: jobURL(profile))
    }

    private func jobURL(_ profile: UUID) -> URL {
        journalFolder.appending(path: "\(profile.uuidString).json")
    }

    private func save(_ value: FirmwareJob) throws {
        let url = jobURL(value.profileID)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtection])
            var folder = url.deletingLastPathComponent()
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        } catch { throw FirmwareIssue(message: "The protected firmware journal could not be saved.") }
    }

    private func saveUpdate(_ value: FirmwareJob, stamp: UUID) {
        do { try save(value) } catch { if generation == stamp { journalBlocked = true } }
        if generation == stamp { job = value }
    }

    private func readable(_ error: Error, fallback: String) -> String {
        if let error = error as? FirmwareIssue { return error.message }
        if let error = error as? OperationError { return error.localizedDescription }
        if let error = error as? ConnectionError { return error.localizedDescription }
        return fallback
    }

    private func nonempty(_ value: String, fallback: String) throws -> String {
        let text = firmwarePlain(value)
        guard !text.isEmpty else { throw FirmwareIssue(message: fallback) }
        return text
    }
}

extension FirmwareModel {
    func follow(_ workspace: Workspace, manual: Bool = false) async {
        guard !submitting, generation == workspace.generation else { return }
        guard var current = job, !current.resolved else {
            if execution == "busy" && !manual { await followExternal(workspace) }
            return
        }
        guard manual || current.phase != .manual else { return }
        let stamp = workspace.generation
        let token = UUID()
        followID = token
        following = true
        defer {
            if followID == token {
                following = false
                followID = nil
            }
        }
        let duration: TimeInterval = current.operation == .upgrade ? 20 * 60 : current.mayReboot ? 8 * 60 : 3 * 60
        let deadline = manual ? Date().addingTimeInterval(25) : current.started.addingTimeInterval(duration)
        repeat {
            guard generation == stamp, followID == token, !Task.isCancelled else { return }
            do {
                let status = try await read(workspace, "upgradestatus")
                let state = try await read(workspace, "running")["status"].text
                guard followID == token, !Task.isCancelled else { return }
                guard ["ready", "busy"].contains(state) else {
                    throw FirmwareIssue(message: "Unknown firmware execution state.")
                }
                execution = state
                let log = status["log"].text
                let relevant = current.recognizes(log)
                if relevant {
                    current.observedMarker = true
                    activity = firmwarePlain(log)
                } else if state == "busy" {
                    activity = "Appliance activity is visible. Its global log could belong to another administrator."
                }
                current.lastContact = Date()
                if relevant && status["status"].text == "reboot" && !current.observedReboot {
                    current.observedReboot = true
                    current.phase = .rebootReported
                } else if state == "busy" {
                    current.phase = current.observedReboot ? .rebootReported : .running
                } else if Date().timeIntervalSince(current.started) >= 3 {
                    current.phase = .identityCheck
                    saveUpdate(current, stamp: stamp)
                    try await verify(
                        &current, workspace, stamp: stamp, token: token, status: status, relevant: relevant)
                }
            } catch {
                if Task.isCancelled || generation != stamp || followID != token { return }
                if let connection = error as? ConnectionError,
                    [.identityChanged, .certificateName, .untrustedCertificate, .expiredCertificate].contains(
                        connection)
                {
                    current.phase = .manual
                    current.findings = [
                        "The secure appliance identity could not be reverified. Check the profile and certificate at the independent console."
                    ]
                    execution = ""
                    saveUpdate(current, stamp: stamp)
                    return
                }
                current.phase = .unreachable
                current.sawOutage = true
                current.findings = [
                    "Management verification is unavailable. Check the VPN or independent console before taking action."
                ]
                execution = ""
            }
            guard followID == token, !Task.isCancelled else { return }
            saveUpdate(current, stamp: stamp)
            if current.resolved || current.phase == .manual { return }
            if Date() >= deadline { break }
            try? await Task.sleep(for: current.observedReboot || current.sawOutage ? .seconds(5) : .seconds(2))
        } while !Task.isCancelled
        guard generation == stamp, followID == token, !Task.isCancelled else { return }
        current.phase = .manual
        current.findings =
            [
                "The observation window ended before the outcome could be verified. Check the appliance at its independent console, then recheck here."
            ] + current.findings.filter { !$0.hasPrefix("The observation window") }
        saveUpdate(current, stamp: stamp)
    }

    private func followExternal(_ workspace: Workspace) async {
        let deadline = Date().addingTimeInterval(120)
        let stamp = workspace.generation
        while !Task.isCancelled, generation == stamp, !submitting, job?.resolved != false, Date() < deadline {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, generation == stamp, job?.resolved != false else { return }
            do {
                let state = try await read(workspace, "running")["status"].text
                guard generation == stamp else { return }
                if state == "ready" {
                    await refresh(workspace)
                    return
                }
                if state == "busy" {
                    externalActivity = firmwarePlain(try await read(workspace, "upgradestatus")["log"].text)
                } else {
                    return
                }
            } catch {
                if !Task.isCancelled, generation == stamp { await refresh(workspace) }
                return
            }
        }
    }

    func recordManualReview(_ workspace: Workspace) {
        guard workspace.canWrite, var job, job.phase == .manual, execution == "ready",
            generation == workspace.generation,
            safety?.node == job.baseline.node, safety?.architecture == job.baseline.architecture
        else { return }
        job.phase = .review
        job.findings.append(
            "The operator took over verification at the independent console. Automatic outcome remains unknown.")
        saveUpdate(job, stamp: workspace.generation)
    }

    private func verify(
        _ value: inout FirmwareJob, _ workspace: Workspace, stamp: UUID, token: UUID, status updateStatus: JSON,
        relevant: Bool
    ) async throws {
        let currentStatus = try await read(workspace, "status")
        let currentInfo = try await read(workspace, "info")
        guard currentInfo["package"] != .null else {
            throw FirmwareIssue(message: "The returning appliance inventory is unavailable.")
        }
        let now = try await capture(workspace, info: currentInfo)
        guard followID == token, !Task.isCancelled else { return }
        guard now.node == value.baseline.node, now.architecture == value.baseline.architecture else {
            value.phase = .manual
            value.findings = [
                "The returning appliance identity differs from the reviewed node. Verify the appliance independently."
            ]
            return
        }
        status = currentStatus
        info = currentInfo
        safety = now
        let done = relevant && updateStatus["status"].text == "done"
        let rawLog = updateStatus["log"].text
        let looksFailed =
            rawLog.range(of: #"(?im)\baborted\b|^pkg:|^error:|\bfailed to\b"#, options: .regularExpression) != nil
        let bootChanged = !now.boot.isEmpty && !value.baseline.boot.isEmpty && now.boot != value.baseline.boot
        value.findings = []
        switch value.operation {
        case .check:
            let lastCheck = firmwareLastCheck(status: currentStatus, info: currentInfo)
            guard !lastCheck.isEmpty, lastCheck != value.priorCheck, done || value.observedMarker || value.uuid != nil
            else { return }
            if currentStatus["status"].text == "error" {
                value.phase = .review
                value.findings = [firmwarePlain(currentStatus["status_msg"].text)]
            } else {
                value.phase = .verified
                value.findings = ["A fresh cached check is available."]
            }
        case .update, .upgrade:
            guard let offer = value.offer else { return }
            if done && looksFailed && !bootChanged {
                value.phase = .review
                value.findings = ["The firmware log reports an error. Installed build: \(now.build)."]
                return
            }
            guard !value.mayReboot || bootChanged else { return }
            if let target = offer.target {
                guard now.build == target || offer.kind == .upgrade && now.build == "\(target).0" else {
                    if done || bootChanged {
                        value.findings = ["Installed build \(now.build). Reviewed target \(target) remains unverified."]
                    }
                    return
                }
                guard now.edition == (offer.targetProduct.isEmpty ? value.baseline.edition : offer.targetProduct) else {
                    value.phase = .manual
                    value.findings = ["The returning firmware edition differs from the reviewed edition."]
                    return
                }
                value.phase = .versionVerified
                value.versionWasVerified = true
                saveUpdate(value, stamp: stamp)
            } else {
                guard done else { return }
            }
            let verification = firmwarePostchecks(before: value.baseline, after: now, offer: offer, packages: packages)
            let compatible =
                offer.kind == .upgrade && !value.baseline.extensions.isEmpty
                ? [
                    "Plugin compatibility requires review against the new release even when the package inventory is intact."
                ] : []
            let failed = looksFailed && done ? ["Review the firmware log for reported errors."] : []
            value.findings = verification + compatible + failed
            value.phase = value.findings.isEmpty ? .verified : .review
            if value.findings.isEmpty {
                value.findings = [
                    "Installed build: \(now.build). Package, daemon, gateway and HA observations match the review."
                ]
            }
        case .reboot:
            guard bootChanged else { return }
            value.findings = firmwarePostchecks(before: value.baseline, after: now, offer: nil, packages: packages)
            value.phase = value.findings.isEmpty ? .verified : .review
            if value.findings.isEmpty {
                value.findings = ["The node has a new boot time and its baseline service observations returned."]
            }
        case .poweroff:
            if value.sawOutage {
                value.findings = ["Management became unreachable. Confirm power state at the console."]
            }
        case .install, .remove, .lock, .unlock, .reinstall:
            guard let name = value.package else { return }
            let package = packages.first { $0.id == name }
            switch value.operation {
            case .install where package?.installed == true && package?.version == value.expectedPackageVersion:
                value.phase = .verified
                value.findings = [
                    "\(name) is installed at the reviewed version. Open its configuration to verify service behavior."
                ]
            case .remove where package?.installed != true && (done || value.observedMarker):
                value.phase = .verified
                value.findings = ["\(name) is absent from the installed inventory."]
            case .lock where package?.locked == true, .unlock where package?.locked == false:
                value.phase = .verified
                value.findings = ["The refreshed inventory confirms the requested lock state."]
            case .reinstall where (done || value.observedReboot && bootChanged) && package?.installed == true:
                value.phase = .review
                value.findings = [
                    "The appliance reports activity and the package is installed. Review the log and its service before treating the reinstall as complete."
                ]
            default:
                if done {
                    value.phase = .review
                    value.findings = [
                        "The package inventory did not verify the requested outcome. Review the operation log."
                    ]
                }
            }
        case .syncPlugins, .resyncPlugins:
            guard done else { return }
            let configured = Set(now.expectedPlugins)
            let installed = Set(now.extensions)
            let verified =
                value.operation == .syncPlugins
                ? Set(value.baseline.expectedPlugins).isSubset(of: installed) : configured == installed
            value.phase = verified ? .verified : .review
            value.findings = [
                verified
                    ? "The refreshed inventory confirms the requested reconciliation."
                    : "Some plugin registration differences remain. Review the refreshed inventory."
            ]
        case .connection, .health, .audit, .cleanup:
            guard done else { return }
            let report = firmwarePlain(rawLog)
            if value.operation.auditJob { audits[value.operation] = report }
            value.phase = .review
            value.findings = ["The appliance produced a report. Review its findings before continuing."]
        }
    }
}

func firmwarePostchecks(
    before: FirmwareSafety, after: FirmwareSafety, offer: FirmwareOffer?, packages: [FirmwarePackage]
) -> [String] {
    var findings: [String] = []
    let changes = offer?.changes ?? []
    let installed = Dictionary(
        packages.filter(\.installed).map { ($0.id, $0.version) }, uniquingKeysWith: { _, new in new })
    for change in changes where change.action != "Upgrade set" {
        if change.removed ? installed[change.name] != nil : change.new.isEmpty || installed[change.name] != change.new {
            findings.append("Package result unverified · \(change.name)")
        }
    }
    let intendedRemovals = Set(changes.filter(\.removed).map(\.name))
    for name in before.extensions where !after.extensions.contains(name) && !intendedRemovals.contains(name) {
        findings.append("Previously installed extension is missing · \(name)")
    }
    if let left = before.services, let right = after.services {
        for name in left.keys.sorted() where left[name] == "running" && right[name] != "running" {
            findings.append("Previously running service unavailable · \(name)")
        }
    } else {
        findings.append("Daemon comparison unavailable. Verify DNS, DHCP and tunnel services independently.")
    }
    if let left = before.gateways, let right = after.gateways {
        for name in left.keys.sorted() where left[name] != "none" && right[name] != "online" {
            findings.append("Monitored WAN needs attention · \(name)")
        }
    } else {
        findings.append("Monitored WAN state unavailable.")
    }
    if let left = before.roles, let right = after.roles {
        if left != right || right.values.contains("INIT") {
            findings.append("CARP roles changed or are initializing. Verify the HA peer.")
        }
    } else {
        findings.append("CARP role comparison unavailable.")
    }
    for (label, value) in (before.probes ?? [:]).sorted(by: { $0.key < $1.key }) {
        let current = after.probes?[label] ?? -1
        if value < 0 || current < 0 {
            findings.append("Runtime evidence unavailable · \(label)")
        } else if current < value {
            findings.append("Runtime evidence below baseline · \(label) (\(current) of \(value))")
        }
    }
    if before.build == "" || after.build == "" { findings.append("Build unavailable.") }
    return findings
}

extension FirmwareModel {
    func saveSettings(_ workspace: Workspace, reviewedGeneration: UUID, original: JSON, values: JSON) async throws {
        guard reviewedGeneration == workspace.generation, generation == reviewedGeneration else {
            throw OperationError.changed
        }
        guard idle, workspace.canWrite else {
            throw FirmwareIssue(message: "Firmware changes are unavailable while its state is unknown or busy.")
        }
        let response = try await workspace.mutate(
            "core/firmware/set", body: ["firmware": values], title: "Change firmware settings"
        ) {
            guard try await self.read(workspace, "running")["status"].text == "ready" else { throw OperationError.busy }
            let remote = try await self.read(workspace, "get")["firmware"]
            guard original.fields.allSatisfy({ remote[$0.key] == $0.value }) else { throw OperationError.changed }
        }
        guard response["status"].text == "ok" else {
            throw FirmwareIssue(message: "The firewall rejected the firmware settings. Review the selected values.")
        }
        let observed = try await read(workspace, "get")["firmware"]
        let publicValues = values.fields.filter { $0.key != "subscription" }
        guard publicValues.allSatisfy({ observed[$0.key].text == $0.value.text }) else {
            throw FirmwareIssue(
                message: "The response acknowledged the settings, but the refreshed configuration differs.")
        }
        await refresh(workspace)
    }
}
