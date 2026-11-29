//
//  FeatureContainerTests.swift
//  Supervision
//
//  Created by John on 4/20/26.
//

import Testing
@testable import Supervision

@MainActor
struct FeatureContainerTests {
    @Test
    func `two counter features are equal to each other`() {
        let container = FeatureContainer(dependency: ())
        
        let counterFeature1 = container.feature(
            type: CounterFeature.self,
            state: CounterFeature.State()
        )
        
        let counterFeature2 = container.feature(
            type: CounterFeature.self,
            state: CounterFeature.State()
        )
        
        #expect(counterFeature1 == counterFeature2)
        #expect(counterFeature2 === counterFeature1)
    }
    
    @Test
    func `container contains the features and compositions together`() async throws {
        let container = FeatureContainer(dependency: ())
        let counterFeature = container.feature(
            type: CounterFeature.self,
            state: CounterFeature.State()
        )
        
        let toggleFeature = container.feature(
            type: ToggleFeature.self,
            state: ToggleFeature.State()
        )
        
        let _: ComposedFeature<DashboardComposition> = container.composedFeature(
            composed: DashboardComposition(
                parents: ParentFeatures(
                    features: counterFeature, toggleFeature,
                    composedBy: DashboardComposition.self
                )
            )
        )
        
        #expect(container.count == 3)
    }

    @Test
    func `testing container returns the injected feature`() {
        let injected = Feature<CounterFeature>(state: .init())
        let container = TestingFeatureContainer<Void>(features: [injected])

        let resolved = container.feature(
            type: CounterFeature.self,
            state: .init(counter: 100)
        )

        #expect(resolved === injected)
        #expect(resolved.state.counter == 0)
    }

    @Test
    func `testing container does not evaluate the dependency closure`() {
        let injected = Feature<TodoFeature>(
            state: .init(todos: ["Preview todo"]),
            dependency: .init(client: TodoClient())
        )
        let container = TestingFeatureContainer<Void>(features: [injected])

        let resolved = container.feature(
            type: TodoFeature.self,
            state: .init()
        ) { _ in
            Issue.record("The testing container evaluated a dependency closure")
            return .init(client: TodoClient())
        }

        #expect(resolved === injected)
        #expect(resolved.state.todos == ["Preview todo"])
    }

    @Test
    func `test factory returns the container abstraction`() {
        let injected = Feature<CounterFeature>(state: .init(counter: 42))
        let container: any ContainerManagement<Void> = TestingFeatureContainer<Void>.test(
            features: [injected]
        )

        let resolved = container.feature(
            type: CounterFeature.self,
            state: .init()
        )

        #expect(resolved === injected)
    }

    @Test(arguments: [false, true])
    func `compositions follow actual types and ordered live parents`(testing: Bool) {
        typealias Pair = ParentFeatures<CounterFeature, CounterFeature>
        typealias First = CacheComposition<Pair, Int>
        typealias Second = CacheComposition<Pair, String>
        let container = containerForCacheTests(testing: testing)
        let a = Feature<CounterFeature>(state: .init())
        let b = Feature<CounterFeature>(state: .init())
        #expect(a.id == b.id)

        let parents = Pair(features: a, b, composedBy: First.self)
        let reversed = Pair(features: b, a, composedBy: First.self)
        let retagged = Pair(features: a, b, composedBy: Second.self)
        let first = container.composedFeature(composed: First(parents: parents))
        let swapped = container.composedFeature(composed: First(parents: reversed))
        let second = container.composedFeature(composed: Second(parents: parents))

        #expect(first !== swapped)
        #expect(first === container.composedFeature(composed: First(parents: retagged)))
        #expect(second === container.composedFeature(composed: Second(parents: retagged)))
        swapped.send((.increment, nil))
        #expect(a.counter == 0)
        #expect(b.counter == 1)
    }

    @Test(arguments: [false, true])
    func `custom parent ids can also be raw feature ids`(testing: Bool) {
        typealias Composition = CacheComposition<CounterParent, Int>
        let counter = Feature<CounterFeature>(state: .init())
        let container = containerForCacheTests(testing: testing, features: [counter])
        let parent = container.feature(type: CounterFeature.self, state: .init())
        let composed = Composition(parents: CounterParent(counter: parent))
        let feature = container.composedFeature(composed: composed)

        #expect(feature === container.composedFeature(composed: composed))
        #expect(parent === container.feature(type: CounterFeature.self, state: .init()))
        feature.send(.increment)
        #expect(parent.counter == 1)
    }

    @Test
    func `live cache releases unowned compositions`() {
        typealias Composition = CacheComposition<ParentFeatures<CounterFeature>, Int>
        let container = FeatureContainer(dependency: ())
        let counter = Feature<CounterFeature>(state: .init())
        let parents = ParentFeatures(features: counter, composedBy: Composition.self)
        weak var released: ComposedFeature<Composition>?
        autoreleasepool {
            let feature = container.composedFeature(composed: Composition(parents: parents))
            released = feature
            #expect(feature === container.composedFeature(composed: Composition(parents: parents)))
        }
        #expect(released == nil)
    }

    private func containerForCacheTests(
        testing: Bool,
        features: [any ContainerFeature] = []
    ) -> any ContainerManagement<Void> {
        if testing {
            return TestingFeatureContainer<Void>(features: features)
        }
        return FeatureContainer(dependency: ())
    }
}

private struct CacheComposition<Parents: ParentFeaturesProtocol, Tag>: Composed
where Parents.Actions: Sendable {
    let parents: Parents

    func mapAction(_ action: Parents.Actions) -> Parents.Actions { action }
    func mapState() -> CounterFeature.State { .init() }
    func updateState(context: borrowing Context<CounterFeature.State>) {}
}

private struct CounterParent: ParentFeaturesProtocol {
    let counter: Feature<CounterFeature>
    var id: ReferenceIdentifier { counter.id }

    func send(_ action: CounterFeature.Action) { counter.send(action) }
}
