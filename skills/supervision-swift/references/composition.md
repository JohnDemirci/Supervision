# Feature composition

The projection and cache rules below describe the current repository implementation.
For a project resolved to v3.3.0, apply the compatibility guidance at the end.

Use `Composed` for a screen that presents a derived view of existing live features
and translates screen actions into parent actions. Use a `FeatureBlueprint` for
authoritative workflow state, dependencies, or its own `Work`. The standard
`ParentFeatures` pack holds `Feature<B>` values. For two dashboards that share
a counter, both compositions can use the same live counter as a parent. A custom
`ParentFeaturesProtocol` is an extension point when the stock pack cannot represent
the intended routing.

## Define the projection and routing

Here the dashboard can increment the counter, toggle the switch, or do both.

```swift
struct DashboardComposition: Composed {
    typealias Parents = ParentFeatures<CounterFeature, ToggleFeature>

    @ObservableValue
    struct State {
        var count: Int
        var isEnabled: Bool
    }

    enum Action: Sendable {
        case increment
        case toggle
        case synchronize
    }

    let parents: Parents

    func mapAction(_ action: Action) -> Parents.Actions {
        switch action {
        case .increment: (.increment, nil)
        case .toggle: (nil, .toggle)
        case .synchronize: (.increment, .toggle)
        }
    }

    func mapState() -> State {
        parents.withFeatures { counter, toggle in
            State(count: counter.count, isEnabled: toggle.isEnabled)
        }
    }
}
```

Create the parent pack with features in the same order as its parameter pack and
tag it with the concrete composition type. Resolve it through the public container factory.

```swift
let parents = ParentFeatures(
    features: counter, toggle,
    composedBy: DashboardComposition.self
)

let dashboard = container.composedFeature(
    composed: DashboardComposition(parents: parents)
)
```

Each optional tuple element targets the parent in the corresponding position.
A `nil` skips that parent. `send` delivers the mapped actions synchronously on
the main actor. Each parent schedules its own returned work. If a second operation
depends on the first succeeding, trigger it from the first operation’s result.

## Keep the projection observable

- Start with `mapState()` alone. The runtime evaluates it once at initialization
  and once on each refresh. The default `updateState(context:)` installs that
  value as a whole, which invalidates readers of the composed state.
- For field-level observation, implement `apply(_:to:)` and copy selected fields
  from its precomputed projection, for example `context.count = projection.count`.
  Existing `updateState(context:)` overrides take precedence over the default
  call to `apply`. These hooks run during setup and refresh. Keep them repeatable
  and free of effects.
- Parent fields read by either hook participate in observation. Read any
  condition that selects a branch so a change to the condition updates the
  projection and its observed inputs.
- To restore a saved snapshot that shares an observation registrar with the current
  state, assign `context.state = snapshot`. This explicitly signals a replacement.
  A write inside an arbitrary `inout` helper can look like an ordinary field mutation.
- Refresh runs in a later main-actor task. Several parent changes can appear as one
  projected update. Use a parent's live state for an immediate decision after
  `send`, and use explicit outputs when each occurrence matters.

### Migrate an existing projection

If `updateState(context:)` only assigns `context.state = mapState()`, remove the
override on the current API. The default installs the snapshot the runtime already
computed. For a dashboard that needs field-level notifications, move the assignments
into `apply(_:to:)` and read the supplied snapshot:

```swift
func apply(_ projection: State, to context: borrowing Context<State>) {
    context.count = projection.count
    context.isEnabled = projection.isEnabled
}
```

Remove the old override when migrating to this hook. An existing override owns
the update and can otherwise bypass `apply(_:to:)`.

## Choose the cache scope

The stock pack's container cache key combines the actual composition type and the
ordered **live parent instances**. Two independent counters with the same feature
ID can each have a dashboard. Reordering the parents also selects a separate
entry. The `composedBy` argument contributes to the public parent-pack ID.

Resolving a live entry returns the original wrapper and its original configuration.
If two dashboards share the same parents and type but need separate filters,
give each filter its own parent feature or use separate containers. A custom
`ParentFeaturesProtocol` supplies its own `id`, which the container combines with
the actual composition type. Give that ID stable equality for the parents and
configuration that should share a wrapper. The `ReferenceIdentifier` initializers
are internal. An app-defined parent group can forward a stored parent pack's
`id` when that pack identifies all its inputs. Keep the wrapper strongly owned for
its required lifetime because the live container caches weakly.

## Test routing and observation separately

Use the public `container.composedFeature(composed:)` with live parent features
and controlled dependencies. `Tester` accepts a `FeatureBlueprint`. Assert parent
state immediately after routing, including skipped parents and fan-out. For the
projection, subscribe to the derived field before changing a parent, wait for an
observation signal with a deadline, and then assert the value. Repeat across a
second change to exercise re-registration. A fixed number of `Task.yield()` calls
can pass while a real subscriber would miss the update.

When cache behavior matters, hold the first wrapper strongly while resolving the
second. Assert wrapper identity and send an action to check which parent receives it.

## Compatibility with v3.3.0

- Implement `updateState(context:)` explicitly. In this release, `mapState()`
  initializes the projection and makes a separate observation pass. The runtime
  calls the custom update hook on refresh only. Read every observable input in
  `mapState`, including inputs also used by the update hook.
- Assign projected fields in place in `updateState`, for example
  `context.count = counter.count` and `context.isEnabled = toggle.isEnabled`.
  Replacing `context.state` with a fresh value can leave existing readers
  subscribed to the previous value's observation registrar.
- The v3.3.0 container keys stock compositions by the ordered logical parent IDs
  and the supplied `composedBy` type. Pass the actual composition type and scope
  independent sets of parents with equal IDs to separate containers. A live
  cache hit returns the original wrapper and its parents. An incorrectly tagged
  pack can collide with an incompatible composition on the unchecked lookup.
