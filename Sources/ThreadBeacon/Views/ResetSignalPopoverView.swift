import SwiftUI
import ThreadBeaconCore

/// 铃铛悬浮 popover 的内容。按来源（本机确诊 / 外部预报 / 不确定）呈现不同文案，
/// 并提供"还剩 X 小时后隐藏"提示与手动消除按钮。
struct ResetSignalPopoverView: View {
    @ObservedObject var store: ResetSignalStore
    let event: ResetSignalEvent
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: iconName)
                    .foregroundStyle(tint)
                Text(headline).fontWeight(.semibold)
            }

            if let detail = detailText {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            if let publishedAt = publishedAtText {
                Text(publishedAt)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Text(suggestion)
                .font(.caption)
                .foregroundStyle(.primary)

            HStack {
                Text(remainingLabel)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button(actionLabel) {
                    store.dismiss()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(8)
        .frame(maxWidth: 280)
    }

    private var iconName: String {
        switch event.source {
        case .localConfirmed, .externalOnly:
            return "bell.badge.fill"
        case .uncertain:
            return "bell.fill"
        }
    }

    private var tint: Color {
        switch event.source {
        case .localConfirmed:
            return .green
        case .externalOnly:
            return .orange
        case .uncertain:
            return .secondary
        }
    }

    private var headline: String {
        switch event.source {
        case .localConfirmed:
            return "PLUS 用量已重置（本地确认）"
        case .externalOnly:
            return "外部预报：PLUS 可能已重置"
        case .uncertain:
            return "重置信号不确定"
        }
    }

    private var detailText: String? {
        switch event.source {
        case .localConfirmed:
            if let remaining = event.remainingPercent {
                return "剩余用量 \(remaining)%。"
            }
            return nil
        case .externalOnly:
            if let detail = event.detail, !detail.isEmpty {
                return "预报：\(detail)"
            }
            return "本地处于中转站，无法直接确认 PLUS 状态。"
        case .uncertain:
            return "无法判断当前账号是否 PLUS，建议手动核对用量。"
        }
    }

    private var suggestion: String {
        switch event.source {
        case .localConfirmed:
            return "建议切回 PLUS 继续使用会员。"
        case .externalOnly:
            return "可手动核对后切回 PLUS；或等待本机确认。"
        case .uncertain:
            return "建议手动核对用量后再决定是否切回。"
        }
    }

    /// 外部预报的发生时间来自预报源；本机确诊则不把本地观测时间误写为预报发布时间。
    private var publishedAtText: String? {
        guard event.source == .externalOnly else { return nil }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return "发布时间：\(formatter.string(from: event.occurredAt))"
    }

    private var remainingLabel: String {
        let lookback = TimeInterval(store.currentSettings().lookbackHours * 3600)
        let elapsed = Date().timeIntervalSince(event.occurredAt)
        let remaining = max(0, lookback - elapsed)
        let hours = remaining / 3600
        if hours >= 1 {
            let rounded = Int(hours.rounded(.up))
            return "约 \(rounded) 小时后自动隐藏"
        }
        let minutes = Int((remaining / 60).rounded(.up))
        return "约 \(minutes) 分钟后自动隐藏"
    }

    private var actionLabel: String {
        switch event.source {
        case .localConfirmed:
            return "已切回 PLUS"
        case .externalOnly, .uncertain:
            return "知道了"
        }
    }
}
