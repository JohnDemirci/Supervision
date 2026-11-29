/// Receives a feature's navigation intents on the main actor.
public protocol Navigator<Intent>: Sendable {
    associatedtype Intent: Hashable & Sendable

    @MainActor
    func navigate(_ intent: Intent)
}

/// Provides the navigator for one feature's intent vocabulary.
public protocol NavigationDependencies: Sendable {
    associatedtype Intent: Hashable & Sendable

    @MainActor
    var navigator: any Navigator<Intent> { get }
}

/// A single navigation intent that emits no feature action.
public struct NavigationCommand<Environment>: Sendable, Hashable {
    private let storedIntent: any Hashable & Sendable
    private let delivery: @MainActor @Sendable (Environment) -> Void

    fileprivate init(_ intent: Environment.Intent) where Environment: NavigationDependencies {
        self.storedIntent = intent
        self.delivery = { environment in environment.navigator.navigate(intent) }
    }

    @MainActor
    func deliver(in environment: Environment) {
        delivery(environment)
    }

    @MainActor
    @discardableResult
    func deliverUnlessCancelled(in environment: Environment) -> Bool {
        guard !Task.isCancelled else { return false }
        deliver(in: environment)
        return true
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        AnyHashable(lhs.storedIntent) == AnyHashable(rhs.storedIntent)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(AnyHashable(storedIntent))
    }
}

extension NavigationCommand where Environment: NavigationDependencies {
    /// The intent supplied when the work was created.
    public var intent: Environment.Intent {
        // The only initializer stores exactly Environment.Intent.
        storedIntent as! Environment.Intent
    }
}

extension Work where Environment: NavigationDependencies {
    /// Requests a navigation transition from the dependency's navigator.
    /// Concatenation waits for the main-actor call to return before advancing.
    /// Task configuration modifiers apply to run work.
    public static func navigate(_ intent: Environment.Intent) -> Self {
        Work(operation: .navigate(NavigationCommand(intent)))
    }
}
