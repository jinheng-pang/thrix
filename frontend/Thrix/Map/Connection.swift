import Network

/// Whether the phone is online, from Apple's network monitor. Tests stand in for it.
struct Connection: Sendable {
    /// True each time the phone comes online, false each time it goes offline. The first
    /// says how it is now.
    let updates: @Sendable () -> AsyncStream<Bool>
}

extension Connection {
    /// The phone's own connection.
    static var live: Connection {
        Connection {
            AsyncStream { online in
                let monitor = NWPathMonitor()
                monitor.pathUpdateHandler = { online.yield($0.status == .satisfied) }
                online.onTermination = { _ in monitor.cancel() }
                monitor.start(queue: DispatchQueue(label: "Connection"))
            }
        }
    }
}
