import SwiftUI

/// 展开后的「待办」页：列表态为左右双栏；新建/编辑时展开为全宽沉浸式卡片，方便长文输入与复制粘贴。
struct TodoPage: View {
    @ObservedObject var store: TodoStore
    @ObservedObject var editor: TodoEditor
    /// 不订阅每秒心跳：待办只需按天刷新，避免编辑待办时日期选择器每秒被重置。
    let clock: ClockService

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let today = DayKey.string(context.date)
            let progress = store.progress(today: today)
            Group {
                if editor.isEditing {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.ink.opacity(0.06))
                        TodoIslandEditor(editor: editor)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 9)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 0) {
                                Text("\(progress.done)")
                                    .foregroundStyle(progress.total > 0 && progress.done == progress.total ? Color.green : Color.ink)
                                    .contentTransition(.numericText())
                                Text("/\(progress.total)")
                                    .contentTransition(.numericText())
                            }
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .animation(.spring(response: 0.35, dampingFraction: 0.6), value: progress.done)
                            Text(progress.total > 0 && progress.done == progress.total ? "今天的都做完了" : "今天已完成")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Color.ink.opacity(0.5))
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.ink.opacity(0.1))
                                    Capsule().fill(Color.green)
                                        .frame(width: progress.total > 0 ? max(4, proxy.size.width * CGFloat(progress.done) / CGFloat(progress.total)) : 0)
                                }
                            }
                            .frame(height: 3.5)
                            .animation(.spring(response: 0.45, dampingFraction: 0.8), value: progress.done)
                            Spacer(minLength: 0)
                            Button {
                                withAnimation(Motion.page) { editor.beginNew() }
                            } label: {
                                Label("新建待办", systemImage: "plus")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .padding(.horizontal, 12)
                                    .frame(height: 28)
                                    .background(Capsule().fill(Color.ink.opacity(0.15)))
                            }
                            .buttonStyle(PressScaleStyle())
                            HStack(spacing: 8) {
                                Button {
                                    withAnimation(Motion.page) {
                                        store.sortMode = store.sortMode == .manual ? .dueTime : .manual
                                    }
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: store.sortMode == .dueTime ? "bell.badge" : "arrow.up.arrow.down")
                                            .font(.system(size: 8.5, weight: .semibold))
                                        Text(store.sortMode.title)
                                            .font(.system(size: 10, weight: .medium))
                                    }
                                    .foregroundStyle(Color.ink.opacity(store.sortMode == .dueTime ? 0.9 : 0.5))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.ink.opacity(store.sortMode == .dueTime ? 0.14 : 0.06)))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("切换排序：原序（支持右键上移/下移）或按提醒时间升序")

                                Button {
                                    NotificationCenter.default.post(name: .daozaiOpenSettings, object: "todo")
                                } label: {
                                    Text("管理")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Color.ink.opacity(0.45))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .frame(width: 106, alignment: .leading)

                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.ink.opacity(0.06))
                            if store.items.isEmpty {
                                VStack(spacing: 6) {
                                    Image(systemName: "checklist")
                                        .font(.system(size: 24, weight: .medium))
                                        .foregroundStyle(Color.ink.opacity(0.35))
                                    Text("今天还没有安排")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(Color.ink.opacity(0.45))
                                }
                            } else {
                                ScrollView(.vertical, showsIndicators: false) {
                                    VStack(spacing: 3) {
                                        ForEach(store.displayOrder(today: today)) { item in
                                            TodoRow(item: item, today: today, store: store, editor: editor)
                                                .transition(.opacity.combined(with: .move(edge: .top)))
                                        }
                                    }
                                    .padding(.vertical, 6)
                                    .padding(.horizontal, 6)
                                }
                            }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(Motion.page, value: editor.isEditing)
        }
    }
}

struct TodoRow: View {
    let item: TodoItem
    let today: String
    let store: TodoStore
    let editor: TodoEditor

