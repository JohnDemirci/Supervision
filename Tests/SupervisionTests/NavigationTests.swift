import Foundation
import Supervision
import Testing

@MainActor
struct NavigationTests {
    @Test
    func directNavigationCanReadStateAndReenterBeforeSendReturns() {
        let navigator = CallbackNavigator()
        let feature = makeFeature(navigator: navigator)
        var received: [PeopleIntent] = []
        navigator.handle = { [weak feature] intent in
            received.append(intent)
            #expect(feature?.requests == 1)
            feature?.send(.checkpoint)
        }

        feature.send(.request(.showPerson(42)))
        #expect(received == [.showPerson(42)])
        #expect(feature.checkpoints == 1)
    }

    @Test
    func testerInspectsSaveOutcomesWithoutExecutingNavigation() throws {
        let tester = Tester<PeopleProbe>(initialState: .init())
        let firstSave = try tester.send(.save).assertRun()
        try tester.feedResult(Result<Int, Error>.success(42), inspection: firstSave)
            .assertNavigation(.created(42))

        let secondSave = try tester.send(.save).assertRun()
        try tester.feedResult(Result<Int, Error>.failure(SaveFailed()), inspection: secondSave)
            .assertDone()
        #expect(tester.state.saveFailed)
    }

    @Test
    func testerChecksIntentValuesAndGroupedNavigationChildren() throws {
        let tester = Tester<PeopleProbe>(initialState: .init())
        do {
            try tester.send(.request(.showPerson(7))).assertNavigation(.showPerson(8))
            Issue.record("An assertion for a different person succeeded")
        } catch InspectionFailure.navigationIntentMismatch(_, _) {
            // The payload is part of the asserted intent.
        }

        let ordered = try tester.send(.ordered).assertConcatenate().childInspections
        try #require(ordered.count == 3)
        try ordered[0].assertNavigation(.showPerson(1))
        let checkpoint = try ordered[1].assertRun()
        try tester.feedResult(Result<Void, Error>.success(()), inspection: checkpoint).assertDone()
        try ordered[2].assertNavigation(.showPerson(2))

        let merged = try tester.send(.parallelRequests).assertMerge().childInspections
        try #require(merged.count == 2)
        try merged[1].assertNavigation(.showPerson(2))
        try merged[0].assertNavigation(.showPerson(1))
    }

