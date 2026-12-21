import AppKit
import Combine
import Foundation

/// 本地日期键：yyyy-MM-dd / yyyy-MM-dd HH:mm（按本机时区）。待办的完成日期、提醒时间都用它，和岛仔 todo.txt 一致。
enum DayKey {
    private static func make(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current
        f.dateFormat = format
        return f
    }

    private static let day = make("yyyy-MM-dd")
    private static let minute = make("yyyy-MM-dd HH:mm")

    static func string(_ date: Date) -> String { day.string(from: date) }
    static func minuteString(_ date: Date) -> String { minute.string(from: date) }
    static func date(_ text: String) -> Date? { minute.date(from: text) ?? day.date(from: text) }

    /// 周一 = 0 … 周日 = 6。
    static func weekdayIndex(_ day: String) -> Int? {
        guard let date = self.day.date(from: String(day.prefix(10))) else { return nil }
        let weekday = Calendar(identifier: .gregorian).component(.weekday, from: date) // 1 = 周日
        return (weekday + 5) % 7
    }
}

/// 一条待办。字段与岛仔 `model::TodoItem` 一一对应。
struct TodoItem: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var text: String
    /// 一次性待办：完成日期；每周重复：最近一次完成的日期（只算当天）。
    var doneOn: String?
    /// 提醒时间 yyyy-MM-dd HH:mm；每周重复只用其中的时间。
    var due: String?
    var reminded: Bool = false
    /// 每周重复：bit0 = 周一 … bit6 = 周日；0 = 不重复。
    var repeatMask: Int = 0
    /// 每周重复：当天已提醒的日期，第二天自动重新提醒。
    var remindedOn: String?

    init(text: String, doneOn: String? = nil, due: String? = nil, reminded: Bool = false, repeatMask: Int = 0, remindedOn: String? = nil) {
        self.text = text
        self.doneOn = doneOn
        self.due = due
        self.reminded = reminded
        self.repeatMask = repeatMask & TodoRepeat.all
        self.remindedOn = remindedOn
    }

    var isRepeating: Bool { repeatMask & TodoRepeat.all != 0 }

    /// 这一天要不要做：一次性待办每天都显示；重复待办只在选中的星期几显示。
    func scheduled(on day: String) -> Bool {
        guard isRepeating else { return true }
        guard let index = DayKey.weekdayIndex(day) else { return false }
        return repeatMask & (1 << index) != 0
    }

    /// 今天是否已完成：重复待办第二天自动变回未完成。
    func done(for day: String) -> Bool {
        isRepeating ? doneOn == day : doneOn != nil
    }

    mutating func toggle(on day: String) {
        doneOn = done(for: day) ? nil : day
    }

    /// `now` 为 yyyy-MM-dd HH:mm。一次性待办按完整时间提醒一次；重复待办在每个选中的日子到点提醒一次。
    func reminderDue(now: String) -> Bool {
        guard let due else { return false }
        let today = String(now.prefix(10))
        if done(for: today) { return false }
        if !isRepeating { return !reminded && due <= now }
        guard due.count >= 16, now.count >= 16 else { return false }
        let at = String(due.dropFirst(11).prefix(5)), clock = String(now.dropFirst(11).prefix(5))
        return scheduled(on: today) && remindedOn != today && at <= clock
    }

    mutating func markReminded(now: String) {
        if isRepeating { remindedOn = String(now.prefix(10)) } else { reminded = true }
    }

    /// 提醒时间的说明：「工作日 09:00」「2026-11-27 18:30」。
    var reminderText: String? {
        guard let due else { return nil }
        if isRepeating { return "\(TodoRepeat.label(repeatMask)) \(due.dropFirst(11).prefix(5))" }
        return due
    }

    /// 列表里显示的短时间：今天只写时间，其他日子写「明天 9:00」「11月30日 9:00」。
    func shortDue(today: String) -> String? {
        guard let due, due.count >= 16 else { return nil }
        let time = String(due.dropFirst(11).prefix(5))
        if isRepeating { return time }
        let day = String(due.prefix(10))
        if day == today { return time }
        if let t = DayKey.date(today), DayKey.string(t.addingTimeInterval(86400)) == day { return "明天 \(time)" }
        let parts = day.split(separator: "-")
        guard parts.count == 3, let m = Int(parts[1]), let d = Int(parts[2]) else { return due }
        return "\(m)月\(d)日 \(time)"
    }
}

