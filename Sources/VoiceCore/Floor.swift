// Only one of the two apps talks at a time. Whoever starts last has the floor; the other pauses and then carries on.
import Foundation

@MainActor package final class Floor {
    /// Checks use a channel of their own, so they don't interrupt the real apps or each other.
    package static var channel = "local.readout.floor"
    package static var taken: Notification.Name { .init(channel + ".taken") }
    package static var free: Notification.Name { .init(channel + ".free") }
    private let me: String, reader: Reader
    private var held = false   // paused by the other app, not by hand

    /// Handles `reader.talking`; `also` is told the same thing.
    package init(_ name: String, _ reader: Reader, also: @escaping (Bool) -> Void = { _ in }) {
        me = name; self.reader = reader
        reader.talking = { [weak self] on in
            also(on)
            guard let self else { return }
            if on { self.held = false }
            DistributedNotificationCenter.default().postNotificationName(on ? Self.taken : Self.free, object: self.me, userInfo: nil, deliverImmediately: true)
        }
        for name in [Self.taken, Self.free] {
            let taken = name == Self.taken
            DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                let from = n.object as? String
                MainActor.assumeIsolated { self?.hear(taken, from) }
            }
        }
    }

    private func hear(_ taken: Bool, _ from: String?) {
        guard from != me else { return }
        if taken, reader.state == .playing { reader.pause(); held = true }
        if !taken, held { held = false; if reader.state == .paused { reader.resume() } }
    }
}
