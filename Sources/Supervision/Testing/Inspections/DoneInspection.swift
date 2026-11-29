//
//  DoneInspection.swift
//  Supervision
//
//  Created by John Demirci on 4/10/26.
//

import Foundation

public final class DoneInspection<Action, Environment>: ManagedInspection {
    public let work: Work<Action, Environment>
    public let scope = InspectionScope.done
    public let id = AnyHashableSendable(value: UUID())
    weak var worker: TestWorker<Action, Environment>?

    init(work: Work<Action, Environment>, worker: TestWorker<Action, Environment>) {
        self.work = work
        self.worker = worker
    }

    public func complete() {
        worker?.finish(self)
    }
}
