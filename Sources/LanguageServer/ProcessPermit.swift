import Foundation

/// Launch and revocation share a lock, including the interval inside Process.run().
public final class ProcessPermit: @unchecked Sendable {
  private let lock = NSLock()
  private var revoked = false
  private var processes = [Process]()
  private let valid: @Sendable () -> Bool

  package init(valid: @escaping @Sendable () -> Bool = { true }) { self.valid = valid }

  package func run(_ process: Process) throws {
    try lock.withLock {
      guard !revoked, valid() else { throw CancellationError() }
      try Task.checkCancellation()
      try process.run()
      processes.removeAll { !$0.isRunning }
      processes.append(process)
    }
  }

  package func revoke() {
    let running = lock.withLock {
      revoked = true
      defer { processes.removeAll() }
      return processes.filter(\.isRunning)
    }
    for process in running {
      process.terminate()
      DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
      }
    }
  }
}
