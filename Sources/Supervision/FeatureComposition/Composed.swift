//
//  Composed.swift
//  Supervision
//
//  Created by John Demirci on 4/18/26.
//

import Foundation
import Observation
import ValueObservation

/// A main-actor-isolated feature that derives its state and behavior from parent features.
///
/// Conforming types define how local actions are translated into parent actions and how
/// observable parent state is projected into local state.
@MainActor
public protocol Composed: Sendable {
    /// The observable state exposed by the composed feature.
    associatedtype State: ObservableValue

    /// The actions accepted by the composed feature.
    associatedtype Action: Sendable

    /// The parent features that provide the composed feature's state and behavior.
    associatedtype Parents: ParentFeaturesProtocol

    /// The parent features used by this composition.
    var parents: Parents { get }

    /// Translates a local action into actions for the parent features.
    ///
    /// - Parameter action: The local action to translate.
    /// - Returns: The corresponding actions to send to the parent features.
    func mapAction(_ action: Action) -> Parents.Actions

    /// Creates the composed feature's current state from its parent features.
    ///
    /// - Returns: The state derived from the current parent feature states.
    func mapState() -> State

    /// Applies an already mapped value. Override to copy selected fields into
    /// the existing state while preserving their observation granularity.
    func apply(_ projection: State, to context: borrowing Context<State>)

    /// Updates the projection during initialization and after observed inputs change.
    /// The default passes the mapped value to `apply(_:to:)`. Existing overrides
    /// control the update themselves. Reads made during the update are tracked.
    ///
    /// - Parameter context: A borrowed context providing access to the state being updated.
    func updateState(context: borrowing Context<State>)
}

public extension Composed {
    func apply(_ projection: State, to context: borrowing Context<State>) {
        context.state = projection
    }

    func updateState(context: borrowing Context<State>) {
        apply(context.projectionPointer?.pointee ?? mapState(), to: context)
    }
}

private extension Composed {
    func applyProjection(
        _ projection: State,
        to state: inout State,
        observation: StateObservation? = nil
    ) {
        withUnsafePointer(to: projection) { mapped in
            withUnsafeMutablePointer(to: &state) { pointer in
                updateState(context: Context(
                    statePointer: pointer,
                    observation: observation,
                    projectionPointer: mapped
                ))
            }
        }
    }
}

@MainActor
@dynamicMemberLookup
public final class ComposedFeature<C: Composed>: Observable {
    public typealias State = C.State
    public typealias Action = C.Action

    public let composed: C

    // The live container holds both keys and values weakly.
    private let containerCacheID: ReferenceIdentifier?

    @usableFromInline
    internal var _state: State

    @usableFromInline
    internal let stateObservation = StateObservation()

    private let actionMapper: ((Action) -> C.Parents.Actions)?

    @MainActor
    private final class InitialObservation {
        weak var owner: ComposedFeature?
    }

    #if DEBUG
    /// Creates a preview composition and optionally overrides how its actions
    /// are routed to the parent features.
    public static func preview(
        _ composed: C,
        actionMapper: ((Action) -> C.Parents.Actions)? = nil
    ) -> Self {
        Self(
            composed: composed,
            actionMapper: actionMapper
        )
    }
    #endif

    init(
        composed: C,
        containerCacheID: ReferenceIdentifier? = nil,
        actionMapper: ((Action) -> C.Parents.Actions)? = nil
    ) {
        self.composed = composed
        self.containerCacheID = containerCacheID
        self.actionMapper = actionMapper

        // Install tracking on the very first projection, before self is initialized.
        let initialObservation = InitialObservation()
        self._state = withObservationTracking {
            let projection = composed.mapState()
            var state = projection
            composed.applyProjection(projection, to: &state)
            return state
        } onChange: {
            Task { @MainActor in initialObservation.owner?.refresh() }
        }
        initialObservation.owner = self
    }

    @inlinable
    @inline(__always)
    public var state: State {
        _read {
            stateObservation.access()
            yield _state
        }
    }

    @inlinable
    @inline(__always)
    public subscript<Value>(dynamicMember keyPath: KeyPath<State, Value>) -> Value {
        _read { yield state[keyPath: keyPath] }
    }

    public func send(_ action: Action) {
        composed.parents.send(actionMapper?(action) ?? composed.mapAction(action))
    }
}

private extension ComposedFeature {
    func refresh() {
        withObservationTracking {
            let projection = composed.mapState()
            composed.applyProjection(projection, to: &_state, observation: stateObservation)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.refresh() }
        }
    }
}

extension ComposedFeature: @MainActor Equatable {
    public static func == (lhs: ComposedFeature<C>, rhs: ComposedFeature<C>) -> Bool {
        lhs === rhs
    }
}

extension ComposedFeature: @MainActor Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
}
