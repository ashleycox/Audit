import Darwin
import Foundation

extension VSTWorker {
    static func transfer(_ socket: Int32, data: UnsafeMutableRawBufferPointer, writing: Bool, timeout: Int32?) throws {
        var done = 0
        // Use one deadline for the entire transfer. Short reads, short writes and interrupted poll
        // calls must use the remaining time.
        let deadline = timeout.map { ContinuousClock.now + .milliseconds($0) }
        while done < data.count {
            var wait: Int32 = -1
            if let deadline {
                let duration = ContinuousClock.now.duration(to: deadline).components
                let milliseconds = duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000
                guard milliseconds >= 0 else { throw POSIXError(.ETIMEDOUT) }
                wait = Int32(clamping: milliseconds)
            }
            var item = pollfd(fd: socket, events: Int16(writing ? POLLOUT : POLLIN), revents: 0)
            let ready = poll(&item, 1, wait)
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0, let base = data.baseAddress else { throw POSIXError(.ETIMEDOUT) }
            let pointer = base.advanced(by: done)
            let count = writing ? Darwin.send(socket, pointer, data.count - done, MSG_DONTWAIT) :
                Darwin.recv(socket, pointer, data.count - done, MSG_DONTWAIT)
            if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard count > 0 else { throw POSIXError(.EPIPE) }
            done += count
        }
    }

    static func terminate(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        for _ in 0..<50 {
            if !process.isRunning { return }
            usleep(2_000)
        }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
}
