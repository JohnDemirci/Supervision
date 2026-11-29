import Supervision
import Testing

struct TestingHarnessTests {
    private typealias Harness = Tester<Probe>
    private typealias TaskWork = Probe.FeatureWork

    @Test
    func fireAndForgetCanBeInspectedWithoutRunningItsBody() throws {
        let tester = Harness(initialState: .init())
        let work = TaskWork.fireAndForget { _ in Issue.record("Executed a live dependency") }
        let run = try tester.send(.work(work)).assertRun()
        #expect(run.config.fireAndForget)
        try tester.send(.work(.done)).assertDone()
    }

    @Test
    func fedHandlesBelongToOneTesterAndOneRun() throws {
        let first = Harness(initialState: .init())
        let second = Harness(initialState: .init())
        let run = try first.send(.work(task())).assertRun()

        #expect(throws: InspectionFailure.foreignInspection) {
            try second.feedResult(Result<Int, Error>.success(2), inspection: run).assertDone()
        }
        #expect(throws: InspectionFailure.invalidInput(expected: String(describing: Result<Int, Error>.self))) {
            try first.feedResult(Result<String, Error>.success("two"), inspection: run).assertDone()
        }
        try first.feedResult(Result<Int, Error>.success(2), inspection: run).assertDone()
        #expect(throws: InspectionFailure.inactiveInspection) {
            try first.feedResult(Result<Int, Error>.success(3), inspection: run).assertDone()
        }
        #expect(first.state.values == [2])
        #expect(second.state.values.isEmpty)
    }

    @Test
    func aCancelledDependencyEmitsNoAction() throws {
        let tester = Harness(initialState: .init())
        let run = try tester.send(.work(task())).assertRun()
        try tester.feedResult(Result<Int, Error>.failure(CancellationError()), inspection: run) { state in
            #expect(state.values.isEmpty)
        }.assertDone()
    }

    @Test
    func flatMappedOutputRemainsInItsConcatenationSlot() throws {
        let tester = Harness(initialState: .init())
        let transformed = Work<Int, Void>.run { _ -> Int in 0 } map: { (try? $0.get()) ?? -1 }
        let work = transformed.flatMap { Work<Int, Void>.send($0 * 2) }.map(Probe.Action.append)
        let group = try tester.send(.work(.concatenate(work, .send(.append(3))))).assertConcatenate()
        let children = group.childInspections
        let source = try children[0].assertRun()
        let produced = try tester.feedResult(Result<Int, Error>.success(4), inspection: source).assertRun()
        #expect(throws: InspectionFailure.inactiveInspection) { try children[1].assertRun() }
        try tester.feedResult(Result<Void, Error>.success(()), inspection: produced).assertDone()
        let last = try children[1].assertRun()
        try tester.feedResult(Result<Void, Error>.success(()), inspection: last).assertDone()
        #expect(tester.state.values == [8, 3])
    }

    @Test
    func cancellingAFlatMappedTaskInvalidatesItsProducedWork() throws {
        let tester = Harness(initialState: .init())
        let source = Work<Int, Void>.send(1).flatMap { _ in task() }.cancellable(id: "source")
        let run = try tester.send(.work(source)).assertRun()
        let nested = try tester.feedResult(Result<Void, Error>.success(()), inspection: run).assertRun()
        try tester.send(.work(.cancel("source"))).assertCancel()
        #expect(throws: InspectionFailure.inactiveInspection) {
            try tester.feedResult(Result<Int, Error>.success(2), inspection: nested).assertDone()
        }
        #expect(tester.state.values.isEmpty)
    }

    @Test
    func flatMappedSubscriptionCanProduceMoreWorkAfterEachValue() throws {
        let tester = Harness(initialState: .init())
        let source = Work<Int, Void>.subscribe { _ in AsyncStream<Int> { $0.finish() } } map: {
            (try? $0.get()) ?? 0
        }
        let transformed = source.flatMap { TaskWork.send(.append($0)) }
        let subscription = try tester.send(.work(transformed)).assertRun()
        #expect(subscription.isSubscription)
        for value in [1, 2] {
            let nested = try tester.feedValue(value, inspection: subscription).assertRun()
            try tester.feedResult(Result<Void, Error>.success(()), inspection: nested).assertDone()
        }
        subscription.forget()
        #expect(tester.state.values == [1, 2])
    }

    @Test
    func mappedSubscriptionsAdvanceTheGroupAndRemainFeedable() throws {
        let tester = Harness(initialState: .init())
        let group = try tester.send(.work(.concatenate(stream(), .send(.append(1))))).assertConcatenate()
        let children = group.childInspections
        let subscription = try children[0].assertRun()
        #expect(subscription.isSubscription)
        let next = try children[1].assertRun()
        try tester.feedResult(Result<Void, Error>.success(()), inspection: next).assertDone()
        try tester.feedValue(2, inspection: subscription).assertDone()
        try tester.send(.work(.cancel("stream"))).assertCancel()
        #expect(throws: InspectionFailure.inactiveInspection) {
            try tester.feedValue(3, inspection: subscription).assertDone()
        }
        #expect(tester.state.values == [1, 2])
    }

    @Test
    func theIncomingRunControlsReplacementAndCancellationAllowsRestart() throws {
        let tester = Harness(initialState: .init())
        let first = try tester.send(.work(stream())).assertRun()
        let replacement = try tester.send(.work(stream(replace: true))).assertRun()
        #expect(replacement !== first)
        let retained = try tester.send(.work(stream())).assertRun()
        #expect(retained === replacement)
        #expect(throws: InspectionFailure.inactiveInspection) {
            try tester.feedValue(0, inspection: first).assertDone()
        }
        try tester.send(.work(.cancel("stream"))).assertCancel()
        let restarted = try tester.send(.work(stream())).assertRun()
        #expect(restarted !== replacement)
        try tester.feedValue(5, inspection: restarted).assertDone()
        restarted.forget()
        #expect(tester.state.values == [5])
    }

    @Test(arguments: [true, false])
    func cancellingOneMergeChildPreservesItsSibling(cancelFromGroup: Bool) throws {
        let tester = Harness(initialState: .init())
        var works = [task().cancellable(id: "a"), task().cancellable(id: "b")]
        if cancelFromGroup { works.append(.cancel("a")) }
        let group = try tester.send(.work(.merge(works))).assertMerge()
        let children = group.childInspections
        let cancelled = try children[0].assertRun()
        if cancelFromGroup {
            try children[2].assertCancel()
        } else {
            try tester.send(.work(.cancel("a"))).assertCancel()
        }
        #expect(group.childInspections.count == 1)
        #expect(throws: InspectionFailure.inactiveInspection) {
            try tester.feedResult(Result<Int, Error>.success(0), inspection: cancelled).assertDone()
        }
        let active = try children[1].assertRun()
        try tester.feedResult(Result<Int, Error>.success(8), inspection: active).assertDone()
        #expect(tester.state.values == [8])
    }

    @Test
    func cancellationOnlyTargetsActiveSequenceChildren() throws {
        let tester = Harness(initialState: .init())
        let group = try tester.send(.work(.concatenate(
            task().cancellable(id: "one"), task().cancellable(id: "two")
        ))).assertConcatenate()
        let children = group.childInspections
        try tester.send(.work(.cancel("two"))).assertCancel()
        _ = try children[0].assertRun()
        try tester.send(.work(.cancel("one"))).assertCancel()
        #expect(group.childInspections.isEmpty)
        #expect(throws: InspectionFailure.inactiveInspection) { try children[1].assertRun() }
    }

    @Test
    func independentCompletionsAndForgettingUseTheExactHandle() throws {
        let tester = Harness(initialState: .init())
        let first = tester.send(.work(.done))
        let second = tester.send(.work(.done))
        try first.assertDone()
        #expect(throws: InspectionFailure.inactiveInspection) { try first.assertDone() }
        try second.assertDone()
        tester.send(.work(.done)).forget()
        tester.send(.work(.cancel("unused"))).forget()
        try tester.send(.work(.cancel("unused"))).assertCancel()
        let group = try tester.send(.work(.concatenate(task(), .cancel("later")))).assertConcatenate()
        let children = group.childInspections
        children[1].forget()
        let run = try children[0].assertRun()
        try tester.feedResult(Result<Int, Error>.success(7), inspection: run).assertDone()
        #expect(group.childInspections.isEmpty)
    }

    @Test
    func unfinishedSubscriptionsAreReportedAtTeardown() throws {
        try withKnownIssue("The subscription is intentionally left active") {
            let tester = Harness(initialState: .init())
            _ = try tester.send(.work(stream())).assertRun()
            withExtendedLifetime(tester) {}
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("Unfinished") }
        }
    }

    private func task() -> TaskWork {
        .run { _ -> Int in 0 } map: { .append((try? $0.get()) ?? -1) }
    }

    private func stream(replace: Bool = false) -> TaskWork {
        Work<Int, Void>.subscribe { _ in AsyncStream<Int> { $0.finish() } } map: {
            (try? $0.get()) ?? -1
        }
        .map(Probe.Action.append)
        .cancellable(id: "stream", cancelInFlight: replace)
    }
}

private struct Probe: FeatureBlueprint {
    typealias Dependency = Void

    @ObservableValue struct State {
        var values: [Int] = []
    }

    enum Action: Sendable {
        case work(FeatureWork)
        case append(Int)
    }

    func process(
        action: Action, context: borrowing Context<State>, featureID: ReferenceIdentifier
    ) -> FeatureWork {
        switch action {
        case .work(let work):
            return work
        case .append(let value):
            context.values.append(value)
            return .done
        }
    }
}