    @Test
    func groupedNavigationKeepsConcatenationOrderAndDeliversBothMergeChildren() async {
        let (events, signal) = AsyncStream<Delivery>.makeStream()
        defer { signal.finish() }
        let navigator = CallbackNavigator()
        let feature = makeFeature(navigator: navigator)
        navigator.handle = { [weak feature] intent in
            signal.yield(Delivery(intent: intent, checkpoints: feature?.checkpoints ?? -1))
        }

        feature.send(.ordered)
        #expect(feature.checkpoints == 0)
        let ordered = await collect(2, from: events)
        #expect(ordered == [
            Delivery(intent: .showPerson(1), checkpoints: 0),
            Delivery(intent: .showPerson(2), checkpoints: 1),
        ])

        feature.send(.parallelRequests)
        let merged = await collect(2, from: events)
        #expect(Set(merged.map(\.intent)) == [.showPerson(1), .showPerson(2)])
    }

    @Test
    func testerCanInspectNavigationProducedByFlatMap() throws {
        let tester = Tester<PeopleProbe>(initialState: .init())
        let run = try tester.send(.transformed).assertRun()
        try tester.feedResult(Result<Void, Error>.success(()), inspection: run)
            .assertNavigation(.showPerson(7))
    }

    @Test
    func outputTransformsPreserveCommandsAndCanCreateNavigationAtRuntime() async {
        let command = Work<Int, PeopleProbe.Dependency>.navigate(.back)
        let mapped = command.map { String($0) }
        let flattened = mapped.flatMap { _ in Work<Bool, PeopleProbe.Dependency>.done }
        #expect(mapped == .navigate(.back))
        #expect(flattened.named("nav") == .navigate(.back))
        #expect(Set([command, .navigate(.back), .navigate(.close)]).count == 2)

        let (events, signal) = AsyncStream<PeopleIntent>.makeStream()
        defer { signal.finish() }
        let navigator = CallbackNavigator()
        navigator.handle = { signal.yield($0) }
        let feature = makeFeature(navigator: navigator)
        feature.send(.transformed)
        #expect(await collect(1, from: events) == [.showPerson(7)])
    }

    @Test
    func backAndCloseRespectSceneAndSheetStacks() throws {
        let first = Feature<SceneBlueprint>(state: .init())
        let second = Feature<SceneBlueprint>(state: .init())
        let root = makeFeature(navigator: PeopleNavigator(scene: first))
        let otherRoot = makeFeature(navigator: PeopleNavigator(scene: second))
        root.send(.request(.showPerson(1)))
        otherRoot.send(.request(.showPerson(2)))
        root.send(.request(.back))
        #expect(first.navigation.path.isEmpty)
        #expect(second.navigation.path == [.person(2)])

        root.send(.request(.showPerson(1)))
        root.send(.request(.openCreate))
        let origin = try #require(first.navigation.sheet?.id)
        let form = makeFeature(navigator: PeopleNavigator(scene: first, origin: origin))
        form.send(.request(.review))
        #expect(first.navigation.sheet?.path == [.review])
        root.send(.request(.back))
        #expect(first.navigation.path == [.person(1)])
        form.send(.request(.back))
        #expect(first.navigation.sheet == .init(id: origin))
        #expect(first.navigation.path == [.person(1)])
        form.send(.request(.review))
        form.send(.request(.close))
        #expect(first.navigation.sheet == nil)
        #expect(first.navigation.path == [.person(1)])
    }

    @Test
    func onlyTheCurrentPresentationMayCloseAndPushTheCreatedPerson() throws {
        let scene = Feature<SceneBlueprint>(state: .init())
        let root = makeFeature(navigator: PeopleNavigator(scene: scene))
        root.send(.request(.openCreate))
        let oldID = try #require(scene.navigation.sheet?.id)
        let oldForm = makeFeature(navigator: PeopleNavigator(scene: scene, origin: oldID))
        oldForm.send(.request(.close))
        root.send(.request(.openCreate))
        let currentID = try #require(scene.navigation.sheet?.id)
        let currentForm = makeFeature(navigator: PeopleNavigator(scene: scene, origin: currentID))
        let before = scene.transitionCount

        oldForm.send(.saveResponse(.success(5)))
        oldForm.send(.request(.close))
        currentForm.send(.saveResponse(.failure(SaveFailed())))
        #expect(scene.transitionCount == before)
        #expect(scene.navigation.sheet?.id == currentID)
        currentForm.send(.saveResponse(.success(6)))
        #expect(scene.navigation == .init(path: [.person(6)]))
        #expect(scene.transitionCount == before + 1)
        currentForm.send(.saveResponse(.success(6)))
        #expect(scene.transitionCount == before + 1)
    }

    @Test
    func aRetainedFeatureCanOutliveItsScene() {
        weak var released: Feature<SceneBlueprint>?
        let feature: Feature<PeopleProbe>
        do {
            let scene = Feature<SceneBlueprint>(state: .init())
            released = scene
            feature = makeFeature(navigator: PeopleNavigator(scene: scene))
        }
        #expect(released == nil)
        feature.send(.request(.back))
        #expect(feature.requests == 1)
    }

    #if DEBUG
    @Test
    func dependencyFreePreviewReducesActionsAndDiscardsNavigationWork() {
        let preview = Feature<PeopleProbe>.makePreview(state: .init(), previewActionMapper: nil)
        preview.send(.request(.back))
        #expect(preview.requests == 1)

        weak var retainedChild: PreviewWorkChild?
        do {
            let child = PreviewWorkChild()
            retainedChild = child
            preview.send(.previewGroup { child.execute() })
        }
        #expect(preview.requests == 2)
        #expect(retainedChild == nil)
        #expect(preview.checkpoints == 0)
    }
    #endif

    private func makeFeature(navigator: any Navigator<PeopleIntent>) -> Feature<PeopleProbe> {
        Feature(state: .init(), dependency: .init(navigator: navigator))
    }

    private func collect<Value: Sendable>(_ count: Int, from stream: AsyncStream<Value>) async -> [Value] {
        await withTaskGroup(of: [Value].self) { group in
            group.addTask {
                var values: [Value] = []
                for await value in stream {
                    values.append(value)
                    if values.count == count { break }
                }
                return values
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return []
            }
            let result = await group.next() ?? []
            group.cancelAll()
            return result
        }
    }
}

private enum PeopleIntent: Hashable, Sendable {
    case showPerson(Int), openCreate, review, back, close, created(Int)
}

