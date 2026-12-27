import Foundation
import SwiftUI

struct TodoCard: View {
    let snapshot: TodoSnapshot
    let isWorking: Bool
    let requestAccess: () -> Void
    let add: (String) -> Void
    let complete: (String) -> Void
    var editingChanged: (Bool) -> Void = { _ in }
    var rowHeight: CGFloat = 32

    @State private var isAdding = false
    @State private var draftTitle = ""
    @State private var pendingAddition: PendingAddition?
    @FocusState private var isTitleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            header

            switch snapshot.access {
            case .notDetermined:
                if hasVisibleDraft {
                    failedAdditionContent(
                        message: snapshot.message ?? "连接提醒事项后才能添加待办"
                    )
                } else {
                    permissionContent(
                        message: snapshot.message ?? "连接提醒事项后显示待办",
                        showsButton: true
                    )
                }
            case .denied:
                if hasVisibleDraft {
                    failedAdditionContent(
                        message: snapshot.message ?? "请在系统设置中允许提醒事项访问"
                    )
                } else {
                    permissionContent(
                        message: snapshot.message ?? "请在系统设置中允许提醒事项访问",
                        showsButton: false
                    )
                }
            case .restricted:
                if hasVisibleDraft {
                    failedAdditionContent(
                        message: snapshot.message ?? "系统限制了提醒事项访问"
                    )
                } else {
                    permissionContent(
                        message: snapshot.message ?? "系统限制了提醒事项访问",
                        showsButton: false
                    )
                }
            case .unavailable:
                if hasVisibleDraft {
                    failedAdditionContent(
                        message: snapshot.message ?? "提醒事项操作失败"
                    )
                } else {
                    permissionContent(
                        message: snapshot.message ?? "提醒事项暂不可用",
                        showsButton: false
                    )
                }
            case .authorized:
                authorizedContent
            }
        }
        .padding(.top, 13)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: isAdding) { _, adding in editingChanged(adding) }
        .onChange(of: isWorking) { wasWorking, isWorking in
            guard wasWorking, !isWorking else { return }
            finishPendingAddition()
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "checklist")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.edisonBlue)
            Text("待办事项")
                .font(.system(size: 15, weight: .semibold))
            if snapshot.access == .authorized {
                Text("\(snapshot.totalIncomplete)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.panelSecondary)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(.primary.opacity(0.065), in: Capsule())
                    .accessibilityLabel("\(snapshot.totalIncomplete) 项")
            }
            Spacer()
            if snapshot.access == .authorized {
                PanelIconButton(name: isAdding ? "取消新建" : "新建待办", filled: true, action: {
                    isAdding.toggle()
                    if isAdding {
                        isTitleFocused = true
                    } else {
                        draftTitle = ""
                    }
                }) {
                    Image(systemName: isAdding ? "xmark" : "plus")
                        .fontWeight(.semibold)
                }
                .disabled(isWorking || pendingAddition != nil)
            } else if isWorking {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private func permissionContent(message: String, showsButton: Bool) -> some View {
        VStack(alignment: .center, spacing: 9) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            if showsButton {
                Button(action: requestAccess) {
                    Label("连接提醒事项", systemImage: "checklist")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isWorking)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    @ViewBuilder
    private var authorizedContent: some View {
        if snapshot.items.isEmpty && !isAdding && operationErrorMessage == nil {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Color.edisonTeal)
                Text("暂时没有待办事项")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else {
            VStack(spacing: 8) {
                if !isAdding, let operationErrorMessage {
                    Text(operationErrorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(1)
                }
                if isAdding {
                    if let additionErrorMessage {
                        Text(additionErrorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .lineLimit(1)
                    }
                    additionEditor
                }

                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(snapshot.items) { item in
                            TodoRow(item: item, isWorking: isWorking, height: rowHeight) {
                                complete(item.id)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.visible)
            }
        }
    }

    private var additionEditor: some View {
        HStack(spacing: 7) {
            TextField("输入待办事项", text: $draftTitle)
                .textFieldStyle(.roundedBorder)
                .focused($isTitleFocused)
                .onSubmit(saveDraft)
            Button(action: saveDraft) {
                if isWorking {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 17, weight: .semibold))
                }
            }
            .buttonStyle(.plain)
            .disabled(trimmedDraft.isEmpty || isWorking || pendingAddition != nil)
            .accessibilityLabel("添加")
            .help("添加")
        }
    }

    private func failedAdditionContent(message: String) -> some View {
        VStack(spacing: 7) {
            Text(message)
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(1)
            additionEditor
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private var trimmedDraft: String {
        draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasVisibleDraft: Bool {
        isAdding && !trimmedDraft.isEmpty
    }

    private var additionErrorMessage: String? {
        guard pendingAddition == nil,
              hasVisibleDraft,
              let message = snapshot.message?.trimmingCharacters(in: .whitespacesAndNewlines),
              !message.isEmpty else {
            return nil
        }
        return message
    }

    private var operationErrorMessage: String? {
        guard snapshot.access == .authorized,
              let message = snapshot.message?.trimmingCharacters(in: .whitespacesAndNewlines),
              !message.isEmpty else {
            return nil
        }
        return message
    }

    private func saveDraft() {
        guard !trimmedDraft.isEmpty, !isWorking, pendingAddition == nil else { return }
        let title = trimmedDraft
        pendingAddition = PendingAddition(
            title: title,
            previousTotal: snapshot.totalIncomplete
        )
        add(title)
    }

    private func finishPendingAddition() {
        guard let pendingAddition else { return }
        self.pendingAddition = nil

        let hasNoOperationError = snapshot.message?.isEmpty ?? true
        let additionIsVisible = snapshot.totalIncomplete > pendingAddition.previousTotal
            || snapshot.items.contains { $0.title == pendingAddition.title }
        guard snapshot.access == .authorized,
              hasNoOperationError,
              additionIsVisible else {
            isTitleFocused = true
            return
        }

        draftTitle = ""
        isAdding = false
    }

    private struct PendingAddition: Equatable {
        let title: String
        let previousTotal: Int
    }
}

private struct TodoRow: View {
    let item: TodoItem
    let isWorking: Bool
    let height: CGFloat
    let complete: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: complete) {
            HStack(spacing: 9) {
                Image(systemName: hovering ? "checkmark.circle" : "circle")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(hovering ? Color.edisonBlue : Color.panelSecondary.opacity(0.70))
                Text(item.title)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let label = todoDueText(item) {
                    Text(label)
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(todoDueColor(item))
                        .fixedSize()
                }
            }
            .frame(height: height)
            .padding(.trailing, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isWorking)
        .onHover { hovering = $0 }
        .help("完成“\(item.title)”")
    }
}

private func todoDueText(_ item: TodoItem) -> String? {
    guard let dueDate = item.dueDate else { return nil }
    if item.isOverdue() { return "逾期" }

    let calendar = Calendar.current
    if calendar.isDateInToday(dueDate) {
        if item.dueIncludesTime {
            return dueDate.formatted(
                Date.FormatStyle()
                    .hour(.twoDigits(amPM: .omitted))
                    .minute(.twoDigits)
                    .locale(Locale(identifier: "zh_CN"))
            )
        }
        return "今天"
    }
    if calendar.isDateInTomorrow(dueDate) { return "明天" }
    return dueDate.formatted(
        Date.FormatStyle()
            .month(.abbreviated)
            .day()
            .locale(Locale(identifier: "zh_CN"))
    )
}

private func todoDueColor(_ item: TodoItem) -> Color {
    if item.isOverdue() { return .red }
    if let dueDate = item.dueDate, Calendar.current.isDateInToday(dueDate) {
        return .edisonBlue
    }
    return .panelSecondary
}