enum TodoRepeat {
    static let names = ["一", "二", "三", "四", "五", "六", "日"]
    static let all = 0b111_1111
    static let workdays = 0b001_1111
    static let weekend = 0b110_0000

    /// 「每天」「工作日」「周末」「每周一、三、五」。
    static func label(_ mask: Int) -> String {
        switch mask & all {
        case 0: return "不重复"
        case all: return "每天"
        case workdays: return "工作日"
        case weekend: return "周末"
        case let m: return "每周" + (0..<7).filter { m & (1 << $0) != 0 }.map { names[$0] }.joined(separator: "、")
        }
    }

    /// 列表里的短标签：「每天」「工作日」「周末」「周一三五」。
    static func tag(_ mask: Int) -> String {
        switch mask & all {
        case 0: return ""
        case all: return "每天"
        case workdays: return "工作日"
        case weekend: return "周末"
        case let m: return "周" + (0..<7).filter { m & (1 << $0) != 0 }.map { names[$0] }.joined()
        }
    }
}

/// 待办列表：保存在本机，到点在刘海处提醒。
@MainActor
final class TodoStore: ObservableObject {
enum TodoSortMode: String, CaseIterable, Identifiable {
    case manual
    case dueTime

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manual: return "原序"
        case .dueTime: return "按提醒"
        }
    }
}

    @Published private(set) var items: [TodoItem] = []
    /// 到时间在刘海处提醒。
    @Published var remindersEnabled: Bool = UserDefaults.standard.object(forKey: "todoReminders") as? Bool ?? true {
        didSet { UserDefaults.standard.set(remindersEnabled, forKey: "todoReminders") }
    }
    /// 待办排序方式：原序（支持手动上移/下移/置顶）或按提醒时间升序。
    @Published var sortMode: TodoSortMode = TodoSortMode(rawValue: UserDefaults.standard.string(forKey: "todoSortMode") ?? "") ?? .manual {
        didSet { UserDefaults.standard.set(sortMode.rawValue, forKey: "todoSortMode") }
    }

    var onDue: ((TodoItem) -> Void)?
    private var timer: Timer?

    static var fileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("io.github.daozai.mac", isDirectory: true).appendingPathComponent("todos.json")
    }

    func start() {
        if let url = Self.fileURL, let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode([TodoItem].self, from: data) {
            items = saved
        }
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkReminders() }
        }
        timer.tolerance = 3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        checkReminders()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - 修改

    @discardableResult
    func add(_ text: String, due: String? = nil, repeatMask: Int = 0) -> TodoItem? {
        let clean = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        var item = TodoItem(text: clean, due: due, repeatMask: repeatMask)
        // 新建时提醒时间已经过了：不补提醒。
        if let due, !item.isRepeating, due <= DayKey.minuteString(Date()) { item.reminded = true }
        if item.isRepeating, let due, String(due.dropFirst(11).prefix(5)) <= String(DayKey.minuteString(Date()).dropFirst(11).prefix(5)) {
            item.remindedOn = DayKey.string(Date())
        }
        items.insert(item, at: 0)
        save()
        return item
    }

    func update(_ id: String, text: String, due: String?, repeatMask: Int) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let clean = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            delete(id)
            return
        }
        var item = items[index]
        let timingChanged = item.due != due || item.repeatMask != repeatMask & TodoRepeat.all
        item.text = clean
        item.due = due
        item.repeatMask = repeatMask & TodoRepeat.all
        if timingChanged {
            let now = DayKey.minuteString(Date())
            item.reminded = !item.isRepeating && (due.map { $0 <= now } ?? false)
            item.remindedOn = nil
            if item.isRepeating, let due, String(due.dropFirst(11).prefix(5)) <= String(now.dropFirst(11).prefix(5)) {
                item.remindedOn = String(now.prefix(10))
            }
        }
        items[index] = item
        save()
    }

    func toggle(_ id: String, today: String = DayKey.string(Date())) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].toggle(on: today)
        save()
    }

    func delete(_ id: String) {
        items.removeAll { $0.id == id }
        save()
    }

    /// 清除已完成的一次性待办（重复待办保留）。
    func clearCompleted() {
        items.removeAll { !$0.isRepeating && $0.doneOn != nil }
        save()
    }

    func move(_ id: String, offset: Int) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(index + offset, 0), items.count - 1)
        guard target != index else { return }
        let moved = items.remove(at: index)
        items.insert(moved, at: target)
        save()
    }

    func moveToTop(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }), index > 0 else { return }
        let moved = items.remove(at: index)
        items.insert(moved, at: 0)
        save()
    }

    func clearReminder(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].due = nil
        items[index].reminded = false
        items[index].remindedOn = nil
        save()
    }

    func copyText(_ item: TodoItem) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(item.text, forType: .string)
    }

    func item(_ id: String) -> TodoItem? { items.first { $0.id == id } }

    // MARK: - 显示

    /// 今天要做的待办中（已完成, 总数）。
    func progress(today: String) -> (done: Int, total: Int) {
        let scheduled = items.filter { $0.scheduled(on: today) }
        return (scheduled.filter { $0.done(for: today) }.count, scheduled.count)
    }

    /// 今天未完成在前，其他日子的重复待办其次，已完成沉底；按提醒时间模式时有提醒的按时间升序。
    func displayOrder(today: String) -> [TodoItem] {
        Self.ordered(items, today: today, sortMode: sortMode)
    }

    static func ordered(_ items: [TodoItem], today: String, sortMode: TodoSortMode = .manual) -> [TodoItem] {
        items.enumerated().sorted { a, b in
            let doneA = a.element.done(for: today) ? 1 : 0
            let doneB = b.element.done(for: today) ? 1 : 0
            if doneA != doneB { return doneA < doneB }
            if sortMode == .dueTime {
                let timeA = a.element.due.flatMap(DayKey.date)
                let timeB = b.element.due.flatMap(DayKey.date)
                switch (timeA, timeB) {
                case let (da?, db?):
                    if da != db { return da < db }
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    break
                }
            }
            let ka = (a.element.scheduled(on: today) ? 0 : 1, a.offset)
            let kb = (b.element.scheduled(on: today) ? 0 : 1, b.offset)
            return ka < kb
        }.map { $0.element }
    }

    // MARK: - 提醒

    private func checkReminders() {
        guard remindersEnabled else { return }
        let now = DayKey.minuteString(Date())
        var fired: [TodoItem] = []
        for index in items.indices where items[index].reminderDue(now: now) {
            items[index].markReminded(now: now)
            fired.append(items[index])
        }
        guard !fired.isEmpty else { return }
        save()
        fired.forEach { onDue?($0) }
    }

    // MARK: - 保存

    private func save() {
        guard let url = Self.fileURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: url, options: .atomic) }
    }

    // MARK: - 岛仔 Windows 版 todo.txt

    /// 导入岛仔的 todo.txt（追加，不覆盖已有待办）。返回导入条数。
    @discardableResult
    func importLegacy(_ text: String) -> Int {
        let imported = Self.parseLegacy(text)
        let existing = Set(items.map { $0.text })
        let fresh = imported.filter { !existing.contains($0.text) }
        items.append(contentsOf: fresh)
        save()
        return fresh.count
    }

    /// 移植自岛仔 `TodoList::parse`：`<x|o|r位掩码>|<完成日期或 ->|[@due:<时间>|<已提醒>|]正文`，也接受纯文本行。
    static func parseLegacy(_ text: String) -> [TodoItem] {
        var list: [TodoItem] = []
        for line in text.components(separatedBy: .newlines) {
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            guard line.contains("|") else {
                list.append(TodoItem(text: line.trimmingCharacters(in: .whitespaces)))
                continue
            }
            let parts = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            let flag = parts.count > 0 ? parts[0] : "o"
            let when = parts.count > 1 ? parts[1] : "-"
            let raw = (parts.count > 2 ? parts[2] : "").trimmingCharacters(in: .whitespaces)
            let repeatMask = flag.hasPrefix("r") ? (Int(flag.dropFirst()) ?? 0) & TodoRepeat.all : 0
            var due: String?
            var remindedField = "0"
            var body = raw
            if raw.hasPrefix("@due:") {
                let fields = raw.dropFirst(5).split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
                due = fields.count > 0 ? fields[0] : ""
                remindedField = fields.count > 1 ? fields[1] : "0"
                body = fields.count > 2 ? fields[2] : ""
            }
            if body.isEmpty { continue }
            let done = (flag == "x" || repeatMask != 0) && when != "-"
            list.append(TodoItem(
                text: body, doneOn: done ? when : nil, due: due,
                reminded: repeatMask == 0 && remindedField == "1",
                repeatMask: repeatMask,
                remindedOn: repeatMask != 0 && remindedField.count == 10 ? remindedField : nil
            ))
        }
        return list
    }

    /// 移植自岛仔 `TodoList::serialize`，导出给 Windows 版用。
    static func serializeLegacy(_ items: [TodoItem]) -> String {
        items.map { item in
            let state = item.isRepeating ? "r\(item.repeatMask & TodoRepeat.all)|\(item.doneOn ?? "-")" : (item.doneOn.map { "x|\($0)" } ?? "o|-")
            let text = item.text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
            let reminded = item.isRepeating ? (item.remindedOn ?? "0") : (item.reminded ? "1" : "0")
            if let due = item.due { return "\(state)|@due:\(due)|\(reminded)|\(text)\n" }
            return "\(state)|\(text)\n"
        }.joined()
    }
}

