//
//  CompositionTests.swift
//  Supervision
//
//  Created by John on 4/20/26.
//

import Testing
@testable import Supervision

@MainActor
struct CompositionTests {
    @Test
    func dashboardRoutesActionsToTheSelectedParents() {
        let counter = Feature<CounterFeature>(state: .init(counter: 4))
        let toggle = Feature<ToggleFeature>(state: .init())
        let dashboard = ComposedFeature(composed: DashboardComposition(
            parents: .init(features: counter, toggle, composedBy: DashboardComposition.self)
        ))

        #expect(dashboard.count == 4)
        dashboard.send(.increment)
        #expect(counter.counter == 5)
        #expect(!toggle.isToggled)

        dashboard.send(.synchronize)
        #expect(counter.counter == 6)
        #expect(toggle.isToggled)
    }

    @Test
    func replacingTheProjectedStateNotifiesPropertyObservers() async {
        let counter = Feature<ReplaceableCounter>(state: .init())
        let dashboard = ComposedFeature(composed: ReplacingProjection(
            parents: .init(features: counter, composedBy: ReplacingProjection.self)
        ))

        for expected in 1...2 {
            let notified = await observeChange(to: { dashboard.counter }) {
                counter.send(.increment)
            }
            #expect(notified)
            #expect(dashboard.counter == expected)
        }
    }

    @Test
    func compositionFollowsTheNewParentStateAfterReplacement() async {
        let counter = Feature<ReplaceableCounter>(state: .init())
        let dashboard = ComposedFeature(composed: ReplacingProjection(
            parents: .init(features: counter, composedBy: ReplacingProjection.self)
        ))

        let replaced = await observeChange(to: { dashboard.state.counter }) {
            counter.send(.replace(10))
        }
        #expect(replaced)
        #expect(dashboard.counter == 10)

        let incremented = await observeChange(to: { dashboard.state.counter }) {
            counter.send(.increment)
        }
        #expect(incremented)
        #expect(dashboard.counter == 11)
    }

    @Test
    func defaultProjectionMapsOncePerChangeAndNotifiesObservers() async {
        let counter = Feature<CounterFeature>(state: .init())
        let projection = CountingProjection(counter: counter)
        let dashboard = ComposedFeature(composed: projection)
        #expect(projection.mappingCount == 1)

        for count in 1...2 {
            let notified = await observeChange(to: { dashboard.counter }) {
                counter.send(.increment)
            }
            #expect(notified)
            #expect(dashboard.counter == count)
            #expect(projection.mappingCount == count + 1)
        }
    }

    @Test
    func changesToDependenciesReadDuringUpdateReachTheProjection() async {
        let counter = Feature<CounterFeature>(state: .init())
        let toggle = Feature<ToggleFeature>(state: .init())
        let dashboard = ComposedFeature(composed: DashboardWithIncrementalUpdate(
            parents: .init(
                features: counter, toggle,
                composedBy: DashboardWithIncrementalUpdate.self
            )
        ))

        let firstToggle = await observeChange(to: { dashboard.isEnabled }) {
            toggle.send(.toggle)
        }
        #expect(firstToggle)
        #expect(dashboard.isEnabled)

        let updated = await observeChange(to: { dashboard.count }) {
            counter.send(.increment)
        }
        #expect(updated)
        #expect(dashboard.count == 1)

        let nextToggle = await observeChange(to: { dashboard.isEnabled }) {
            toggle.send(.toggle)
        }
        #expect(nextToggle)
        #expect(!dashboard.isEnabled)
    }

    @Test
    func updatingOneProjectionFieldPreservesUnrelatedObservers() async {
        let counter = Feature<CounterFeature>(state: .init())
        let toggle = Feature<ToggleFeature>(state: .init())
        let dashboard = ComposedFeature(composed: DashboardWithIncrementalUpdate(
            parents: .init(
                features: counter, toggle,
                composedBy: DashboardWithIncrementalUpdate.self
            )
        ))

        await confirmation("unchanged title notifications", expectedCount: 0) { titleChanged in
            _ = withObservationTracking { dashboard.title } onChange: { titleChanged() }
            let countChanged = await observeChange(to: { dashboard.count }) {
                counter.send(.increment)
            }
            #expect(countChanged)
            #expect(dashboard.count == 1)
        }
    }

    private func observeChange<Value>(
        to read: () -> Value,
        when change: () -> Void
    ) async -> Bool {
        let (signals, signal) = AsyncStream<Void>.makeStream()
        defer { signal.finish() }
        _ = withObservationTracking(read) {
            signal.yield(())
        }
        change()

        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in signals { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return false
            }
            let notified = await group.next() == true
            group.cancelAll()
            return notified
        }
    }
}

private struct ReplaceableCounter: FeatureBlueprint {
    typealias State = CounterFeature.State
    typealias Dependency = Void

    enum Action: Sendable {
        case increment
        case replace(Int)
    }

    func process(
        action: Action,
        context: borrowing Context<State>,
        featureID: ReferenceIdentifier
    ) -> FeatureWork {
        switch action {
        case .increment:
            context.counter += 1
        case .replace(let count):
            context.state = State(counter: count)
        }
        return .done
    }
}

private struct ReplacingProjection: Composed {
    typealias State = CounterFeature.State
    typealias Parents = ParentFeatures<ReplaceableCounter>

    let parents: Parents

    func mapAction(_ action: ReplaceableCounter.Action) -> Parents.Actions {
        action
    }

    func mapState() -> State {
        parents.withFeatures { State(counter: $0.counter) }
    }

    func updateState(context: borrowing Context<State>) {
        context.state = mapState()
    }
}

private final class CountingProjection: Composed {
    typealias State = CounterFeature.State
    typealias Parents = ParentFeatures<CounterFeature>

    let parents: Parents
    private(set) var mappingCount = 0

    init(counter: Feature<CounterFeature>) {
        parents = .init(features: counter, composedBy: CountingProjection.self)
    }

    func mapAction(_ action: CounterFeature.Action) -> Parents.Actions {
        action
    }

    func mapState() -> State {
        mappingCount += 1
        return parents.withFeatures { State(counter: $0.counter) }
    }
}

private struct DashboardWithIncrementalUpdate: Composed {
    @ObservableValue
    struct State {
        var count: Int
        var isEnabled: Bool
        var title = "Dashboard"
    }

    typealias Parents = DashboardComposition.Parents

    let parents: Parents

    func mapAction(_ action: DashboardComposition.Action) -> Parents.Actions {
        DashboardComposition(parents: parents).mapAction(action)
    }

    func mapState() -> State {
        parents.withFeatures { counter, _ in
            State(count: counter.counter, isEnabled: false)
        }
    }

    func apply(_ projection: State, to context: borrowing Context<State>) {
        parents.withFeatures { _, toggle in
            context.state.count = projection.count
            context.isEnabled = toggle.isToggled
        }
    }
}

extension Task where Success == Never, Failure == Never {
    static func megaYield(count: Int = 20) async {
        for _ in 0..<count {
            await Task<Void, Never>.detached(priority: .background) { await Task.yield() }.value
        }
    }
}