    var body: some View {
        let done = item.done(for: today)
        let scheduled = item.scheduled(on: today)
        HStack(spacing: 7) {
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { store.toggle(item.id, today: today) }
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(Color.ink.opacity(done ? 0 : 0.45), lineWidth: 1.3)
                    Circle()
                        .fill(Color.green)
                        .scaleEffect(done ? 1 : 0.2)
                        .opacity(done ? 1 : 0)
                    Image(systemName: "checkmark")
                        .font(.system(size: 7.5, weight: .heavy))
                        .foregroundStyle(.black)
                        .scaleEffect(done ? 1 : 0.4)
                        .opacity(done ? 1 : 0)
                }
                .frame(width: 14, height: 14)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(!scheduled)
            .help(scheduled ? (done ? "标记为未完成" : "完成") : "\(TodoRepeat.label(item.repeatMask))的待办，今天不用做")

            // 点击待办正文或空白区域直接进入编辑态，无需瞄准小图标。
            Button {
                withAnimation(Motion.page) { editor.begin(item) }
            } label: {
                HStack(spacing: 6) {
                    Text(item.text)
                        .font(.system(size: 12.5, weight: .medium))
                        .strikethrough(done, color: Color.ink.opacity(0.5))
                        .foregroundStyle(Color.ink.opacity(done ? 0.4 : (scheduled ? 0.92 : 0.45)))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    let tag = TodoRepeat.tag(item.repeatMask)
                    if !tag.isEmpty {
                        Text(tag)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(scheduled ? Color(red: 0.45, green: 0.7, blue: 1) : Color.ink.opacity(0.4))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    Spacer(minLength: 2)
                    if let short = item.shortDue(today: today) {
                        HStack(spacing: 2) {
                            Image(systemName: "bell.fill").font(.system(size: 7.5))
                            Text(short).font(.system(size: 9.5, weight: .medium)).monospacedDigit()
                        }
                        .foregroundStyle(.orange.opacity(done ? 0.4 : 0.9))
                        .lineLimit(1)
                        .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("点击编辑、复制内容、设置提醒和重复")

            Button {
                withAnimation(Motion.page) { editor.begin(item) }
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.45))
                    .frame(width: 20, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .help("编辑待办")
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { store.delete(item.id) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.ink.opacity(0.35))
                    .frame(width: 18, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .help("删除")
        }
        .frame(height: 30)
        .padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.ink.opacity(0.02)))
        .contextMenu {
            let rawIndex = store.items.firstIndex(where: { $0.id == item.id }) ?? 0
            Button("编辑") { withAnimation(Motion.page) { editor.begin(item) } }
            if scheduled {
                Button(done ? "标为未完成" : "标为完成") {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { store.toggle(item.id, today: today) }
                }
            }
            Button("复制内容") { store.copyText(item) }
            if store.sortMode == .manual {
                Divider()
                Button("上移") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { store.move(item.id, offset: -1) }
                }.disabled(rawIndex <= 0)
                Button("下移") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { store.move(item.id, offset: 1) }
                }.disabled(rawIndex >= store.items.count - 1)
                Button("置顶") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { store.moveToTop(item.id) }
                }.disabled(rawIndex <= 0)
            }
            if item.due != nil {
                Divider()
                Button("清除提醒") { store.clearReminder(item.id) }
            }
            Divider()
            Button("删除") {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { store.delete(item.id) }
            }
        }
    }
}

/// 全宽沉浸式待办编辑卡片：宽敞多行折行输入（支持 ⌘C/⌘V/⌘X/⌘A/⌘Z）、快捷提醒与重复设置。
struct TodoIslandEditor: View {
    @ObservedObject var editor: TodoEditor

