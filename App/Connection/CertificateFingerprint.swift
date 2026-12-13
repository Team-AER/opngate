import CryptoKit
import Foundation
import Network
import Security

/// The exact DER leaf digest used for both inspection and pinned sign-in.
struct CertificateFingerprint: Sendable, Equatable {
    let digest: Data

    init(der: Data) {
        digest = Data(SHA256.hash(data: der))
    }

    init?(trust: SecTrust) {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else {
            return nil
        }
        self.init(der: SecCertificateCopyData(leaf) as Data)
    }

    var formatted: String {
        digest.map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    /// Inspect one TLS handshake. Never authorize the peer or issue an HTTP request.
    static func fetch(from origin: HTTPSOrigin) async throws -> Self {
        try Task.checkCancellation()
        guard let host = origin.url.host()?.trimmingCharacters(in: CharacterSet(charactersIn: "[]")),
            let port = NWEndpoint.Port(rawValue: UInt16(origin.url.port ?? 443))
        else { throw ConnectionError.invalidOrigin }

        let queue = DispatchQueue(label: "app.aer.opngate.certificate")
        let (results, sink) = AsyncThrowingStream<Self, Error>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_resumption_enabled(tls.securityProtocolOptions, false)
        sec_protocol_options_set_verify_block(
            tls.securityProtocolOptions,
            { _, trust, complete in
                defer { complete(false) }
                guard let certificate = Self(trust: sec_trust_copy_ref(trust).takeRetainedValue()) else {
                    sink.finish(throwing: ConnectionError.tls)
                    return
                }
                sink.yield(certificate)
                sink.finish()
            }, queue)

        let connection = NWConnection(host: .init(host), port: port, using: .init(tls: tls))
        connection.stateUpdateHandler = { state in
            switch state {
            case .failed(.tls), .ready: sink.finish(throwing: ConnectionError.tls)
            case .failed: sink.finish(throwing: ConnectionError.network)
            case .cancelled: sink.finish(throwing: CancellationError())
            default: break
            }
        }
        let timeout = DispatchWorkItem { sink.finish(throwing: ConnectionError.timeout) }
        defer {
            timeout.cancel()
            connection.cancel()
        }
        queue.asyncAfter(deadline: .now() + 15, execute: timeout)
        connection.start(queue: queue)
        var iterator = results.makeAsyncIterator()
        let result = try await iterator.next()
        try Task.checkCancellation()
        guard let result else { throw ConnectionError.tls }
        return result
    }
}
