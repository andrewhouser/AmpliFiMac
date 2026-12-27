import Foundation
import Network

public enum Frame: Sendable, Equatable {
    case text([UInt8])
    case binary([UInt8])
}

/// A message channel to the router, replaceable in tests.
public protocol Transport: Sendable {
    func open() async throws
    /// Queues a frame. Failures surface from `receive`.
    func send(_ frame: Frame)
    func receive() async throws -> Frame
    func close()
}

/// The WebSocket the AmpliFi phone app uses.
///
/// AmpliFi units have self-signed certificates, so the certificate is not
/// checked here. What authenticates the router is the SRP login inside: only a
/// router that knows the password can complete it, and everything after it is
/// encrypted with the key it produces.
public final class WebSocketTransport: Transport {
    public static let port = 9016
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "AmpliFi.WebSocket")

    public init?(host: String) {
        guard let url = URL(string: "wss://\(host):\(Self.port)/"), url.host() == host else { return nil }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, done in done(true) }, queue)
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 8
        let parameters = NWParameters(tls: tls, tcp: tcp)
        let socket = NWProtocolWebSocket.Options()
        socket.autoReplyPing = true
        socket.maximumMessageSize = 16 << 20
        socket.setSubprotocols(["uh-ws-proto"])
        parameters.defaultProtocolStack.applicationProtocols.insert(socket, at: 0)
        connection = NWConnection(to: .url(url), using: parameters)
    }

    public func open() async throws {
        let connection = connection
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                // The handler only runs on `queue`, so this flag needs no lock.
                nonisolated(unsafe) var finished = false
                connection.stateUpdateHandler = { state in
                    guard !finished else { return }
                    switch state {
                    case .ready:
                        finished = true
                        done.resume()
                    case .failed(let error), .waiting(let error):
                        finished = true
                        connection.cancel()
                        done.resume(throwing: RouterError.unreachable(error.localizedDescription))
                    case .cancelled:
                        finished = true
                        done.resume(throwing: CancellationError())
                    default: break
                    }
                }
                connection.start(queue: queue)
            }
        } onCancel: {
            connection.cancel()
        }
    }

    public func send(_ frame: Frame) {
        let (opcode, bytes): (NWProtocolWebSocket.Opcode, [UInt8]) = switch frame {
        case .text(let b): (.text, b)
        case .binary(let b): (.binary, b)
        }
        let context = NWConnection.ContentContext(
            identifier: "message", metadata: [NWProtocolWebSocket.Metadata(opcode: opcode)])
        connection.send(content: Data(bytes), contentContext: context, completion: .idempotent)
    }

    public func receive() async throws -> Frame {
        while true {
            let (data, opcode) = try await withCheckedThrowingContinuation {
                (done: CheckedContinuation<(Data, NWProtocolWebSocket.Opcode?), Error>) in
                connection.receiveMessage { data, context, _, error in
                    let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition)
                        as? NWProtocolWebSocket.Metadata
                    if error != nil || metadata == nil {
                        done.resume(throwing: RouterError.disconnected)
                    } else {
                        done.resume(returning: (data ?? Data(), metadata?.opcode))
                    }
                }
            }
            switch opcode {
            case .text: return .text(Array(data))
            case .binary: return .binary(Array(data))
            case .close: throw RouterError.disconnected
            default: continue
            }
        }
    }

    public func close() { connection.cancel() }
}