    private static let blue = Color(red: 0.35, green: 0.62, blue: 1)

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: editor.editingID == nil ? "plus.circle.fill" : "pencil.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Self.blue)
                Text(editor.editingID == nil ? "新建待办" : "编辑待办")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("回车保存 · ⌘C/⌘V 编辑 · Esc 取消")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.ink.opacity(0.42))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if editor.editingID != nil {
                    Button("删除") { withAnimation(Motion.page) { editor.deleteEditing() } }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.red.opacity(0.85))
                }
            }

            IslandTextEditor(
                text: $editor.text,
                placeholder: "输入要做的事情，支持多行折行显示与 ⌘V 粘贴…",
                focusRequest: editor.focusRequest,
                fontSize: 13.5,
                onSubmit: { withAnimation(Motion.page) { editor.commit() } },
                onCancel: { withAnimation(Motion.page) { editor.cancel() } }
            )
            .frame(height: 64)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.ink.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Self.blue.opacity(0.65), lineWidth: 1))

            HStack(spacing: 5) {
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { editor.remind.toggle() }
                } label: {
                    Label("定时提醒", systemImage: editor.remind ? "bell.fill" : "bell")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(editor.remind ? Color.orange : Color.ink.opacity(0.65))
                        .padding(.horizontal, 9)
                        .frame(height: 23)
                        .background(Capsule().fill(Color.ink.opacity(editor.remind ? 0.15 : 0.08)))
                }
                .buttonStyle(PressScaleStyle())

                if editor.remind {
                    quickTimeChip("1小时后") { editor.when = nextHourDate() }
                    quickTimeChip("今晚18点") { editor.when = eveningDate() }
                    quickTimeChip("明早9点") { editor.when = tomorrowMorningDate() }
                    Spacer(minLength: 2)
                    DatePicker("", selection: $editor.when, displayedComponents: editor.repeatMask != 0 ? [.hourAndMinute] : [.date, .hourAndMinute])
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .controlSize(.small)
                        .fixedSize()
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                } else {
                    Text("开启后到点会在小岛弹出提醒")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.ink.opacity(0.4))
                    Spacer(minLength: 0)
                }
            }

            HStack(spacing: 5) {
                Text("重复")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.ink.opacity(0.5))
                repeatPresetChip("每天", mask: TodoRepeat.all)
                repeatPresetChip("工作日", mask: TodoRepeat.workdays)
                HStack(spacing: 3) {
                    ForEach(0..<7, id: \.self) { index in
                        let on = editor.repeatMask & (1 << index) != 0
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { editor.toggleDay(index) }
                        } label: {
                            Text(TodoRepeat.names[index])
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(on ? Color.white : Color.ink.opacity(0.6))
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(on ? Self.blue : Color.ink.opacity(0.08)))
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
                Spacer(minLength: 4)
                Button("取消") { withAnimation(Motion.page) { editor.cancel() } }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.ink.opacity(0.62))
                    .padding(.horizontal, 6)
                Button {
                    withAnimation(Motion.page) { editor.commit() }
                } label: {
                    Text("保存")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 24)
                        .foregroundStyle(Color.white)
                        .background(Capsule().fill(Self.blue))
                }
                .buttonStyle(PressScaleStyle())
                .disabled(editor.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && editor.editingID == nil)
            }
        }
        .foregroundStyle(Color.ink)
    }

    private func quickTimeChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Color.ink.opacity(0.75))
                .padding(.horizontal, 7)
                .frame(height: 21)
                .background(Capsule().fill(Color.ink.opacity(0.08)))
        }
        .buttonStyle(PressScaleStyle())
    }

    private func repeatPresetChip(_ title: String, mask: Int) -> some View {
        let active = editor.repeatMask == mask
        return Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) { editor.setPreset(mask) }
        } label: {
            Text(title)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(active ? Color.white : Color.ink.opacity(0.65))
                .padding(.horizontal, 7)
                .frame(height: 21)
                .background(Capsule().fill(active ? Self.blue : Color.ink.opacity(0.08)))
        }
        .buttonStyle(PressScaleStyle())
    }

    private func nextHourDate() -> Date {
        let next = Date().addingTimeInterval(3600)
        return Calendar.current.date(bySetting: .minute, value: 0, of: next) ?? next
    }

    private func eveningDate() -> Date {
        let cal = Calendar.current
        let now = Date()
        if let today18 = cal.date(bySettingHour: 18, minute: 0, second: 0, of: now), today18 > now {
            return today18
        }
        let tomorrow = cal.date(byAdding: .day, value: 1, to: now) ?? now
        return cal.date(bySettingHour: 18, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    private func tomorrowMorningDate() -> Date {
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        return cal.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }
}
