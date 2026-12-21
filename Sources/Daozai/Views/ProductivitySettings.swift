import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 步进器行：标签 + 当前值 + 加减按钮。
struct SettingsStepperRow: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    let format: (Int) -> String

    var body: some View {
        SettingsRow(title) {
            HStack(spacing: 8) {
                Text(format(value))
                    .font(.system(size: 12.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(SettingsPalette.primary)
                    .frame(minWidth: 64, alignment: .leading)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.2), value: value)
                Stepper("", value: $value, in: range, step: step)
                    .labelsHidden()
            }
        }
    }
}

/// 「专注与健康」设置页。
struct FocusHealthSettings: View {
    @ObservedObject var focus: FocusTimer
    @ObservedObject var health: HealthService
    @ObservedObject var prefs: Preferences
    let model: IslandModel

    private static let halfHours = Array(stride(from: 0, to: 24 * 60, by: 30))

    static func liters(_ ml: Int) -> String {
        var text = String(format: "%.2f", Double(ml) / 1000)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text + " L"
    }

    private func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

    var body: some View {
        SettingsStack {
            SettingsFeatureHeader(tab: .focus, prefs: prefs, model: model)

            SettingsSection("番茄专注") {
                SettingsStepperRow(title: "专注", value: $focus.focusMinutes, range: 1...180) { "\($0) 分钟" }
                SettingsStepperRow(title: "休息", value: $focus.restMinutes, range: 1...60) { "\($0) 分钟" }
                SettingsDivider()
                SettingToggle("结束时播放提示音", isOn: $focus.playSound)
                SettingsHint("一个阶段结束后自动切到下一个阶段并暂停，等你点开始；计时中收起小岛时，刘海左边显示剩余时间。改时长只影响下一次计时。")
            }

            SettingsSection("喝水") {
                SettingToggle("定时提醒喝水", detail: "达到每日目标后不再提醒", isOn: $health.waterRemind)
                SettingsDivider()
                SettingsStepperRow(title: "每日目标", value: $health.waterGoal, range: 500...6000, step: 250) { Self.liters($0) }
                SettingsStepperRow(title: "每次记录", value: $health.serving, range: 50...1000, step: 50) { "\($0) ml" }
                SettingsStepperRow(title: "提醒间隔", value: $health.waterInterval, range: 5...180, step: 5) { "\($0) 分钟" }
                SettingsHint("提醒弹出后点一下就算喝过了；也可以在岛上的「健康」页点「喝一口」，误点可以撤销。")
            }

            SettingsSection("久坐") {
                SettingToggle("坐太久提醒起来活动", detail: "专注计时进行中不打扰，专注结束后再提醒", isOn: $health.sitRemind)
                SettingsDivider()
                SettingsStepperRow(title: "坐满多久", value: $health.sitMinutes, range: 15...180, step: 5) { "\($0) 分钟" }
                SettingToggle("离开电脑 5 分钟算起身过", detail: "键盘鼠标 5 分钟没动、或电脑睡眠过，就从头计时", isOn: $health.idleCountsAsStand)
            }

            SettingsSection("提醒时段") {
                SettingsRow("从") {
                    HStack(spacing: 8) {
                        Picker("", selection: $health.startHour) {
                            ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
                        }
                        .labelsHidden().fixedSize()
                        Text("到").foregroundStyle(SettingsPalette.secondary)
                        Picker("", selection: $health.endHour) {
                            ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                SettingsDivider()
                SettingToggle("午休免打扰", isOn: $health.lunchRest)
                if health.lunchRest {
                    SettingsRow("午休") {
                        HStack(spacing: 8) {
                            Picker("", selection: $health.lunchStart) {
                                ForEach(Self.halfHours, id: \.self) { Text(clock($0)).tag($0) }
                            }
                            .labelsHidden().fixedSize()
                            Text("到").foregroundStyle(SettingsPalette.secondary)
                            Picker("", selection: $health.lunchEnd) {
                                ForEach(Self.halfHours, id: \.self) { Text(clock($0)).tag($0) }
                            }
                            .labelsHidden().fixedSize()
                        }
                    }
                    .transition(.opacity)
                }
                SettingsDivider()
                SettingToggle("提醒提示音", detail: "岛上弹出喝水或久坐提醒时播放轻柔提示音", isOn: $health.playSound)
                SettingsHint("喝水和久坐提醒只在这个时段内弹出，起止相同表示全天。离开电脑时不弹，回来后再提醒。")
            }

            SettingsSection("岛上的「健康」页") {
                HStack {
                    SettingsHint("喝水和久坐在岛上是单独的「健康」页，可以在「页面管理」里调整顺序或隐藏。")
                    SettingsStateChip(on: prefs.isPageEnabled(.health))
                    if prefs.isPageEnabled(.health) {
                        Button("在岛上打开") { model.openPage(.health) }.fixedSize()
                    } else {
                        Button("开启") { prefs.setPage(.health, enabled: true) }.fixedSize()
                    }
                }
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: health.lunchRest)
    }
}

/// 「待办」设置页：完整列表、编辑、提醒开关、导入岛仔 Windows 版的 todo.txt。
struct TodoSettings: View {
    @ObservedObject var store: TodoStore
    @ObservedObject var editor: TodoEditor
    @ObservedObject var prefs: Preferences
    @ObservedObject var navigation: SettingsNavigation
    let model: IslandModel

    var body: some View {
        let today = DayKey.string(Date())
        SettingsStack {
            SettingsFeatureHeader(tab: .todo, prefs: prefs, model: model)

            SettingsSection("全部待办") {
                if store.items.isEmpty && !editor.isEditing {
                    SettingsHint("还没有待办。可以在这里添加，也可以在岛上的「待办」页点「加一个」。")
                }
                ForEach(store.displayOrder(today: today)) { item in
                    if editor.isEditing && editor.editingID == item.id {
                        TodoSettingsEditor(editor: editor)
                            .transition(.opacity)
                    } else {
                        TodoSettingsRow(item: item, today: today, store: store, editor: editor)
                    }
                    SettingsDivider()
                }
                if editor.isEditing && editor.editingID == nil {
                    TodoSettingsEditor(editor: editor)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                } else if !editor.isEditing {
                    HStack {
                        Button("添加待办…") {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { editor.beginNew() }
                        }
                        .buttonStyle(SettingsButtonStyle(prominent: true))
                        Spacer()
                        if store.items.contains(where: { !$0.isRepeating && $0.doneOn != nil }) {
                            Button("清除已完成") {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { store.clearCompleted() }
                            }
                        }
                    }
                }
            }

            SettingsSection("提醒") {
                SettingToggle("到时间在刘海处提醒", detail: "一次性待办到点提醒一次；每周重复的待办在选中的日子到点提醒，第二天自动变回未完成", isOn: $store.remindersEnabled)
            }

            SettingsSection("岛仔 Windows 版") {
                HStack {
                    SettingsHint("可以导入 Windows 版的 todo.txt（在 %APPDATA%\\Daozai 里），提醒时间和每周重复都会保留；同名待办不会重复导入。")
                    Button("导入 todo.txt…") { importLegacy() }.fixedSize()
                    Button("导出…") { exportLegacy() }.fixedSize()
                }
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: editor.isEditing)
    }

    private func importLegacy() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.allowsMultipleSelection = false
        panel.message = "选择岛仔 Windows 版的 todo.txt"
        guard panel.runModal() == .OK, let url = panel.url, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let count = store.importLegacy(text)
        let alert = NSAlert()
        alert.messageText = count > 0 ? "导入了 \(count) 条待办" : "没有新的待办可以导入"
        alert.runModal()
    }

    private func exportLegacy() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "todo.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? TodoStore.serializeLegacy(store.items).write(to: url, atomically: true, encoding: .utf8)
    }
}

private struct TodoSettingsRow: View {
    let item: TodoItem
    let today: String
    let store: TodoStore
    let editor: TodoEditor

    var body: some View {
        let done = item.done(for: today)
        HStack(spacing: 10) {
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { store.toggle(item.id, today: today) }
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(done ? SettingsPalette.green : SettingsPalette.hint)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .disabled(!item.scheduled(on: today))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.text)
                    .font(.system(size: 13))
                    .strikethrough(done)
                    .foregroundStyle(done ? SettingsPalette.hint : SettingsPalette.primary)
                let detail = [TodoRepeat.tag(item.repeatMask), item.reminderText.map { "提醒 \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsPalette.secondary)
                }
            }
            Spacer()
            Button("修改") {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { editor.begin(item) }
            }
            .disabled(editor.isEditing)
            Button(role: .destructive) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { store.delete(item.id) }
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
        }
    }
}

private struct TodoSettingsEditor: View {
    @ObservedObject var editor: TodoEditor

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsRow("内容") {
                TextField("", text: $editor.text, prompt: Text("要做什么？"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { editor.commit() } }
            }
            SettingsRow("每周重复") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        ForEach(0..<7, id: \.self) { index in
                            SettingsChip(title: "周" + TodoRepeat.names[index], on: editor.repeatMask & (1 << index) != 0) {
                                editor.toggleDay(index)
                            }
                        }
                    }
                    HStack(spacing: 6) {
                        SettingsChip(title: "每天", on: editor.repeatMask == TodoRepeat.all) { editor.setPreset(TodoRepeat.all) }
                        SettingsChip(title: "工作日", on: editor.repeatMask == TodoRepeat.workdays) { editor.setPreset(TodoRepeat.workdays) }
                        SettingsChip(title: "周末", on: editor.repeatMask == TodoRepeat.weekend) { editor.setPreset(TodoRepeat.weekend) }
                    }
                }
            }
            SettingsRow("提醒") {
                HStack(spacing: 10) {
                    SettingsSwitch(isOn: $editor.remind)
                    if editor.remind {
                        DatePicker("", selection: $editor.when, displayedComponents: editor.repeatMask != 0 ? [.hourAndMinute] : [.date, .hourAndMinute])
                            .labelsHidden()
                            .fixedSize()
                    }
                }
            }
            HStack {
                SettingsHint(editor.repeatMask != 0 ? "\(TodoRepeat.label(editor.repeatMask))显示，第二天自动变回未完成。" : "不重复的待办完成后保留，可以用「清除已完成」一次删掉。")
                Button("取消") { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { editor.cancel() } }.fixedSize()
                Button("保存") { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { editor.commit() } }
                    .buttonStyle(SettingsButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(editor.text.trimmingCharacters(in: .whitespaces).isEmpty)
                    .fixedSize()
            }
        }
        .padding(.vertical, 4)
    }
}

