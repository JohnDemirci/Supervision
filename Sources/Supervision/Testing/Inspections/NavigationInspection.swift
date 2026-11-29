import Foundation

final class NavigationInspection<Action, Environment>: ManagedInspection {
    let work: Work<Action, Environment>
    let scope = InspectionScope.navigate
    let id = AnyHashableSendable(value: UUID())
    weak var worker: TestWorker<Action, Environment>?

    init(work: Work<Action, Environment>, worker: TestWorker<Action, Environment>) {
        self.work = work
        self.worker = worker
    }
}
