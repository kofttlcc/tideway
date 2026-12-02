import Foundation

final class NativeToolCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<NativeToolReply, Error>?
    init(_ continuation: CheckedContinuation<NativeToolReply, Error>) { self.continuation = continuation }
    func finish(_ result: Result<NativeToolReply, Error>) {
        let value = lock.withLock { let value = continuation; continuation = nil; return value }
        value?.resume(with: result)
    }
}
