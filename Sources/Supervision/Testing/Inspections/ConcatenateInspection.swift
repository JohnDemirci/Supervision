//
//  ConcatenateInspection.swift
//  Supervision
//
//  Created by John Demirci on 4/11/26.
//

import Foundation

public final class ConcatenateInspection<Action, Environment>: GroupInspection {
    public let work: Work<Action, Environment>
    public let scope = InspectionScope.concatenate
    public let id = AnyHashableSendable(value: UUID())
    weak var worker: TestWorker<Action, Environment>?

    var remaining: [any ManagedInspection<Action, Environment>] = []

    /// Remaining children in declaration order. Assert the first child before the next.
    public var childInspections: [any Inspection<Action, Environment>] { remaining.map { $0 } }

    init(work: Work<Action, Environment>, worker: TestWorker<Action, Environment>) {
        self.work = work
        self.worker = worker
    }
}
