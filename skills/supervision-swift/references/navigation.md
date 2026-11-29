# Navigation across features

Supervision v3.3.0 supplies feature state, actions, and SwiftUI bindings. Navigation
policy and destination views belong to the consuming app. For a scene with a shared
stack, retain one navigation owner for that scene. An application-defined
`Feature<NavigationFeature>` fits the package's conventions. An existing router can
serve the same role.

## Own the path and delegate destination views

For a finite set of destinations, store a typed `[Route]` with stable domain IDs
and an optional identifiable presentation in the owner's state. Use `NavigationPath`
when independently defined element types need to coexist on the stack. Bind
`NavigationStack(path:)` and `.sheet(item:)` directly to the owner. With a navigation
feature, `navigation.binding(\.path, send: Action.pathChanged)` sends interactive
back gestures through the same reducer. Bind the optional sheet similarly so a swipe
to dismiss updates its owner. Reading from a composed projection here would delay
the visible update until its observation task runs.

Keep the scene's sheet switch small by grouping destinations by flow. For example,
these are application types, with `SettingsSheet` and `Person.ID` supplied by the app.

```swift
// App/AppSheet.swift
enum AppSheet: Sendable {
    case people(PeopleSheet)
    case settings(SettingsSheet)
}

struct PresentedSheet: Identifiable, Sendable {
    let id: UUID
    let destination: AppSheet
}

// People/PeopleSheet.swift
enum PeopleSheet: Sendable {
    case create
    case edit(Person.ID)
}
```

The scene's sheet builder delegates `.people(let sheet)` to
`PeopleSheetDestination(sheet: sheet)`. That view, in the People flow, switches
over `.create` and `.edit` and constructs their screens. Adding a Merge People sheet
then changes only the People flow. A new top-level flow adds one app-level case and
one delegation. A multistep create form can own its internal steps while the scene
continues to present one sheet.

## Route intents and handle delayed completions

Let features express the actions available to them, such as `showPerson(id)` and
`dismiss`. The flow adapter translates them to scene actions. A tap addressed to a
composition can map directly to a navigation parent's action. For decisions made
inside a feature, inject a narrow `@MainActor @Sendable` output closure through its
`Dependency` and call it from returned work. A cached feature retains the dependencies
it was created with, so scope these features or their container to the scene.

Allocate the presentation ID once when opening a sheet. If the form uses the
container, use that ID as its state's identity and resolve it with `feature(state:)`.
Reopening the same form then gets its own draft and dismissal callback. Bind the
dismiss output to that ID and have the owner check it before clearing the active
sheet. A late save from a previous form can otherwise close a newer one. If the parent retains the
emitting feature, have the output capture just the navigation owner or capture the
parent weakly to avoid a cycle.

Translate deep links into a validated replacement path and optional presentation.
For restoration, persist versioned route data per scene, revalidate domain IDs on
load, and restore form drafts separately if the flow supports resuming them.
Use `Tester` for path changes, interactive dismissal, and a stale dismissal arriving
after a new presentation. Exercise the flow adapter with a recording sink or a live
feature because `Tester` inspects effects without executing dependency closures.
