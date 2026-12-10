import AppKit
import SwiftUI

extension Notification.Name {
    /// 从小岛里打开设置窗口（AppDelegate 负责响应）。
    static let daozaiOpenSettings = Notification.Name("daozai.openSettings")
}

/// 展开后的「日程」页：左边月历（有日程的日子带彩点），右边选中那天的日程；可以直接在岛上新建、修改。
/// 日程来自系统「日历」，新建的也存进系统日历。
struct AgendaPage: View {
    @ObservedObject var calendar: CalendarService
    @ObservedObject var editor: EventEditor
    /// 不在父级订阅每秒时钟，避免编辑日程时里面的下拉菜单和日期选择器每秒被重置。
    let clock: ClockService

    var body: some View {
        switch calendar.access {
        case .granted:
            ZStack {
                if editor.isEditing {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.ink.opacity(0.06))
                        EventIslandEditor(editor: editor, calendar: calendar)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 9)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        MonthGridView(calendar: calendar, clock: clock)
                            .frame(width: 228)
                        DayAgenda(calendar: calendar, editor: editor, clock: clock)
                    }
                    .transition(.opacity)
                }
            }
            .animation(Motion.page, value: editor.isEditing)
        case .notDetermined:
            message(symbol: "calendar", title: "显示系统「日历」里的日程", detail: "iCloud、Google、Exchange 等账户都会显示", button: ("允许访问日历", { calendar.requestAccess() }))
        case .denied, .writeOnly:
            message(symbol: "calendar.badge.exclamationmark", title: "没有日历读取权限", detail: "请在「系统设置 → 隐私与安全性 → 日历」里允许", button: ("打开系统设置", { CalendarService.openPrivacySettings() }))
        }
    }

    private func message(symbol: String, title: String, detail: String, button: (String, () -> Void)) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.ink.opacity(0.5))
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(Color.ink.opacity(0.5))
            Button(button.0, action: button.1)
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.ink.opacity(0.14)))
        }
    }
}

/// 月历：标题和翻月按钮、星期、6 × 7 的日期格。
struct MonthGridView: View {
    @ObservedObject var calendar: CalendarService
    let clock: ClockService

