import Foundation

/// Most-recently-used list of paths, newest first, without duplicates.
public struct RecentList: Codable, Equatable, Sendable {
    public var max: Int
    public var items: [String]

    public init(max: Int) {
        self.max = max
        self.items = []
    }

    public mutating func push(_ path: String) {
        items.removeAll { $0 == path }
        items.insert(path, at: 0)
        if items.count > max { items.removeLast(items.count - max) }
    }

    public mutating func remove(_ path: String) { items.removeAll { $0 == path } }
    public mutating func clear() { items.removeAll() }
}
