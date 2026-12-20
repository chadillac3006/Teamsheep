import Foundation

/**
 A dictionary that keeps the order its keys were first added in (as Kotlin's LinkedHashMap does): putting a key again
 keeps its place. The model's channels and people are listed in the order the server told them, which matters when
 two of them sort the same. The lists are small (hundreds), so taking a key out by searching is fast enough.
 */
public struct OrderedDict<Key: Hashable, Value> {
    public private(set) var keys: [Key] = []
    private var storage: [Key: Value] = [:]

    public init() {}

    public subscript(key: Key) -> Value? {
        get { storage[key] }
        set {
            if let value = newValue {
                if storage.updateValue(value, forKey: key) == nil { keys.append(key) }
            } else if storage.removeValue(forKey: key) != nil {
                if let i = keys.firstIndex(of: key) { keys.remove(at: i) }
            }
        }
    }

    /// The values, in the order their keys were added.
    public var values: [Value] { keys.map { storage[$0]! } }
    public var count: Int { keys.count }
    public var isEmpty: Bool { keys.isEmpty }

    public func containsKey(_ key: Key) -> Bool { storage[key] != nil }

    public mutating func removeAll() {
        keys.removeAll()
        storage.removeAll()
    }
}