private struct SaveFailed: Error {}

#if DEBUG
private final class PreviewWorkChild: Sendable {
    func execute() {
        Issue.record("The dependency-free preview executed grouped work")
    }
}
#endif

private struct Delivery: Equatable, Sendable {
    let intent: PeopleIntent
    let checkpoints: Int
}

@MainActor
private final class CallbackNavigator: Navigator {
    var handle: (PeopleIntent) -> Void = { _ in }
    func navigate(_ intent: PeopleIntent) { handle(intent) }
}

private struct PeopleProbe: FeatureBlueprint {
    @ObservableValue
    struct State {
        var requests = 0
        var checkpoints = 0
        var saveFailed = false
    }

    struct Dependency: NavigationDependencies {
        let navigator: any Navigator<PeopleIntent>
        var save: @Sendable () async throws -> Int = { throw SaveFailed() }
    }

    enum Action: Sendable {
        case request(PeopleIntent), checkpoint, ordered, parallelRequests, transformed
        case save, saveResponse(Result<Int, Error>)
        #if DEBUG
        case previewGroup(@Sendable () -> Void)
        #endif
    }

    func process(action: Action, context: borrowing Context<State>, featureID: ReferenceIdentifier) -> FeatureWork {
        switch action {
        case .request(let intent):
            context.requests += 1
            return .navigate(intent)
        case .checkpoint:
            context.checkpoints += 1
            return .done
        case .ordered:
            return .concatenate(.navigate(.showPerson(1)), .send(.checkpoint), .navigate(.showPerson(2)))
        case .parallelRequests:
            return .merge(.navigate(.showPerson(1)), .navigate(.showPerson(2)))
        case .transformed:
            return Work<Int, Dependency>.send(7).flatMap { .navigate(.showPerson($0)) }
        case .save:
            return .run { try await $0.save() } map: { .saveResponse($0) }
        case .saveResponse(.success(let person)):
            return .navigate(.created(person))
        case .saveResponse(.failure):
            context.saveFailed = true
            return .done
        #if DEBUG
        case .previewGroup(let child):
            context.requests += 1
            return .concatenate(.navigate(.back), .run { _ in child() } map: { _ in .checkpoint })
        #endif
        }
    }
}

@MainActor
private struct PeopleNavigator: Navigator {
    weak var scene: Feature<SceneBlueprint>?
    let origin: UUID?

    init(scene: Feature<SceneBlueprint>, origin: UUID? = nil) {
        self.scene = scene
        self.origin = origin
    }

    func navigate(_ intent: PeopleIntent) {
        let transition: SceneBlueprint.Transition = switch intent {
        case .showPerson(let id): .push(.person(id))
        case .openCreate: .present
        case .review: .push(.review)
        case .back: .pop
        case .close: .dismiss
        case .created(let id): .finishPresentation(showing: .person(id))
        }
        scene?.send(.init(transition: transition, origin: origin))
    }
}

private struct SceneBlueprint: FeatureBlueprint {
    typealias Dependency = Void

    enum Route: Hashable, Sendable { case person(Int), review }

    struct Sheet: Identifiable, Equatable {
        let id: UUID
        var path: [Route] = []
    }

    struct Navigation: Equatable {
        var path: [Route] = []
        var sheet: Sheet?
    }

    @ObservableValue
    struct State {
        var navigation = Navigation()
        var transitionCount = 0
    }

    enum Transition: Sendable {
        case push(Route), present, pop, dismiss, finishPresentation(showing: Route)
    }

    struct Action: Sendable {
        let transition: Transition
        let origin: UUID?
    }

    func process(action: Action, context: borrowing Context<State>, featureID: ReferenceIdentifier) -> FeatureWork {
        var next = context.navigation
        guard next.sheet?.id == action.origin else { return .done }
        switch (action.origin, action.transition) {
        case (nil, .push(let route)): next.path.append(route)
        case (nil, .present): next.sheet = Sheet(id: UUID())
        case (nil, .pop): _ = next.path.popLast()
        case (.some, .push(let route)): next.sheet?.path.append(route)
        case (.some, .pop): _ = next.sheet?.path.popLast()
        case (.some, .dismiss): next.sheet = nil
        case (.some, .finishPresentation(let route)):
            next.sheet = nil
            next.path.append(route)
        default: return .done
        }
        if next != context.navigation {
            context.navigation = next
            context.transitionCount += 1
        }
        return .done
    }
}
