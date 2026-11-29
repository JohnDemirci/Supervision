# Navigation across features

This checkout adds `Work.navigate(_:)` and `Navigator`. On a checkout that supports
them, a feature can return a navigation intent from `process`. The app decides
how to display it. When a scene first needs a navigation stack, give that stack
a scene-owned `Feature<NavigationFeature>` or an existing router. The examples below use
app-defined types for routes, origin, presentation, and scene actions.

## Give each flow a typed navigator

```swift
enum PeopleIntent: Hashable, Sendable {
    case showPerson(UUID)
    case editPerson(UUID)
    case createdPerson(UUID)
    case back
    case close
}

struct PeopleDependencies: NavigationDependencies {
    let navigator: any Navigator<PeopleIntent>
    // Include the flow's other dependencies here.
}
```

A People reducer can return `.navigate(.showPerson(id))` on a row tap and
`.navigate(.createdPerson(id))` when a save-result action succeeds. A composed
feature can route its tap to the same parent's action. Either entry point shares
the parent's dependency and navigation policy.

```swift
struct PeopleNavigator: Navigator {
    weak var scene: Feature<NavigationFeature>?
    let origin: NavigationOrigin

    @MainActor
    func navigate(_ intent: PeopleIntent) {
        switch intent {
        case .showPerson(let id):
            scene?.send(.push(.people(.detail(id)), from: origin))
        case .editPerson(let id):
            scene?.send(.present(.people(.edit(id)), from: origin))
        case .back:
            scene?.send(.pop(from: origin))
        case .close:
            scene?.send(.close(from: origin))
        case .createdPerson(let id):
            scene?.send(.finishPresentation(showing: .people(.detail(id)), from: origin))
        }
    }
}
```

When the People list opens, create or resolve its feature with
`PeopleDependencies(navigator: PeopleNavigator(scene: navigation, origin: origin))`.
Create the editor feature when its sheet opens and retain it for that presentation.
The navigation host retains the path owner. The navigator's weak reference lets a
form safely outlive the host.

Direct delivery occurs after `process` releases its borrowed state and before
`send` returns. A navigator can safely read the updated state or send the scene an
action. In a group, `.concatenate` delivers each command at its position and
`.merge` allows any order. To implement save-and-show-detail, handle one
`.finishPresentation` action that validates the origin, clears the sheet, and
adds the route to the underlying path in one state update.

## Own the path and delegate destination views

For a finite set of destinations, store a typed `[Route]` with stable domain IDs
and an optional identifiable presentation in the owner's state. Use `NavigationPath`
when independently defined element types need to coexist on the stack. Bind
`NavigationStack(path:)` and `.sheet(item:)` directly to the owner. With a navigation
feature, `navigation.binding(\.path, send: Action.pathChanged)` sends interactive
back gestures through the same reducer. Bind the optional sheet similarly so a swipe
to dismiss updates its owner. If dismissal triggers a follow-up action, include
the outgoing presentation ID so a late callback cannot clear a replacement.
Reading from a composed projection here would delay the visible update until its
observation task runs.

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

## Validate the origin

Give each presentation a fresh ID when it opens. Scope a form's navigator to that
ID. If the form uses a container, use the presentation ID as its state identity
and resolve it with `feature(state:)` in the presenting scene's container.
A cached feature keeps the navigator it was created with.

For `.back`, pop the originating stack when it has an element. At the root, leave
the stack alone. A sheet with an internal stack can go back without closing. For
`.close`, dismiss the sheet whose ID matches the origin, or pop the matching top
route for a pushed screen. Track a route occurrence ID if the same person can be
opened twice. After the scene replaces or dismisses an origin, ignore its delayed
requests. This also makes duplicate save completions harmless.

Translate deep links into a validated replacement path and optional presentation.
For restoration, persist versioned route data per scene, revalidate domain IDs on
load, and restore form drafts separately if the flow supports resuming them.
Use `try tester.send(.selected(id)).assertNavigation(.showPerson(id))` for the
emitting feature. Test the scene's paths, interactive dismissal, and stale
completion policy separately. For interactive previews construct a live feature
with a preview navigator. Dependency-free `makePreview` reduces actions and
skips their returned work.

On v3.3.0, a consuming app can define its own navigator protocol, inject a named
adapter in the dependency, and call it from returned work. Delivery then follows
that work's scheduling. Use a recording navigator for that integration test.