/// 「置物与剪贴板」设置页。
struct ShelfSettings: View {
    @ObservedObject var shelf: ShelfStore
    @ObservedObject var clipboard: ClipboardHistory
    @ObservedObject var prefs: Preferences
    let model: IslandModel

    var body: some View {
        SettingsStack {
            SettingsFeatureHeader(tab: .shelf, prefs: prefs, model: model)

            SettingsSection("置物架") {
                SettingsRow("现在") {
                    Text(shelf.items.isEmpty ? "空的" : "放着 \(shelf.items.count) 个文件")
                        .font(.system(size: 12.5))
                        .foregroundStyle(SettingsPalette.secondary)
                }
                HStack {
                    SettingsHint("把文件从访达拖到刘海上，小岛会直接展开到「置物」页，松手就放进去。只记位置、不复制文件，移除记录也不会删除原文件。点一下打开，右键可以在访达中显示或复制路径，也可以把它拖出去放到别的应用里。")
                    VStack(alignment: .trailing, spacing: 6) {
                        Button("选择文件…") { shelf.chooseFiles() }
                        Button("清空置物架") {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { shelf.clearAll() }
                        }
                        .disabled(shelf.items.isEmpty)
                    }
                    .fixedSize()
                }
            }

            SettingsSection("剪贴板") {
                SettingToggle("记录最近复制的文字", detail: "最近 \(ClipList.maxRecent) 条，另外可以固定 \(ClipList.maxPinned) 条常用内容；只记文字，图片和文件不记", isOn: $clipboard.enabled)
                SettingsDivider()
                SettingsRow("现在") {
                    let pinned = clipboard.list.items.filter { $0.pinned }.count
                    Text(clipboard.list.items.isEmpty ? "没有记录" : "\(clipboard.list.items.count) 条" + (pinned > 0 ? "，其中固定 \(pinned) 条" : ""))
                        .font(.system(size: 12.5))
                        .foregroundStyle(SettingsPalette.secondary)
                }
                HStack {
                    SettingsHint("记录只保存在本机，重新打开仍可查看。1Password、钥匙串等标记为敏感或临时的内容不会记录，岛仔复制的验证码也不会。")
                    VStack(alignment: .trailing, spacing: 6) {
                        Button("清空未固定的") {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { clipboard.clearRecent() }
                        }
                        .disabled(!clipboard.list.items.contains(where: { !$0.pinned }))
                        Button("全部清空") {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { clipboard.clearAll() }
                        }
                        .disabled(clipboard.list.items.isEmpty)
                    }
                    .fixedSize()
                }
            }
        }
    }
}
