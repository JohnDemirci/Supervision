//
//  RunInspection.swift
//  Supervision
//
//  Created by John Demirci on 4/10/26.
//

import Foundation

public final class RunInspection<Action, Environment>: ManagedInspection {
    public let work: Work<Action, Environment>
    public let scope = InspectionScope.run
    public let id: AnyHashableSendable
    public var config: InspectedWork.RunConfiguration
    public var debounce: Duration? { config.debounce }
    public var throttle: Duration? { config.throttle }
    public var cancelInFlight: Bool { config.cancelInFlight }
    public var isSubscription: Bool { config.isSubscription }

    let run: InspectedWork.Run
    weak var worker: TestWorker<Action, Environment>?

    init(work: InspectedWork, run: InspectedWork.Run, worker: TestWorker<Action, Environment>) {
        self.work = work
        self.run = run
        self.config = run.configuration
        self.id = run.configuration.cancellationID ?? AnyHashableSendable(value: UUID())
        self.worker = worker
    }
}
