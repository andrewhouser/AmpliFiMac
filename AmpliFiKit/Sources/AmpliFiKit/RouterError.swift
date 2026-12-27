import Foundation

public enum RouterError: Error, Equatable, LocalizedError {
    case unreachable(String)
    case wrongPassword
    case timedOut
    case disconnected
    /// The router understood the request and refused it.
    case refused(code: Int, message: String)
    case protocolViolation(String)

    public var errorDescription: String? {
        switch self {
        case .unreachable(let reason): "Can’t reach the router. \(reason)"
        case .wrongPassword: "The router rejected that password."
        case .timedOut: "The router didn’t answer in time."
        case .disconnected: "The connection to the router closed."
        case .refused(let code, let message): "The router refused the request: \(message) (\(code))"
        case .protocolViolation(let what): "The router sent something unexpected: \(what)."
        }
    }
}
