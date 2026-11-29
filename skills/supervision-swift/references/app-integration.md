# Application Integration

Use this reference for feature ownership, containers, SwiftUI, previews,
compositions, shared projections, and cross-feature messages. The examples target
Supervision v3.3.0.

## Own a live Feature

`Feature` is `@MainActor`, observable, and the source-of-truth owner for a blueprint's
state. A dependency-free feature can be created directly:

```swift
@State private var counter = Feature<CounterFeature>(state: .init())
```

Use `FeatureContainer` when an application needs dependency mapping, reuse by stable
identity, environment injection, or multiple coordinated features:

```swift
struct AppDependencies: Sendable {
    var loadCount: @Sendable () async throws -> Int
}

let container = FeatureContainer(
    dependency: AppDependencies(loadCount: { 42 })
)

let counter = container.feature(
    type: RemoteCounterFeature.self,
    state: .init()
) { dependencies in
    RemoteCounterFeature.Dependency(loadCount: dependencies.loadCount)
}
```

Identity controls reuse:

- `container.feature(type:state:)` looks up a feature by type, including when the
  state conforms to `Identifiable`.
- For multiple instances of one feature type, use the `feature(state:)` overload
  for `Identifiable` state. Its key combines the feature type and the state's ID.
- A request for an identity already alive returns that feature. Its new initial state
  is ignored and its dependency closure is not evaluated.
- Live containers store features weakly. Keep a strong owner for every feature that
  must remain alive.

## Inject a container into SwiftUI

Install a container at an application or scene boundary and recover its dependency
type with `@ContainerEnvironment`:

```swift
RootView()
    .containerManagement(container)

struct RootView: View {
    @ContainerEnvironment<AppDependencies>
    private var container

    var body: some View {
        RemoteCounterView(
            feature: container.feature(
                type: RemoteCounterFeature.self,
                state: .init()
            ) { dependencies in
                .init(loadCount: dependencies.loadCount)
            }
        )
    }
}
```

Missing environment injection is a precondition failure. Put the injection above
every view that reads the container.

## Bind SwiftUI controls

Prefer `binding` when a user edit represents behavior and should travel through an
action:

```swift
TextField(
    "Username",
    text: feature.binding(\.username, send: Action.usernameChanged)
)
```

Use `directBinding` only when bypassing action logic is intentional, such as UI-local
drag progress. Use `isPresent(keyPath:)` for optional presentation state; writing
`false` clears the optional, while writing `true` does not create a value.

Action bindings and direct bindings preserve SwiftUI transaction animations.
Equatable direct bindings skip writes that assign the current value. If dismissing
a sheet should dispatch cleanup, bind the optional selection through
`binding(_:send:)`. The `isPresent` setter clears the selection directly.

## Preserve view-owned initialization

Use `FeatureStateView` when a mounted view transitions from an idle placeholder to one
or more supplied features:

```swift
@State private var counterState: FeatureState<CounterFeature> = .idle
@State private var profileState: FeatureState<ProfileFeature> = .idle

var body: some View {
    FeatureStateView(state: $counterState, $profileState) { counter, profile in
        DashboardView(counter: counter, profile: profile)
    }
    .instantiate(with: counter, profile)
}
```

Bindings and features must be passed in the same order. Once initialized for that
view identity, assigning `.idle` does not reset or replace the attached feature.

## Build previews

Preview factories are available only in `DEBUG` builds:

```swift
let preview = Feature<CounterFeature>.makePreview(
    state: .init(count: 42),
    previewActionMapper: nil
)
```

An action mapper may replace an outgoing action or return `nil` to let the original
action continue. Compositions use `ComposedFeature<MyComposition>.preview(...)`.

## Compose existing features

For public construction, parent routing, observable projections, and cache identity,
see [Feature composition](composition.md).

## Coordinate sibling features

Choose the communication mechanism by what the consumer needs.

| Consumer needs | Suggested mechanism |
| --- | --- |
| The current collection, including changes made while its screen was closed | Observe the shared repository through `Work.subscribe`. |
| A one-time reaction to a successful operation in one flow | Inject a typed output closure in the originating feature's `Dependency`. The parent maps it to the receiving action. |
| Invalidation across independent live features | Inject one `Broadcaster` scoped to the relevant domain. Publish after commit and refetch on subscription or re-entry. |
| A value already owned by a known live feature | Use `Shared(feature:keypath:)` for a read-only projection. |

For example, a create form can own the editable draft, validation, and submission
state. Give its `.run` effect a write capability and give the list a read capability
backed by the same repository. Copy the draft out of `Context` before creating the
effect. A successful commit updates the repository even if the form has closed.
The form's completion output can separately request dismissal.

For a snapshot stream, register each subscriber and seed it with the current
committed value as one serialized operation. Deliver later snapshots in commit
order. A newest-only buffer works for complete snapshots. Give the list subscription
a cancellation ID, cancel it when its owning scope ends, and release the subscriber
on termination. Test a reader joining before a write and one joining after it.

`Composed.mapAction` sees inputs sent to the composition. A parent's async result
returns to that parent's `Feature`. Mapping a Save tap to both create and reload
can start the reload before the commit. In v3.3.0, `FeatureBlueprint.Event` has no
runtime delivery API. For a fetch-only list in one flow, let the parent request a
reload from the create form's success output.

`Broadcaster` delivers to active subscribers and has no replay. When an event
triggers a refetch, register the stream before the initial fetch so it buffers
invalidations that arrive while the fetch is in progress. Each subscription
creates an independent stream. Kinds registered under the same feature ID are
unioned, and every stream under that ID receives matching messages. Repeated
registration can trigger duplicate refreshes. Keep one listener per logical list.
Calling `finish()` terminates all streams on that broadcaster.
