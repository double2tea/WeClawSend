import SwiftUI

struct ScheduledSendPlanView: View {
    let plan: ScheduledSendPlan
    let isSelected: Bool
    let onSelect: () -> Void
    let onPreview: () -> Void
    let sendNow: () -> Void
    let reschedule: (Date) -> Void
    let cancel: () -> Void
    let onHoverChange: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsCustomDelayPicker = false
    @State private var showsDeliveryReview = false
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            FilePreviewHitTarget(preview: onPreview) { previewGrid }
            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(planTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(scheduledSendTimeText(plan.scheduledAt)) · \(sourceTitle)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let count = plan.delivery?.confirmed.count, count > 0 {
                        Text("已确认发送 \(count) / \(plan.items.count)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    if let message = plan.message, !message.isEmpty {
                        Text(message)
                            .font(.system(size: 10.5))
                            .foregroundStyle(plan.status == .needsAttention ? Brand.warning : Brand.danger)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            statusBadge
            planActions
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected || isHovered ? Brand.surfaceElevated : .clear)
        )
        .onHover { hovering in
            isHovered = hovering
            onHoverChange(hovering)
        }
        .animation(reduceMotion ? nil : Brand.Motion.hover, value: isHovered)
        .sheet(isPresented: $showsCustomDelayPicker) {
            ScheduledSendCustomDelayPicker(
                title: "修改延时",
                itemDescription: planTitle
            ) { seconds in
                reschedule(Date.now.addingTimeInterval(TimeInterval(seconds)))
            }
        }
        .alert("请先核对微信记录", isPresented: $showsDeliveryReview) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(plan.deliveryReviewMessage)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(plan.status == .needsAttention ? "需要处理" : "待发送")：\(planTitle)")
    }

    @ViewBuilder
    private var statusBadge: some View {
        // Only scheduled rows need a per-second update.
        if plan.status == .scheduled {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                statusLabel(now: context.date)
            }
        } else {
            statusLabel(now: .now)
        }
    }

    private func statusLabel(now: Date) -> some View {
        Text(statusText(now: now))
            .font(.system(size: 10.5, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(statusColor)
            .fixedSize()
    }

    private var planActions: some View {
        Menu {
            if plan.requiresDeliveryReview {
                Button("查看核对说明…") { showsDeliveryReview = true }
            } else {
                Button("立即发送", action: sendNow)
                Menu("改时间") {
                    ForEach(ScheduledSendPreset.allCases) { preset in
                        Button(preset.title) { reschedule(preset.scheduledAt()) }
                    }
                    Divider()
                    Button("自定义分钟…") { showsCustomDelayPicker = true }
                }
            }
            Divider()
            Button("取消计划", role: .destructive, action: cancel)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 29, height: 29)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("定时任务操作")
        .accessibilityLabel("定时任务操作")
    }

    @ViewBuilder
    private var previewGrid: some View {
        if plan.items.count == 1, let item = plan.items.first {
            FileThumbnailView(
                url: item.fileURL,
                fileName: item.fileName,
                width: 40,
                height: 30,
                cornerRadius: 7,
                policy: .visualContentOnly
            )
        } else {
            let columns = [
                GridItem(.fixed(28), spacing: 2),
                GridItem(.fixed(28), spacing: 2)
            ]
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(Array(plan.items.prefix(4))) { item in
                    FileThumbnailView(
                        url: item.fileURL,
                        fileName: item.fileName,
                        width: 28,
                        height: 22,
                        cornerRadius: 4,
                        policy: .visualContentOnly
                    )
                }
            }
            .frame(width: 58, height: 46, alignment: .center)
            .overlay(alignment: .bottomTrailing) {
                if plan.items.count > 4 {
                    Text("+\(plan.items.count - 4)")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 3)
                        .frame(minHeight: 13)
                        .background(Capsule().fill(Brand.action))
                        .offset(x: 3, y: 3)
                }
            }
        }
    }

    private var planTitle: String {
        guard plan.items.count != 1 else { return plan.items[0].fileName }
        return "\(plan.items.count) 个文件"
    }

    private var sourceTitle: String {
        switch plan.source.lowercased() {
        case "app": "主界面"
        case "file-basket", "basket": "文件篮"
        case "davinci", "davinci-resolve": "DaVinci Resolve"
        case "premiere": "Premiere Pro"
        case "api", "local-api": "本地 API"
        default: plan.source.isEmpty ? "WeClaw Send" : plan.source
        }
    }

    private func statusText(now: Date) -> String {
        switch plan.status {
        case .scheduled: scheduledSendCountdown(to: plan.scheduledAt, now: now)
        case .needsAttention: plan.requiresDeliveryReview ? "待核对" : "需要处理"
        case .sending: "正在发送"
        case .sent: "完成"
        case .cancelled: "已取消"
        case .failed: "失败"
        }
    }

    private var statusColor: Color {
        switch plan.status {
        case .scheduled: Brand.warning
        case .needsAttention: Brand.warning
        case .sending: Brand.accent
        case .sent: Brand.success
        case .cancelled: .secondary
        case .failed: Brand.danger
        }
    }
}