    private static let weekdays = ["一", "二", "三", "四", "五", "六", "日"]
    private static let accent = Color(red: 0.94, green: 0.54, blue: 0.14)

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = context.date
            let c = MonthGrid.calendar
            let comps = c.dateComponents([.year, .month], from: calendar.month)
            let isCurrentMonth = c.isDate(calendar.month, equalTo: now, toGranularity: .month)
            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    Text("\(String(comps.year ?? 0))年\(comps.month ?? 0)月")
                        .font(.system(size: 13.5, weight: .bold))
                        .contentTransition(.numericText())
                    Spacer()
                    if !isCurrentMonth {
                        Button("今天") { withAnimation(Motion.page) { calendar.showToday() } }
                            .buttonStyle(.plain)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 7)
                            .frame(height: 18)
                            .background(Capsule().fill(Color.ink.opacity(0.12)))
                            .transition(.opacity)
                    }
                    monthButton("chevron.left", -1)
                    monthButton("chevron.right", 1)
                }
                .frame(height: 22)
                HStack(spacing: 0) {
                    ForEach(Self.weekdays, id: \.self) { day in
                        Text(day)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.ink.opacity(day == "六" || day == "日" ? 0.35 : 0.55))
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.bottom, 1)
                ZStack {
                    grid(now: now)
                        .id(DayKey.string(calendar.month))
                        .transition(.asymmetric(
                            insertion: AnyTransition.opacity.combined(with: .offset(x: 24 * CGFloat(calendar.monthDirection))),
                            removal: AnyTransition.opacity.combined(with: .offset(x: -16 * CGFloat(calendar.monthDirection)))
                        ))
                }
                .clipped()
            }
            .animation(Motion.page, value: calendar.month)
            .foregroundStyle(Color.ink)
        }
    }

    private func grid(now: Date) -> some View {
        let days = MonthGrid.days(for: calendar.month)
        let c = MonthGrid.calendar
        return VStack(spacing: 2) {
            ForEach(0..<6, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        let index = row * 7 + column
                        if index < days.count {
                            cell(days[index], inMonth: c.isDate(days[index], equalTo: calendar.month, toGranularity: .month), now: now)
                        }
                    }
                }
            }
        }
    }

    private func cell(_ day: Date, inMonth: Bool, now: Date) -> some View {
        let c = MonthGrid.calendar
        let selected = c.isDate(day, inSameDayAs: calendar.selectedDay)
        let today = c.isDate(day, inSameDayAs: now)
        let colors = Array(uniqueColors(calendar.events(on: day)).prefix(3))
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { calendar.select(day) }
        } label: {
            VStack(spacing: 2) {
                Text("\(c.component(.day, from: day))")
                    .font(.system(size: 12, weight: today || selected ? .bold : .medium))
                    .monospacedDigit()
                    .foregroundStyle(selected ? Color.paper : (today ? Self.accent : Color.ink.opacity(inMonth ? 0.90 : 0.28)))
                    .frame(width: 24, height: 17)
                    .background(
                        Capsule().fill(selected ? (today ? Self.accent : Color.ink) : Color.clear)
                    )
                HStack(spacing: 2) {
                    ForEach(colors.indices, id: \.self) { index in
                        Circle().fill(colors[index]).frame(width: 3.5, height: 3.5)
                    }
                }
                .frame(height: 4)
                .opacity(inMonth ? 1 : 0.4)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 24.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }

    private func uniqueColors(_ events: [AgendaEvent]) -> [Color] {
        var seen: [String] = []
        var colors: [Color] = []
        for event in events where !seen.contains(event.calendarID) {
            seen.append(event.calendarID)
            colors.append(event.color)
        }
        return colors
    }

    private func monthButton(_ symbol: String, _ offset: Int) -> some View {
        Button {
            withAnimation(Motion.page) { calendar.showMonth(offset: offset) }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 22, height: 20)
                .background(Circle().fill(Color.ink.opacity(0.08)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .help(offset < 0 ? "上个月" : "下个月")
    }
}

/// 选中那天的日程：标题（日期、农历、节气）、新建按钮和列表。
struct DayAgenda: View {
    @ObservedObject var calendar: CalendarService
    let editor: EventEditor
    let clock: ClockService

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = context.date
            let day = calendar.selectedDay
            let events = calendar.events(on: day)
            let lunar = LunarCache.shared.info(for: day)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title(day, now: now))
                            .font(.system(size: 13, weight: .bold))
                        HStack(spacing: 4) {
                            if let lunar {
                                Text("农历\(lunar.label)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Color.ink.opacity(0.5))
                                if let term = lunar.solarTerm {
                                    Text(term)
                                        .font(.system(size: 9, weight: .semibold))
                                        .padding(.horizontal, 5)
                                        .frame(height: 14)
                                        .background(Capsule().fill(Color.green.opacity(0.28)))
                                }
                            }
                        }
                    }
                    .id(DayKey.string(day))
                    .transition(.opacity)
                    Spacer()
                    Button {
                        withAnimation(Motion.page) { editor.beginNew(on: day) }
                    } label: {
                        Label("新建", systemImage: "plus")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(Capsule().fill(Color.ink.opacity(0.14)))
                    }
                    .buttonStyle(PressScaleStyle())
                    .help("在这一天新建日程（存到系统「日历」）")
                }
                .animation(.easeOut(duration: 0.18), value: DayKey.string(day))

            if events.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "calendar.badge.checkmark")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Color.ink.opacity(0.35))
                    Text("这一天没有日程")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.ink.opacity(0.45))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(events) { event in
                            Button {
                                if event.editable {
                                    withAnimation(Motion.page) { editor.begin(event) }
                                } else {
                                    calendar.openCalendarApp(at: event)
                                }
                            } label: {
                                AgendaRow(event: event, now: now, day: day)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(event.editable ? "点按修改" : (event.recurring ? "重复日程请在「日历」里修改，点按打开「日历」" : "这个日历不能修改，点按打开「日历」"))
                        }
                    }
                    .padding(.bottom, 4)
                }
                .transition(.opacity)
            }
            }
            .animation(.easeOut(duration: 0.18), value: events.map { $0.id })
            .foregroundStyle(Color.ink)
        }
    }

    private func title(_ day: Date, now: Date) -> String {
        let c = MonthGrid.calendar
        let base = Formatters.monthDayWeek.string(from: day)
        if c.isDate(day, inSameDayAs: now) { return "今天 · " + base }
        if let tomorrow = c.date(byAdding: .day, value: 1, to: now), c.isDate(day, inSameDayAs: tomorrow) { return "明天 · " + base }
        if let yesterday = c.date(byAdding: .day, value: -1, to: now), c.isDate(day, inSameDayAs: yesterday) { return "昨天 · " + base }
        return base
    }
}

/// 全宽沉浸式日程编辑卡片：宽敞多行折行标题（支持 ⌘C/⌘V/⌘X/⌘A/⌘Z）、地点/会议链接输入与快捷时长。
struct EventIslandEditor: View {
    @ObservedObject var editor: EventEditor
    let calendar: CalendarService

    private static let orange = Color(red: 0.94, green: 0.54, blue: 0.14)

