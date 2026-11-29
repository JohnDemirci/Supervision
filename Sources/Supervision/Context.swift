//
//  Context.swift
//  Supervision
//
//  Created by John on 11/29/25.
//

import ValueObservation

/// An observation source that survives replacement of the value state's registrar.
@usableFromInline
internal struct StateObservation: Observable {
    private let registrar = ObservationRegistrar()

    @usableFromInline
    func access() {
        registrar.access(self, keyPath: \.self)
    }

    @usableFromInline
    func willSet() {
        registrar.willSet(self, keyPath: \.self)
    }

    @usableFromInline
    func didSet() {
        registrar.didSet(self, keyPath: \.self)
    }
}

/// A non-copyable non-escapable value type that encapsulates the current state of a feature,
/// enabling controlled reads and mutations.
///
/// ```swift
/// func process(
///     action: Action,
///     context: borrowing Context<State>,
///     featureID: ReferenceIdentifier
/// ) -> FeatureWork
/// ```
/// You do not typically create a `Context`; it is provided by ``Feature`` when `process` is called.
@dynamicMemberLookup
public struct Context<State>: ~Copyable, ~Escapable {
    @usableFromInline
    internal let statePointer: UnsafeMutablePointer<State>

    @usableFromInline
    internal let observation: StateObservation?
    // Only composition updates borrow a mapped value. Keep ordinary action
    // contexts independent of the size of the feature's state.
    internal let projectionPointer: UnsafePointer<State>?

    @_lifetime(borrow statePointer, borrow projectionPointer)
    internal init(
        statePointer: UnsafeMutablePointer<State>,
        observation: StateObservation? = nil,
        projectionPointer: UnsafePointer<State>? = nil
    ) {
        self.statePointer = statePointer
        self.observation = observation
        self.projectionPointer = projectionPointer
    }

    @inlinable
    @inline(__always)
    public subscript<Value>(dynamicMember keyPath: WritableKeyPath<State, Value>) -> Value {
        _read {
            yield statePointer.pointee[keyPath: keyPath]
        }
        nonmutating set {
            let root = keyPath == \State.self ? observation : nil
            root?.willSet()
            defer { root?.didSet() }
            statePointer.pointee[keyPath: keyPath] = newValue
        }
        nonmutating _modify {
            if keyPath == \State.self {
                yield &state[keyPath: keyPath]
            } else {
                yield &statePointer.pointee[keyPath: keyPath]
            }
        }
    }

    @inlinable
    @inline(__always)
    public var state: State {
        _read {
            yield statePointer.pointee
        }
        nonmutating set {
            observation?.willSet()
            defer { observation?.didSet() }
            statePointer.pointee = newValue
        }
        nonmutating _modify {
            // A nested write can borrow the whole value. Its field registrar
            // handles that mutation unless inout replaced the registrar itself.
            let previousID = (statePointer.pointee as? any ObservableValue)?._$id
            defer {
                if previousID != (statePointer.pointee as? any ObservableValue)?._$id {
                    observation?.willSet()
                    observation?.didSet()
                }
            }
            yield &statePointer.pointee
        }
    }
}
