//
//  SharedTests.swift
//  Supervision
//
//  Created by John on 4/20/26.
//

import Testing
@testable import Supervision

private struct CussFeature: FeatureBlueprint {
    @ObservableValue
    struct State {
        let counter: Shared<CounterFeature, Int>
        
        init(counter: Shared<CounterFeature, Int>) {
            self.counter = counter
        }
    }
    
    typealias Action = Void
    typealias Dependency = Void
    
    func process(
        action: Void,
        context: borrowing Context<State>,
        featureID: ReferenceIdentifier
    ) -> FeatureWork {
        .done
    }
}

@MainActor
struct SharedTests {
    @Test
    func restoringASnapshotThroughABindingNotifiesSharedObservers() async {
        let counter = Feature<CounterFeature>(state: .init())
        let initialState = counter.state
        counter.send(.increment)
        let shared = Shared(feature: counter, keypath: \.counter)

        await confirmation { changed in
            _ = withObservationTracking {
                shared.value
            } onChange: {
                changed()
            }

            counter.directBinding(\.self).wrappedValue = initialState
        }

        #expect(shared.value == 0)
    }

    @Test
    func `shated property projects the value`() async throws {
        let counterFeature = Feature<CounterFeature>.init(
            state: CounterFeature.State(),
            dependency: ()
        )
        
        let cussFeature = Feature<CussFeature>.init(
            state: CussFeature.State(
                counter: Shared(
                    feature: counterFeature,
                    keypath: \.counter
                )
            ),
            dependency: ()
        )
        
        counterFeature.send(.increment)
        
        await Task.megaYield()
        
        #expect(cussFeature.counter.value == 1)
    }
}