    var body: some View {
        let calendars = calendar.writableCalendars
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: editor.editingID == nil ? "calendar.badge.plus" : "pencil.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Self.orange)
                Text(editor.editingID == nil ? "新建日程" : "编辑日程")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("回车保存 · ⌘C/⌘V 编辑 · Esc 取消")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.ink.opacity(0.42))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if editor.editingID != nil {
                    Button(editor.confirmingDelete ? "再点一次删除" : "删除") {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { editor.deleteTapped() }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.red.opacity(0.9))
                }
            }

            IslandTextEditor(
                text: $editor.title,
                placeholder: "输入日程标题，支持多行折行与 ⌘V 粘贴…",
                focusRequest: editor.focusRequest,
                fontSize: 13.5,
                onSubmit: { withAnimation(Motion.page) { editor.commit() } },
                onCancel: { withAnimation(Motion.page) { editor.cancel() } }
            )
            .frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.ink.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Self.orange.opacity(0.65), lineWidth: 1))

            HStack(spacing: 6) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.ink.opacity(0.5))
                IslandTextField(
                    text: $editor.location,
                    placeholder: "地点或线上会议链接（可选，粘贴链接后支持一键入会）",
                    focusRequest: 0,
                    fontSize: 11.5,
                    onSubmit: { withAnimation(Motion.page) { editor.commit() } },
                    onCancel: { withAnimation(Motion.page) { editor.cancel() } }
                )
                .frame(height: 18)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.ink.opacity(0.07)))

            HStack(spacing: 6) {
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { editor.allDay.toggle() }
                } label: {
                    Label("全天", systemImage: editor.allDay ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(editor.allDay ? Self.orange : Color.ink.opacity(0.65))
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Capsule().fill(Color.ink.opacity(editor.allDay ? 0.14 : 0.07)))
                }
                .buttonStyle(PressScaleStyle())
                DatePicker("", selection: $editor.start, displayedComponents: editor.allDay ? [.date] : [.date, .hourAndMinute])
                    .labelsHidden()
                    .datePickerStyle(.field)
                    .controlSize(.small)
                    .fixedSize()
                Text("到")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.ink.opacity(0.5))
                DatePicker("", selection: $editor.end, displayedComponents: editor.allDay ? [.date] : [.date, .hourAndMinute])
                    .labelsHidden()
                    .datePickerStyle(.field)
                    .controlSize(.small)
                    .fixedSize()
                if !editor.allDay {
                    durationChip("30分", minutes: 30)
                    durationChip("1小时", minutes: 60)
                    durationChip("2小时", minutes: 120)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                Menu {
                    ForEach(calendars.indices, id: \.self) { index in
                        let item = calendars[index]
                        Button(item.title) { editor.calendarID = item.id }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(calendars.first { $0.id == editor.calendarID }?.color ?? Color.gray)
                            .frame(width: 7, height: 7)
                        Text(calendars.first { $0.id == editor.calendarID }?.title ?? "选择日历")
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("存到哪个日历")
                Menu {
                    ForEach(EventEditor.alarmChoices.indices, id: \.self) { index in
                        let choice = EventEditor.alarmChoices[index]
                        Button(choice.0 >= 0 && editor.allDay ? (choice.0 == 0 ? "当天 9:00" : choice.1) : choice.1) { editor.alarm = choice.0 }
                    }
                } label: {
                    Label(EventEditor.alarmLabel(editor.alarm, allDay: editor.allDay), systemImage: editor.alarm < 0 ? "bell.slash" : "bell")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("提醒")

                if let error = editor.error {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .transition(.opacity)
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
                        .background(Capsule().fill(Self.orange))
                }
                .buttonStyle(PressScaleStyle())
            }
            .animation(.easeOut(duration: 0.2), value: editor.error)
        }
        .foregroundStyle(Color.ink)
    }

    private func durationChip(_ title: String, minutes: Int) -> some View {
        let active = editor.durationMinutes == minutes
        return Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) { editor.setDuration(minutes: minutes) }
        } label: {
            Text(title)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(active ? Color.white : Color.ink.opacity(0.68))
                .padding(.horizontal, 6)
                .frame(height: 20)
                .background(Capsule().fill(active ? Self.orange : Color.ink.opacity(0.08)))
        }
        .buttonStyle(PressScaleStyle())
    }
}

struct AgendaRow: View {
    let event: AgendaEvent
    let now: Date
    var day: Date? = nil

    var body: some View {
        let ongoing = event.isOngoing(at: now)
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(event.color)
                .frame(width: 3, height: 26)

            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(subtitle(ongoing: ongoing))
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(ongoing ? Color.green : Color.ink.opacity(0.5))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            if let url = event.meetingURL {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Text("加入")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .foregroundStyle(Color.white)
                        .background(Capsule().fill(Color.green.opacity(ongoing ? 0.85 : 0.35)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.ink.opacity(ongoing ? 0.1 : 0.04)))
    }

    private func subtitle(ongoing: Bool) -> String {
        let time: String
        if let day {
            time = MonthGrid.timeText(event, on: day)
        } else if event.isAllDay {
            time = "全天"
        } else {
            time = "\(Formatters.time.string(from: event.start))–\(Formatters.time.string(from: event.end))"
        }
        var parts = [ongoing && !event.isAllDay ? "进行中 · \(time)" : time]
        if !event.location.isEmpty, event.meetingURL == nil || !event.location.hasPrefix("http") {
            parts.append(event.location)
        }
        return parts.joined(separator: " · ")
    }
}
