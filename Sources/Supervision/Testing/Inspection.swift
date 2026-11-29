//
//  Inspection.swift
//  Supervision
//
//  Created by John Demirci on 4/10/26.
//

import Foundation
import IssueReporting

public protocol Inspection<Action, Environment>: AnyObject, Identifiable {
    typealias InspectedWork = Work<Action, Environment>
    associatedtype Action
    associatedtype Environment

    var work: InspectedWork { get }
    var scope: InspectionScope { get }
    var id: AnyHashableSendable { get }
}

protocol ManagedInspection<Action, Environment>: Inspection {
    var worker: TestWorker<Action, Environment>? { get }
}

protocol GroupInspection<Action, Environment>: ManagedInspection {
    var remaining: [any ManagedInspection<Action, Environment>] { get set }
}

public enum InspectionFailure: Error, Equatable {
    case scopeMismatch
    case castingFailed
    case navigationIntentMismatch(expected: String, actual: String)
    case foreignInspection
    case inactiveInspection
    case invalidInput(expected: String)
}

public enum InspectionScope {
    case done
    case cancel
    case run
    case merge
    case concatenate
    case subscription
    case navigate
    case failed
}

// Feeding is nonthrowing for existing callers. An invalid feed is a pending
// failure until asserted, just like an unverified work expectation.
final class FailedInspection<Action, Environment>: ManagedInspection {
    let work: Work<Action, Environment> = .done
    let scope = InspectionScope.failed
    let id = AnyHashableSendable(value: UUID())
    weak var worker: TestWorker<Action, Environment>?
    let failure: InspectionFailure

    init(_ failure: InspectionFailure, worker: TestWorker<Action, Environment>) {
        self.failure = failure
        self.worker = worker
    }
}

extension Inspection {
    private func checked<T: ManagedInspection>(_ type: T.Type, scope expected: InspectionScope) throws -> T
    where T.Action == Action, T.Environment == Environment {
        if let failed = self as? FailedInspection<Action, Environment> {
            failed.worker?.finish(failed)
            throw failed.failure
        }
        guard scope == expected else { throw InspectionFailure.scopeMismatch }
        guard let inspection = self as? T else { throw InspectionFailure.castingFailed }
        guard inspection.worker?.isActive(inspection) == true else {
            throw InspectionFailure.inactiveInspection
        }
        return inspection
    }

    @discardableResult
    public func assertDone(
        file: StaticString = #file,
        line: UInt = #line
    ) throws -> DoneInspection<Action, Environment> {
        let inspection = try checked(DoneInspection<Action, Environment>.self, scope: .done)
        inspection.complete()
        return inspection
    }

    @discardableResult
    public func assertCancel(
        file: StaticString = #file,
        line: UInt = #line
    ) throws -> CancelInspection<Action, Environment> {
        let inspection = try checked(CancelInspection<Action, Environment>.self, scope: .cancel)
        inspection.worker?.applyCancellation(inspection)
        return inspection
    }

    public func assertRun(
        file: StaticString = #file,
        line: UInt = #line
    ) throws -> RunInspection<Action, Environment> {
        let inspection = try checked(RunInspection<Action, Environment>.self, scope: .run)
        inspection.worker?.acknowledge(inspection)
        return inspection
    }

    public func assertMerge(
        file: StaticString = #file,
        line: UInt = #line
    ) throws -> MergeInspection<Action, Environment> {
        try checked(MergeInspection<Action, Environment>.self, scope: .merge)
    }

    public func assertConcatenate(
        file: StaticString = #file,
        line: UInt = #line
    ) throws -> ConcatenateInspection<Action, Environment> {
        try checked(ConcatenateInspection<Action, Environment>.self, scope: .concatenate)
    }

    public func forget() {
        guard let inspection = self as? any ManagedInspection<Action, Environment> else { return }
        if let failed = self as? FailedInspection<Action, Environment>, failed.worker?.isActive(failed) == true {
            reportIssue(failed.failure)
        }
        inspection.worker?.forget(inspection)
    }
}

extension Inspection where Environment: NavigationDependencies {
    /// Verifies the requested intent without invoking the navigator.
    public func assertNavigation(
        _ expected: Environment.Intent,
        file: StaticString = #file,
        line: UInt = #line
    ) throws {
        let inspection = try checked(NavigationInspection<Action, Environment>.self, scope: .navigate)
        guard case .navigate(let command) = inspection.work.operation else { throw InspectionFailure.scopeMismatch }
        inspection.worker?.finish(inspection)
        guard command.intent == expected else {
            throw InspectionFailure.navigationIntentMismatch(
                expected: String(reflecting: expected),
                actual: String(reflecting: command.intent)
            )
        }
    }
}
