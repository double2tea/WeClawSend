import Foundation

/// Orders the on-screen list only. The coordinator still owns the actual send order.
struct TransferQueuePresentation {
    enum Group: CaseIterable, Hashable {
        case sending, waiting, failed, attention, history

        var title: String {
            switch self {
            case .failed: "发送失败"
            case .attention: "待核对／需处理"
            case .waiting: "等待发送"
            case .sending: "正在发送"
            case .history: "已完成／已取消"
            }
        }
    }

    enum Filter: CaseIterable, Hashable, Identifiable {
        case active, failed, history

        var id: Self { self }

        var title: String {
            switch self {
            case .active: "进行中"
            case .failed: "失败／需处理"
            case .history: "历史"
            }
        }

        var groups: [Group] {
            switch self {
            case .active: [.sending, .waiting]
            case .failed: [.failed, .attention]
            case .history: [.history]
            }
        }
    }

    enum Row: Identifiable {
        enum ID: Hashable {
            case transfer(UUID)
            case plan(UUID)
        }

        case transfer(TransferRecord)
        case plan(ScheduledSendPlan)

        var id: ID {
            switch self {
            case let .transfer(record): .transfer(record.id)
            case let .plan(plan): .plan(plan.id)
            }
        }
    }

    enum ListEntry: Identifiable {
        enum ID: Hashable {
            case header(Group)
            case row(Row.ID)
        }

        case header(Group, isFirst: Bool)
        case row(Row, showsDivider: Bool)

        var id: ID {
            switch self {
            case let .header(group, _): .header(group)
            case let .row(row, _): .row(row.id)
            }
        }
    }

    private var grouped: [Group: [Row]] = [:]

    init(transfers: [TransferRecord], plans: [ScheduledSendPlan]) {
        // Completed transfers enter recentTransfers at the front. Use that event
        // order for history and failures instead of sorting by when they started.
        let attentionPlanIDs = Set(plans.filter { $0.status == .needsAttention }.map(\.id))
        for transfer in transfers {
            // The pending plan is the actionable item, not an individual failed attempt.
            if transfer.status == .failed, let planID = transfer.scheduledPlanID,
               attentionPlanIDs.contains(planID) { continue }
            let group: Group
            switch transfer.status {
            case .queued: group = .waiting
            case .sending: group = transfer.isWaitingToSend ? .waiting : .sending
            case .failed: group = transfer.uncertainDelivery == true ? .attention : (transfer.isCancelled ? .history : .failed)
            case .sent: group = .history
            }
            grouped[group, default: []].append(.transfer(transfer))
        }

        grouped[.waiting]?.sort { lhs, rhs in
            guard case let .transfer(first) = lhs, case let .transfer(second) = rhs else { return false }
            if first.status != second.status { return first.status == .sending }
            return first.date < second.date
        }

        for plan in plans.sorted(by: { $0.scheduledAt < $1.scheduledAt }) {
            switch plan.status {
            case .scheduled: grouped[.waiting, default: []].append(.plan(plan))
            case .needsAttention: grouped[.attention, default: []].append(.plan(plan))
            case .sending, .sent, .cancelled, .failed: break
            }
        }
    }

    func rows(in group: Group) -> [Row] { grouped[group] ?? [] }

    // A flat sequence gives LazyVStack one stable element per header or task.
    func listEntries(for filter: Filter) -> [ListEntry] {
        var entries: [ListEntry] = []
        for group in filter.groups {
            let rows = rows(in: group)
            guard !rows.isEmpty else { continue }
            entries.append(.header(group, isFirst: entries.isEmpty))
            for (index, row) in rows.enumerated() {
                entries.append(.row(row, showsDivider: index < rows.count - 1))
            }
        }
        return entries
    }

    func count(for filter: Filter) -> Int { filter.groups.reduce(0) { $0 + rows(in: $1).count } }
}
