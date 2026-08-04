import SwiftUI
import ThreadBeaconCore

/// Footer 里的重置信号铃铛。仅在 `displayState` 可见时渲染。
/// 悬浮（300ms 延迟）或点击展开 popover；离开 150ms 后收起；点击可"钉住"。
/// 悬浮/钉住机制完全仿 `TokenInfoButton`。
struct ResetSignalBell: View {
    @ObservedObject var store: ResetSignalStore

    @State private var isHoverPresented = false
    @State private var isPinned = false
    @State private var hoverTask: Task<Void, Never>?
    @State private var dismissTask: Task<Void, Never>?

    var body: some View {
        if let event = store.displayState.event {
            Button {
                isPinned.toggle()
                isHoverPresented = isPinned
                cancelScheduledTasks()
            } label: {
                Image(systemName: iconName(for: event.source))
                    .foregroundStyle(tint(for: event.source))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(helpText(for: event.source))
            .accessibilityLabel(helpText(for: event.source))
            .onHover(perform: handleTriggerHover)
            .popover(isPresented: presentationBinding, arrowEdge: .top) {
                ResetSignalPopoverView(store: store, event: event)
                    .onHover(perform: handlePopoverHover)
            }
            .onDisappear(perform: cancelScheduledTasks)
        }
    }

    private var presentationBinding: Binding<Bool> {
        Binding(
            get: { isPinned || isHoverPresented },
            set: { isPresented in
                if !isPresented {
                    isPinned = false
                    isHoverPresented = false
                    cancelScheduledTasks()
                }
            }
        )
    }

    private func iconName(for source: ResetSignalSource) -> String {
        switch source {
        case .localConfirmed, .externalOnly:
            return "bell.badge.fill"
        case .uncertain:
            return "bell.fill"
        }
    }

    private func tint(for source: ResetSignalSource) -> Color {
        switch source {
        case .localConfirmed:
            return .green
        case .externalOnly:
            return .orange
        case .uncertain:
            return .secondary
        }
    }

    private func helpText(for source: ResetSignalSource) -> String {
        switch source {
        case .localConfirmed:
            return "PLUS 用量已重置（本地确认）"
        case .externalOnly:
            return "外部预报：PLUS 可能已重置"
        case .uncertain:
            return "重置信号不确定"
        }
    }

    private func handleTriggerHover(_ isHovering: Bool) {
        hoverTask?.cancel()
        dismissTask?.cancel()
        if isHovering {
            hoverTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                isHoverPresented = true
            }
        } else if !isPinned {
            scheduleDismissal()
        }
    }

    private func handlePopoverHover(_ isHovering: Bool) {
        dismissTask?.cancel()
        if isHovering {
            hoverTask?.cancel()
        } else if !isPinned {
            scheduleDismissal()
        }
    }

    private func scheduleDismissal() {
        dismissTask?.cancel()
        dismissTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, !isPinned else { return }
            isHoverPresented = false
        }
    }

    private func cancelScheduledTasks() {
        hoverTask?.cancel()
        dismissTask?.cancel()
        hoverTask = nil
        dismissTask = nil
    }
}
