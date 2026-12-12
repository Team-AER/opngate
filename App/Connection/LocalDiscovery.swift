import Darwin
import Foundation
import Network
import Observation
import dnssd

struct LocalService: Identifiable, Sendable {
    let name: String
    let type: String
    let domain: String
    let interfaceName: String?
    let interfaceIndex: UInt32

    var id: String { "\(name)\u{0}\(type)\u{0}\(domain)\u{0}\(interfaceIndex)" }

    init?(_ result: NWBrowser.Result) {
        guard case .service(let name, let type, let domain, let interface) = result.endpoint else { return nil }
        self.name = name
        self.type = type
        self.domain = domain
        self.interfaceName = interface?.name
        self.interfaceIndex = UInt32(exactly: interface?.index ?? 0) ?? 0
    }
}

@MainActor @Observable
final class LocalDiscovery {
    private(set) var services: [LocalService] = []
    private(set) var message: String?
    private(set) var permissionDenied = false
    private(set) var browsing = false
    private(set) var resolving = false
    private(set) var selection: HTTPSOrigin?

    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var resolver: DNSServiceRef?
    @ObservationIgnored private var browseTimeout: Task<Void, Never>?
    @ObservationIgnored private var resolveTimeout: Task<Void, Never>?
    @ObservationIgnored private var runID = UUID()

    isolated deinit { stop() }

    func start() {
        stop()
        services = []
        selection = nil
        message = nil
        permissionDenied = false
        browsing = true
        let id = runID
        let browser = NWBrowser(for: .bonjour(type: "_https._tcp", domain: "local."), using: .tcp)
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, self.runID == id else { return }
                switch state {
                case .waiting(let error), .failed(let error):
                    if case .dns(let code) = error, code == kDNSServiceErr_PolicyDenied {
                        self.permissionDenied = true
                        self.message =
                            "Local Network access is unavailable. Allow access in Settings or enter a host manually."
                    } else {
                        self.message =
                            "Discovery is temporarily unavailable. Check your network or enter a host manually."
                    }
                case .ready:
                    self.permissionDenied = false
                    self.message = nil
                default: break
                }
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                guard let self, self.runID == id else { return }
                self.services = Array(
                    results.compactMap(LocalService.init).sorted {
                        $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    }.prefix(30))
            }
        }
        self.browser = browser
        browser.start(queue: .main)
        browseTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            guard let self, self.runID == id else { return }
            self.browser?.cancel()
            self.browser = nil
            self.browsing = false
            if self.services.isEmpty, self.message == nil {
                self.message = "No HTTPS services were advertised. You can enter the firewall address manually."
            }
        }
    }

    func resolve(_ service: LocalService) {
        stopResolving()
        selection = nil
        resolving = true
        message = nil
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = DNSServiceResolve(
            &resolver, 0, service.interfaceIndex, service.name, service.type, service.domain,
            { _, _, _, error, _, target, port, _, _, context in
                guard let context else { return }
                let host = target.map { String(cString: $0) }
                let hostPort = UInt16(bigEndian: port)
                MainActor.assumeIsolated {
                    let discovery = Unmanaged<LocalDiscovery>.fromOpaque(context).takeUnretainedValue()
                    discovery.resolved(error: error, host: host, port: hostPort)
                }
            }, context)
        guard status == kDNSServiceErr_NoError, let resolver,
            DNSServiceSetDispatchQueue(resolver, .main) == kDNSServiceErr_NoError
        else {
            resolved(error: status, host: nil, port: 0)
            return
        }
        resolveTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            self?.resolved(error: DNSServiceErrorType(kDNSServiceErr_Timeout), host: nil, port: 0)
        }
    }

    func stop() {
        runID = UUID()
        browseTimeout?.cancel()
        browseTimeout = nil
        browser?.cancel()
        browser = nil
        browsing = false
        stopResolving()
    }

    private func stopResolving() {
        resolveTimeout?.cancel()
        resolveTimeout = nil
        if let resolver { DNSServiceRefDeallocate(resolver) }
        resolver = nil
        resolving = false
    }

    private func resolved(error: DNSServiceErrorType, host: String?, port: UInt16) {
        stopResolving()
        guard error == kDNSServiceErr_NoError, let host,
            let origin = try? HTTPSOrigin("\(host):\(port)")
        else {
            if error == kDNSServiceErr_PolicyDenied { permissionDenied = true }
            message =
                permissionDenied
                ? "Local Network access is unavailable. Check Settings."
                : "The advertised address could not be resolved. Enter the known firewall host manually."
            return
        }
        selection = origin
    }
}
