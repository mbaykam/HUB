import CoreMotion
import SwiftUI

/// Today's steps, counted by the iPhone. They stay on the phone.
@MainActor
final class HubStepsModel: ObservableObject {
    enum State: Equatable { case unavailable, ask, denied, ready(Int) }
    @Published private(set) var state: State
    private let pedometer = CMPedometer()

    init() {
        state = Self.available ? (CMPedometer.authorizationStatus() == .notDetermined ? .ask : .ready(0)) : .unavailable
        #if DEBUG && targetEnvironment(simulator)
        if Self.fixture { state = .ready(6_240) }
        #endif
        load()
    }

    /// Reads today's count. The first call after "Show steps" is what makes
    /// iOS ask for permission.
    func load(asking: Bool = false) {
        guard Self.available, !Self.fixture else { return }
        switch CMPedometer.authorizationStatus() {
        case .denied, .restricted: state = .denied; return
        case .notDetermined where !asking: state = .ask; return
        default: break
        }
        let now = Date()
        pedometer.queryPedometerData(from: Calendar.current.startOfDay(for: now), to: now) { [weak self] data, error in
            let count = data?.numberOfSteps.intValue
            let failed = error != nil
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let count { self.state = .ready(count) }
                else if failed, CMPedometer.authorizationStatus() == .denied { self.state = .denied }
            }
        }
    }

    private static var available: Bool { CMPedometer.isStepCountingAvailable() }
    private static var fixture: Bool {
        #if DEBUG && targetEnvironment(simulator)
        return ProcessInfo.processInfo.arguments.contains("--hub-native-home-fixture")
        #else
        return false
        #endif
    }
}
