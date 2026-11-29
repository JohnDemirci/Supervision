//
//  Testworker.swift
//  Supervision
//
//  Created by John Demirci on 4/9/26.
//

import Foundation
import IssueReporting

final class TestWorker<Action, Environment> {
    typealias Item = any ManagedInspection<Action, Environment>
    typealias Group = any GroupInspection<Action, Environment>
    typealias Run = RunInspection<Action, Environment>

    private struct Entry {
        let inspection: Item
        weak var parent: Item?
        // Work.perform executes flat-mapped output inside the original task.
        let isInline: Bool
        var producedWork: Item?
        var optionalCompletion = false
    }

    // Cancellation IDs are reusable. Object identity identifies a particular
    // expectation, even after another run takes over its cancellation ID.
    private var active: [ObjectIdentifier: Entry] = [:]

    deinit {
        for entry in active.values where entry.parent == nil && !entry.optionalCompletion {
            if let failed = entry.inspection as? FailedInspection<Action, Environment> {
                reportIssue(failed.failure)
            } else {
                reportIssue("Unfinished \(entry.inspection.scope) inspection")
            }
        }
    }

    func isActive(_ item: Item) -> Bool {
        guard let entry = active[ObjectIdentifier(item)] else { return false }
        return entry.producedWork == nil
    }

    func register(_ work: Work<Action, Environment>) -> Item {
        if case .run(let run) = work.operation,
           !run.configuration.cancelInFlight,
           let existing = activeRun(id: run.configuration.cancellationID) {
            return existing
        }
        let item = makeInspection(work)
        activate(item, parent: nil)
        return item
    }

    func failed(_ error: InspectionFailure) -> Item {
        let item = FailedInspection(error, worker: self)
        activate(item, parent: nil)
        return item
    }

    private func makeInspection(_ work: Work<Action, Environment>) -> Item {
        switch work.operation {
        case .done:
            return DoneInspection(work: work, worker: self)
        case .cancel:
            return CancelInspection(work: work, worker: self)
        case .navigate:
            return NavigationInspection(work: work, worker: self)
        case .run(let run):
            return RunInspection(work: work, run: run, worker: self)
        case .merge(let works):
            let group = MergeInspection(work: work, worker: self)
            group.remaining = works.map(makeInspection)
            return group
        case .concatenate(let works):
            let group = ConcatenateInspection(work: work, worker: self)
            group.remaining = works.map(makeInspection)
            return group
        }
    }

    private func activeRun(id: AnyHashableSendable?) -> Run? {
        guard let id else { return nil }
        return active.values.lazy.filter { !$0.isInline }.compactMap { $0.inspection as? Run }.first {
            $0.run.configuration.cancellationID == id
        }
    }

    private func activate(_ item: Item, parent: Item?) {
        let isInline = parent is Run || parent.flatMap { active[ObjectIdentifier($0)]?.isInline } == true
        if !isInline, let run = item as? Run, let existing = activeRun(id: run.run.configuration.cancellationID) {
            if run.run.configuration.cancelInFlight {
                finish(existing, cancelled: true)
            } else {
                if let group = parent as? Group { advance(group, past: item, cancelled: true) }
                return
            }
        }
        active[ObjectIdentifier(item)] = Entry(inspection: item, parent: parent, isInline: isInline)
        if let group = item as? MergeInspection<Action, Environment> {
            for child in group.remaining { activate(child, parent: group) }
        } else if let group = item as? ConcatenateInspection<Action, Environment>,
                  let first = group.remaining.first {
            activate(first, parent: group)
        }
    }

    func applyCancellation(_ item: CancelInspection<Action, Environment>) {
        if active[ObjectIdentifier(item)]?.isInline == false,
           case .cancel(let id) = item.work.operation, let run = activeRun(id: id) {
            finish(run, cancelled: true)
        }
        finish(item)
    }

    func acknowledge(_ run: Run) {
        if run.run.testPlan == nil {
            finish(run)
            return
        }
        let key = ObjectIdentifier(run)
        guard run.run.configuration.fireAndForget, active[key]?.isInline == false else { return }
        // Background work can outlive its group. A one-shot background result
        // is optional once acknowledged. Subscriptions still require cleanup.
        active[key]?.optionalCompletion = !run.run.configuration.isSubscription
        if let group = active[key]?.parent as? Group {
            active[key]?.parent = nil
            advance(group, past: run)
        }
    }

    func finish(_ item: Item, cancelled: Bool = false) {
        guard let entry = active[ObjectIdentifier(item)] else { return }
        discard(item)
        if let group = entry.parent as? Group {
            let background = !entry.isInline && (item as? Run)?.run.configuration.fireAndForget == true
            advance(group, past: item, cancelled: cancelled && !background)
        } else if let source = entry.parent as? Run {
            active[ObjectIdentifier(source)]?.producedWork = nil
            if !source.run.configuration.isSubscription { finish(source) }
        }
    }

    func forget(_ item: Item) {
        if active[ObjectIdentifier(item)] != nil {
            finish(item)
            return
        }
        // A later serial step already has a handle but has not started yet.
        for entry in active.values {
            if let sequence = entry.inspection as? ConcatenateInspection<Action, Environment>,
               let index = sequence.remaining.firstIndex(where: { $0 === item }) {
                sequence.remaining.remove(at: index)
                return
            }
        }
    }

    private func discard(_ item: Item) {
        let entry = active.removeValue(forKey: ObjectIdentifier(item))
        if let produced = entry?.producedWork { discard(produced) }
        if let group = item as? Group {
            for child in group.remaining { discard(child) }
            group.remaining.removeAll()
        }
    }

    private func advance(_ group: Group, past item: Item, cancelled: Bool = false) {
        group.remaining.removeAll { $0 === item }
        if cancelled && group.scope == .concatenate {
            finish(group, cancelled: true)
        } else if group.remaining.isEmpty {
            finish(group)
        } else if group.scope == .concatenate, let next = group.remaining.first {
            activate(next, parent: group)
        }
    }

    func feed(_ input: TestInput, to run: Run) throws(InspectionFailure) -> TestOutput<Action, Environment> {
        guard run.worker === self else { throw .foreignInspection }
        guard isActive(run) else { throw .inactiveInspection }
        guard let plan = run.run.testPlan else { throw .invalidInput(expected: "a run with an output") }
        let output = try plan(input)
        if run.run.configuration.fireAndForget {
            acknowledge(run)
        }
        return output
    }

    // A flat-mapped run occupies its position in a concatenate until the
    // resulting work completes. A subscribed stream remains active across feeds.
    func register(_ work: Work<Action, Environment>, producedBy run: Run) -> Item {
        let produced = makeInspection(work)
        active[ObjectIdentifier(run)]?.producedWork = produced
        active[ObjectIdentifier(run)]?.optionalCompletion = false
        activate(produced, parent: run)
        return produced
    }
}
