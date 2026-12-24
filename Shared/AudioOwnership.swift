import Foundation

public struct AudioOwnership: Sendable {
    public private(set) var owner: String?
    public private(set) var revision: UInt64 = 0
    private var playbackClient: UUID?
    public init() {}
    public mutating func select(_ value: String?) {
        owner = value
        revision &+= 1
        playbackClient = nil
    }
    public func permits(_ value: String, revision expected: UInt64) -> Bool { owner == value && revision == expected }

    public mutating func claimPlayback(owner value: String, client: UUID?) -> Bool {
        guard owner == value else { return false }
        playbackClient = client
        return true
    }

    public mutating func releasePlayback(owner value: String, client: UUID?) -> Bool {
        guard owner == value, playbackClient == client else { return false }
        playbackClient = nil
        return true
    }
}
