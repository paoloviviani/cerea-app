import CereaCore
import CoreLocation
import Observation

/// Where this Mac is, for the user who chose to send it with messages. Nothing is kept.
@MainActor
@Observable
final class LocationReader: NSObject, CLLocationManagerDelegate {
    static let shared = LocationReader()

    enum State: Equatable { case idle, checking, available, denied, unavailable }
    private(set) var state = State.idle

    @ObservationIgnored private var manager: CLLocationManager?
    @ObservationIgnored private var waiting: [CheckedContinuation<DeviceLocation?, Never>] = []
    @ObservationIgnored private var last: (at: Date, place: DeviceLocation)?
    /// Which question is open, so that the time limit of an earlier one doesn't end it.
    @ObservationIgnored private var asked = 0

    /// Asks macOS for the permission when it was never asked. Nil when there is none or no fix.
    func read() async -> DeviceLocation? {
        // A message must not wait long for a fix that was just had.
        if let last, Date().timeIntervalSince(last.at) < 300 { return last.place }
        let manager = self.manager ?? CLLocationManager()
        if self.manager == nil {
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyKilometer
            self.manager = manager
        }
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
            state = .denied
            return nil
        }
        state = .checking
        return await withCheckedContinuation { continuation in
            waiting.append(continuation)
            guard waiting.count == 1 else { return }
            asked += 1
            let mine = asked
            if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
            else { manager.requestLocation() }
            // A permission question left open, or no answer: the message goes without it.
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard let self, asked == mine else { return }
                finish(nil, state: .unavailable)
            }
        }
    }

    private func finish(_ place: DeviceLocation?, state: State) {
        guard !waiting.isEmpty else { return }
        self.state = state
        if let place { last = (Date(), place) }
        let all = waiting
        waiting = []
        for continuation in all { continuation.resume(returning: place) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            switch status {
            case .notDetermined: break
            case .denied, .restricted: self.finish(nil, state: .denied)
            default: if !self.waiting.isEmpty { self.manager?.requestLocation() }
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let fix = locations.last else { return }
        let place = DeviceLocation(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
                                   accuracy: fix.horizontalAccuracy)
        Task { @MainActor in self.finish(place, state: .available) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        Task { @MainActor in self.finish(nil, state: .unavailable) }
    }
}
