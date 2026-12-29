import Foundation

/// A value that several threads read and write.
@propertyWrapper
final class Guarded<Value> {
    private let lock = NSLock()
    private var value: Value
    init(wrappedValue: Value) { value = wrappedValue }
    var wrappedValue: Value {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
    /// Changes a part of it, with nobody else's change in between.
    func change(_ how: (inout Value) -> Void) { lock.lock(); how(&value); lock.unlock() }
}
