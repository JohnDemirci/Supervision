//
//  Work+Internal.swift
//  Supervision
//
//  Created by John Demirci on 1/15/26.
//

import Foundation

// MARK: - Test Plan

enum TestOutput<Action, Environment> {
    case action(Action)
    case work(Work<Action, Environment>)
    case none
}

typealias TestPlan<Action, Environment> =
    @Sendable (TestInput) throws(InspectionFailure) -> TestOutput<Action, Environment>

// MARK: - Execution Context

struct ExecutionContext<Action, Dependency>: Hashable, Sendable {
    let id: UUID
    let execution: @Sendable (
        Dependency,
        @escaping @Sendable (Action) async -> Void
    ) async -> Void

    init(
        execution: @Sendable @escaping (
            Dependency,
            @Sendable @escaping (Action) async -> Void
        ) async -> Void
    ) {
        self.id = UUID()
        self.execution = execution
    }

    static func == (
        lhs: ExecutionContext<Action, Dependency>,
        rhs: ExecutionContext<Action, Dependency>
    ) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - Work.RunConfiguration Extensions

extension Work.RunConfiguration {
    init<OtherOutput>(_ source: Work<OtherOutput, Environment>.RunConfiguration) {
        self.init(
            name: source.name,
            cancellationID: source.cancellationID,
            cancelInFlight: source.cancelInFlight,
            fireAndForget: source.fireAndForget,
            isSubscription: source.isSubscription,
            debounce: source.debounce,
            throttle: source.throttle,
            priority: source.priority
        )
    }

    func with(
        name: String?? = nil,
        cancellationID: AnyHashableSendable?? = nil,
        cancelInFlight: Bool? = nil,
        fireAndForget: Bool? = nil,
        isSubscription: Bool? = nil,
        debounce: Duration?? = nil,
        throttle: Duration?? = nil,
        priority: TaskPriority?? = nil
    ) -> Self {
        Self(
            name: name ?? self.name,
            cancellationID: cancellationID ?? self.cancellationID,
            cancelInFlight: cancelInFlight ?? self.cancelInFlight,
            fireAndForget: fireAndForget ?? self.fireAndForget,
            isSubscription: isSubscription ?? self.isSubscription,
            debounce: debounce ?? self.debounce,
            throttle: throttle ?? self.throttle,
            priority: priority ?? self.priority
        )
    }
}

enum TestInput {
    case taskResult(Any)
    case streamValue(Any)
}
