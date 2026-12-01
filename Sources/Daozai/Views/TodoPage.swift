import SwiftUI

/// 展开后的「待办」页：左边今天的完成进度，右边列表；新建和编辑直接在岛上完成。
struct TodoPage: View {
    @ObservedObject var store: TodoStore
    @ObservedObject var editor: TodoEditor
    /// 不订阅每秒心跳：待办只需按天刷新，避免编辑待办时日期选择器每秒被重置。
    let clock: ClockService

    private static let accent = Color(red: 0.55, green: 0.5, blue: 1.0)

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let today = DayKey.string(context.date)
            let progress = store.progress(today: today)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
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
                        Label("加一个", systemImage: "plus")
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 11)
                            .frame(height: 26)
                            .background(Capsule().fill(Color.ink.opacity(editor.isEditing ? 0.06 : 0.14)))
                    }
                    .buttonStyle(PressScaleStyle())
                    .disabled(editor.isEditing)
                    Button {
                        NotificationCenter.default.post(name: .daozaiOpenSettings, object: "todo")
                    } label: {
                        Text("管理全部")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.ink.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                }
                .frame(width: 100, alignment: .leading)

                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.ink.opacity(0.06))
                    if editor.isEditing {
                        TodoIslandEditor(editor: editor)
                            .padding(8)
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    } else if store.items.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "checklist")
                                .font(.system(size: 24, weight: .medium))
                                .foregroundStyle(Color.ink.opacity(0.35))
                            Text("今天还没有安排")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.ink.opacity(0.45))
                        }
                        .transition(.opacity)
                    } else {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: 2) {
                                ForEach(store.displayOrder(today: today)) { item in
                                    TodoRow(item: item, today: today, store: store, editor: editor)
                                        .transition(.opacity.combined(with: .move(edge: .top)))
                                }
                            }
                            .padding(.vertical, 6)
                            .padding(.horizontal, 6)
                        }
                        .transition(.opacity)
                    }
                }
                .animation(Motion.page, value: editor.isEditing)
            }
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
                .frame(width: 13, height: 13)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(!scheduled)
            .help(scheduled ? (done ? "标记为未完成" : "完成") : "\(TodoRepeat.label(item.repeatMask))的待办，今天不用做")

            Text(item.text)
                .font(.system(size: 12, weight: .medium))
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
            Button {
                withAnimation(Motion.page) { editor.begin(item) }
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.45))
                    .frame(width: 18, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .help("修改、设置提醒和重复")
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { store.delete(item.id) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(Color.ink.opacity(0.35))
                    .frame(width: 16, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .help("删除")
        }
        .frame(height: 24)
        .padding(.trailing, 2)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.ink.opacity(0.001)))
    }
}

/// 岛上的待办编辑：一行输入框，下面是提醒时间和每周重复。
struct TodoIslandEditor: View {
    @ObservedObject var editor: TodoEditor

    private static let blue = Color(red: 0.35, green: 0.62, blue: 1)

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: editor.editingID == nil ? "plus.circle.fill" : "pencil.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Self.blue)
                IslandTextField(
                    text: $editor.text,
                    placeholder: "要做什么？回车保存，Esc 取消",
                    focusRequest: editor.focusRequest,
                    onSubmit: { withAnimation(Motion.page) { editor.commit() } },
                    onCancel: { withAnimation(Motion.page) { editor.cancel() } }
                )
                .frame(height: 18)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.ink.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Self.blue.opacity(0.65), lineWidth: 1))

            HStack(spacing: 6) {
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { editor.remind.toggle() }
                } label: {
                    Label("提醒", systemImage: editor.remind ? "bell.fill" : "bell")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(editor.remind ? Color.orange : Color.ink.opacity(0.6))
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Capsule().fill(Color.ink.opacity(editor.remind ? 0.14 : 0.07)))
                }
                .buttonStyle(PressScaleStyle())
                if editor.remind {
                    DatePicker("", selection: $editor.when, displayedComponents: editor.repeatMask != 0 ? [.hourAndMinute] : [.date, .hourAndMinute])
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .controlSize(.small)
                        .fixedSize()
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 4) {
                Text("重复")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.ink.opacity(0.5))
                ForEach(0..<7, id: \.self) { index in
                    let on = editor.repeatMask & (1 << index) != 0
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { editor.toggleDay(index) }
                    } label: {
                        Text(TodoRepeat.names[index])
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(on ? Color.ink : Color.ink.opacity(0.55))
                            .frame(width: 19, height: 19)
                            .background(Circle().fill(on ? Self.blue : Color.ink.opacity(0.08)))
                    }
                    .buttonStyle(PressScaleStyle())
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                if editor.editingID != nil {
                    Button("删除") { withAnimation(Motion.page) { editor.deleteEditing() } }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.red.opacity(0.85))
                }
                Spacer()
                Button("取消") { withAnimation(Motion.page) { editor.cancel() } }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.ink.opacity(0.6))
                Button {
                    withAnimation(Motion.page) { editor.commit() }
                } label: {
                    Text("保存")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 12)
                        .frame(height: 22)
                        .foregroundStyle(Color.white)
                        .background(Capsule().fill(Self.blue))
                }
                .buttonStyle(PressScaleStyle())
                .disabled(editor.text.trimmingCharacters(in: .whitespaces).isEmpty && editor.editingID == nil)
            }
        }
        .foregroundStyle(Color.ink)
    }
}
