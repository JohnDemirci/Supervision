//
//  CancelInspection.swift
//  Supervision
//
//  Created by John Demirci on 4/10/26.
//

import Foundation

public final class CancelInspection<Action, Environment>: ManagedInspection {
    public let work: Work<Action, Environment>
    public let scope = InspectionScope.cancel
    public let id = AnyHashableSendable(value: UUID())
    weak var worker: TestWorker<Action, Environment>?

    init(work: Work<Action, Environment>, worker: TestWorker<Action, Environment>) {
        self.work = work
        self.worker = worker
    }
}
