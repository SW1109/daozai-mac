import Combine
import Foundation

/// 在岛上新建 / 修改日程的草稿。保存到系统「日历」（iCloud、Google 等账户会同步到其他设备）。
@MainActor
final class EventEditor: ObservableObject {
    @Published private(set) var isEditing = false
    @Published private(set) var editingID: String?
    @Published var title = ""
    @Published var location = ""
    @Published var allDay = false
    @Published var start = Date() {
        didSet {
            // 改开始时间时保持原来的时长，结束时间跟着走。
            guard start != oldValue else { return }
            let duration = end.timeIntervalSince(oldValue)
            end = start.addingTimeInterval(duration > 0 ? duration : 3600)
        }
    }
    @Published var end = Date().addingTimeInterval(3600)
    @Published var calendarID = ""
    /// 开始前多少分钟提醒；-1 = 不提醒。
    @Published var alarm = 15
    @Published private(set) var error: String?
    @Published private(set) var confirmingDelete = false
    @Published private(set) var focusRequest = 0

    static let alarmChoices: [(Int, String)] = [(-1, "不提醒"), (0, "开始时"), (5, "提前 5 分钟"), (10, "提前 10 分钟"),
                                                 (15, "提前 15 分钟"), (30, "提前 30 分钟"), (60, "提前 1 小时")]

    let service: CalendarService
    private var deleteWork: DispatchWorkItem?

    init(service: CalendarService) {
        self.service = service
    }

    static func alarmLabel(_ minutes: Int, allDay: Bool) -> String {
        if minutes < 0 { return "不提醒" }
        if allDay { return "当天 9:00" }
        return alarmChoices.first { $0.0 == minutes }?.1 ?? "提前 \(minutes) 分钟"
    }

    /// 在某天新建：今天从下一个半点开始，其他日子从 9:00 开始，默认一小时。
    func beginNew(on day: Date) {
        let c = MonthGrid.calendar
        let now = Date()
        let begin: Date
        if c.isDate(day, inSameDayAs: now) {
            let minute = c.component(.minute, from: now)
            let rounded = c.date(byAdding: .minute, value: minute < 30 ? 30 - minute : 60 - minute, to: now) ?? now
            begin = c.date(bySetting: .second, value: 0, of: rounded) ?? rounded
        } else {
            begin = c.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
        }
        editingID = nil
        title = ""
        location = ""
        allDay = false
        end = begin.addingTimeInterval(3600)
        start = begin
        end = begin.addingTimeInterval(3600)
        calendarID = service.newEventCalendarID
        alarm = service.defaultAlarm
        error = nil
        confirmingDelete = false
        isEditing = true
        focusRequest += 1
    }

    func begin(_ event: AgendaEvent) {
        editingID = event.eventID
        title = event.title == "（无标题）" ? "" : event.title
        location = event.location
        allDay = event.isAllDay
        end = event.end
        start = event.start
        end = event.isAllDay ? event.end.addingTimeInterval(-1) : event.end
        calendarID = event.calendarID
        alarm = event.alarmMinutes ?? -1
        error = nil
        confirmingDelete = false
        isEditing = true
        focusRequest += 1
    }

    var draft: EventDraft {
        EventDraft(id: editingID, title: title, location: location, allDay: allDay, start: start, end: end,
                   calendarID: calendarID, alarm: alarm < 0 ? nil : alarm)
    }

    /// 快捷设置持续时长（自动取消全天勾选，并按当前开始时间延后结束时间）。
    func setDuration(minutes: Int) {
        allDay = false
        end = start.addingTimeInterval(TimeInterval(minutes * 60))
    }

    /// 当前持续分钟数（非全天且有效时返回，供快捷时长按钮高亮）。
    var durationMinutes: Int? {
        guard !allDay else { return nil }
        let mins = Int((end.timeIntervalSince(start) / 60).rounded())
        return mins > 0 ? mins : nil
    }

    func commit() {
        do {
            try service.save(draft)
            let day = start
            finish()
            service.select(day)
        } catch let failure as CalendarError {
            error = failure.message
        } catch {
            self.error = error.localizedDescription
        }
    }

    func cancel() {
        guard isEditing else { return }
        finish()
    }

    /// 删除：第一次点进入确认，3 秒内再点才删。
    func deleteTapped() {
        guard let id = editingID else { return }
        if confirmingDelete {
            deleteWork?.cancel()
            do {
                try service.delete(id)
                finish()
            } catch let failure as CalendarError {
                error = failure.message
            } catch {
                self.error = error.localizedDescription
            }
            return
        }
        confirmingDelete = true
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.confirmingDelete = false }
        }
        deleteWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    private func finish() {
        isEditing = false
        editingID = nil
        error = nil
        confirmingDelete = false
    }
}