/// 新建 / 编辑待办的草稿。岛上和设置窗口各用一份。
@MainActor
final class TodoEditor: ObservableObject {
    @Published private(set) var isEditing = false
    /// 正在编辑的待办；新建时为空。
    @Published private(set) var editingID: String?
    @Published var text = ""
    @Published var remind = false
    @Published var when = Date()
    @Published var repeatMask = 0
    /// 每次加一，输入框据此重新获得焦点。
    @Published private(set) var focusRequest = 0

    private let store: TodoStore

    init(store: TodoStore) {
        self.store = store
    }

    func beginNew() {
        editingID = nil
        text = ""
        remind = false
        repeatMask = 0
        // 默认提醒时间：一小时后的整点。
        let next = Date().addingTimeInterval(3600)
        when = Calendar.current.date(bySetting: .minute, value: 0, of: next) ?? next
        isEditing = true
        focusRequest += 1
    }

    func begin(_ item: TodoItem) {
        editingID = item.id
        text = item.text
        repeatMask = item.repeatMask
        remind = item.due != nil
        if let due = item.due, let date = DayKey.date(due) {
            when = date
        } else {
            let next = Date().addingTimeInterval(3600)
            when = Calendar.current.date(bySetting: .minute, value: 0, of: next) ?? next
        }
        isEditing = true
        focusRequest += 1
    }

    func toggleDay(_ index: Int) {
        repeatMask ^= 1 << index
    }

    func setPreset(_ mask: Int) {
        repeatMask = repeatMask == mask ? 0 : mask
    }

    var dueString: String? {
        guard remind else { return nil }
        if repeatMask != 0 {
            // 重复待办只用时间；日期写今天，和岛仔一致。
            let time = String(DayKey.minuteString(when).dropFirst(11))
            return "\(DayKey.string(Date())) \(time)"
        }
        return DayKey.minuteString(when)
    }

    func commit() {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = editingID {
            store.update(id, text: clean, due: dueString, repeatMask: repeatMask)
        } else if !clean.isEmpty {
            store.add(clean, due: dueString, repeatMask: repeatMask)
        }
        finish()
    }

    func cancel() {
        guard isEditing else { return }
        finish()
    }

    func deleteEditing() {
        if let id = editingID { store.delete(id) }
        finish()
    }

    private func finish() {
        isEditing = false
        editingID = nil
        text = ""
    }
}
