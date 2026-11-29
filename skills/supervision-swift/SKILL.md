---
name: supervision-swift
description: Build, integrate, and test Swift and SwiftUI features with the Supervision library. Use when a project imports Supervision or requests work with FeatureBlueprint, Work, FeatureContainer, Composed, or Tester. Do not use for generic process supervision or unrelated state-management libraries.
license: 0BSD
---

# Supervision for Swift

Use Supervision as the project's feature-oriented state-management system. Preserve
the application's existing feature boundaries and conventions unless the user asks
for an architectural change.

## Establish compatibility

Before writing code:

1. Inspect `Package.swift`, `Package.resolved`, existing `import Supervision` sites,
   and nearby features and tests.
2. Determine the resolved Supervision version. These references use v3.3.0 as
   their baseline. The composition and navigation references also cover APIs added
   in this checkout. Check for `Work.navigate(_:)` before using it in a client.
3. Prefer checked-out package source and compiler-visible interfaces over these
   references when the resolved version differs.
4. If source for a different version is unavailable, consult matching release
   documentation or explain the version uncertainty instead of guessing an API.

The v3.3.0 manifest declares Swift tools 6.2. The checkout containing
`Composed.apply(_:to:)` declares Swift tools 6.4. Both target Apple platform
version 26 or later. Check the resolved manifest when choosing a toolchain.

## Load only the relevant guidance

- Read [feature-modeling.md](references/feature-modeling.md) when defining or
  changing state, actions, dependencies, `Context` mutations, or `Work` effects.
- Read [composition.md](references/composition.md) to build or review a projection
  over live features, route actions to parents, or test composed state and identity.
- Read [app-integration.md](references/app-integration.md) for feature ownership,
  containers, SwiftUI, previews, or keeping sibling features in sync.
- Read [navigation.md](references/navigation.md) when features request navigation,
  a scene owns a stack, or sheet destinations span several flows.
- Read [testing.md](references/testing.md) when adding or updating feature tests.

Read more than one reference when the request crosses those concerns.

## Preserve the architecture

- Define feature state as a nested `@ObservableValue struct State` unless an
  established feature deliberately uses another compatible shape.
- Keep actions and dependencies `Sendable`; keep dependency capabilities explicit
  and injectable.
- Perform immediate state changes only through the borrowed `Context` passed to
  `process`. Never retain or escape that context.
- Return asynchronous behavior as `Work` and map results back into actions. Do not
  start untracked `Task` values inside `process` as a substitute for `Work`.
- Prefer action-driven SwiftUI bindings. Use direct bindings only for UI-local or
  high-frequency values that intentionally bypass feature logic.
- Create or resolve each feature when a screen or flow first needs it. Let its
  owner retain the same instance across view updates. Live containers cache features weakly.

## Complete the task

Implement the smallest change that matches the surrounding project. Add or update
tests for state transitions and returned work, then run the repository's Swift test
command. If the package has no custom command, use `swift test`.
