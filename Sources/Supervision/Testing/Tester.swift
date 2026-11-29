//
//  Tester.swift
//  Supervision
//
//  Created by John Demirci on 4/11/26.
//

import Foundation

public final class Tester<Blueprint: FeatureBlueprint> {
    public typealias Action = Blueprint.Action
    public typealias Environment = Blueprint.Dependency
    public typealias State = Blueprint.State

    private let blueprint: Blueprint
    private var _state: State

    public let id: ReferenceIdentifier

    public var state: State {
        _read { yield _state }
    }

    let worker: TestWorker<Action, Environment>

    init(_state: State, id: ReferenceIdentifier) {
        self._state = _state
        self.id = id
        self.worker = .init()
        self.blueprint = .init()
    }
}

extension Tester {
    public func send(
        _ action: Action,
        assertion: ((State) -> Void)? = nil
    ) -> any Inspection<Action, Environment> {
        let work = withUnsafeMutablePointer(to: &_state) { [self] pointer in
            let context = Context<State>(
                statePointer: pointer
            )

            return blueprint.process(
                action: action,
                context: context,
                featureID: id
            )
        }

        assertion?(_state)
        let inspection = worker.register(work)
        return inspection
    }

    @discardableResult
    public func feedResult<V>(
        _ result: Result<V, Error>,
        inspection: RunInspection<Action, Environment>,
        assertion: ((State) -> Void)? = nil
    ) -> any Inspection<Action, Environment> {
        feed(.taskResult(result), to: inspection, assertion: assertion)
    }

    public func feedValue<V>(
        _ value: V,
        inspection: RunInspection<Action, Environment>,
        assertion: ((State) -> Void)? = nil
    ) -> any Inspection<Action, Environment> {
        feed(.streamValue(value), to: inspection, assertion: assertion)
    }

    private func feed(
        _ input: TestInput,
        to run: RunInspection<Action, Environment>,
        assertion: ((State) -> Void)?
    ) -> any Inspection<Action, Environment> {
        do {
            switch try worker.feed(input, to: run) {
            case .action(let action):
                if !run.run.configuration.isSubscription { worker.finish(run) }
                return send(action, assertion: assertion)
            case .work(let work):
                let inspection = worker.register(work, producedBy: run)
                assertion?(_state)
                return inspection
            case .none:
                if !run.run.configuration.isSubscription { worker.finish(run) }
                assertion?(_state)
                return worker.register(.done)
            }
        } catch {
            return worker.failed(error)
        }
    }
}

extension Tester where State: Identifiable {
    public convenience init(initialState: State) {
        self.init(
            _state: initialState,
            id: Feature<Blueprint>.makeID(from: initialState.id)
        )
    }
}

extension Tester {
    public convenience init(initialState: State) {
        self.init(
            _state: initialState,
            id: Feature<Blueprint>.makeID()
        )
    }
}
