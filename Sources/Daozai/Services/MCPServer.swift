import Foundation
import Network

/// 本地 MCP 服务端（仅监听 127.0.0.1，支持 HTTP POST `/mcp`、健康检查 `/health` 与 `--mcp-stdio` 桥接）。
/// 提供待办、日程、专注计时与小岛状态 6 项只读/受控操作工具，零第三方依赖。
@MainActor
final class MCPServer: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var lastError: String?
    @Published private(set) var requestCount = 0
    @Published private(set) var activePort: Int = 18421

    private weak var model: IslandModel?
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "io.github.daozai.mac.mcp")

    nonisolated static let defaultPort = 18421
    nonisolated static let portDefaultsKey = "mcpPort"

    init(model: IslandModel) {
        self.model = model
    }

    func apply(enabled: Bool, port: Int) {
        let clamped = Self.clampPort(port)
        if !enabled {
            stop()
            return
        }
        if isRunning && activePort == clamped {
            return
        }
        start(port: clamped)
    }

    nonisolated static func clampPort(_ port: Int) -> Int {
        min(max(port, 1024), 65535)
    }

    func start(port: Int) {
        stop()
        let clamped = Self.clampPort(port)
        activePort = clamped
        lastError = nil

        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamped)) else {
            lastError = "端口号无效：\(clamped)"
            return
        }

        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)

        do {
            let newListener = try NWListener(using: params)
            newListener.stateUpdateHandler = { [weak self] state in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.listener === newListener else { return }
                        switch state {
                        case .ready:
                            self.isRunning = true
                            self.lastError = nil
                        case .failed(let error):
                            self.isRunning = false
                            self.lastError = "启动失败：\(error.localizedDescription)"
                        case .cancelled:
                            self.isRunning = false
                        default:
                            break
                        }
                    }
                }
            }
            newListener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }
            listener = newListener
            newListener.start(queue: queue)
        } catch {
            isRunning = false
            lastError = "启动失败：\(error.localizedDescription)"
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    // MARK: - 连接与 HTTP/1.1 解析

    private nonisolated func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(connection, buffer: Data())
    }

    private nonisolated func receiveRequest(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] chunk, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var next = buffer
            if let chunk { next.append(chunk) }

            if let parsed = Self.parseHTTPRequest(next) {
                self.dispatchHTTPRequest(parsed, on: connection)
                return
            }

            if isComplete || error != nil || next.count > 2 * 1024 * 1024 {
                Self.sendHTTP(connection, status: "400 Bad Request", body: Data(#"{"error":"invalid http request"}"#.utf8))
                return
            }
            self.receiveRequest(connection, buffer: next)
        }
    }

    struct HTTPRequest {
        var method: String
        var path: String
        var body: Data
    }

    nonisolated static func parseHTTPRequest(_ data: Data) -> HTTPRequest? {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEnd = data.range(of: separator) else { return nil }
        let headerData = data[..<headerEnd.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let rawPath = String(parts[1])
        let path = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath

        var contentLength = 0
        for line in lines.dropFirst() {
            let kv = line.split(separator: ":", maxSplits: 1)
            if kv.count == 2 && kv[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                contentLength = Int(kv[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }

        let bodyStart = headerEnd.upperBound
        let available = data.count - bodyStart
        if available < contentLength {
            return nil
        }
        let body = contentLength > 0 ? data[bodyStart..<(bodyStart + contentLength)] : Data()
        return HTTPRequest(method: method, path: path, body: Data(body))
    }

    private nonisolated func dispatchHTTPRequest(_ request: HTTPRequest, on connection: NWConnection) {
        if request.method == "GET" && request.path == "/health" {
            let payload = Data(#"{"ok":true,"server":"daozai-mac"}"#.utf8)
            Self.sendHTTP(connection, status: "200 OK", body: payload)
            return
        }
        if request.method == "OPTIONS" {
            Self.sendHTTP(connection, status: "204 No Content", body: Data())
            return
        }
        guard request.method == "POST" && request.path == "/mcp" else {
            Self.sendHTTP(connection, status: "404 Not Found", body: Data(#"{"error":"not found"}"#.utf8))
            return
        }

        Task { @MainActor [weak self] in
            guard let self else {
                Self.sendHTTP(connection, status: "503 Service Unavailable", body: Data(#"{"error":"server stopped"}"#.utf8))
                return
            }
            self.requestCount += 1
            let result = Self.handleJSONRPC(request.body) { name, args in
                self.executeTool(name: name, arguments: args)
            }
            if let data = result {
                Self.sendHTTP(connection, status: "200 OK", body: data)
            } else {
                Self.sendHTTP(connection, status: "202 Accepted", body: Data())
            }
        }
    }

    private nonisolated static func sendHTTP(_ connection: NWConnection, status: String, body: Data) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: application/json; charset=utf-8\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Connection: close\r\n\r\n"
        var packet = Data(header.utf8)
        packet.append(body)
        connection.send(content: packet, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: - JSON-RPC 2.0 调度（纯静态方法便于自测）

    static let toolDefinitions: [[String: Any]] = [
        [
            "name": "list_todos",
            "description": "获取岛仔中的待办列表（包括今日进度与各条目状态）。",
            "inputSchema": [
                "type": "object",
                "properties": [:],
            ],
        ],
        [
            "name": "add_todo",
            "description": "向岛仔添加一条新待办。",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "text": ["type": "string", "description": "待办内容（必填）"],
                    "due": ["type": "string", "description": "可选提醒时间，格式 yyyy-MM-dd HH:mm"],
                    "repeat_days": ["type": "string", "enum": ["daily", "weekdays", "weekends"], "description": "可选重复规则"],
                ],
                "required": ["text"],
            ],
        ],
        [
            "name": "toggle_todo",
            "description": "按 id 或关键词切换某条待办的完成状态。",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "id": ["type": "string", "description": "待办 ID"],
                    "query": ["type": "string", "description": "待办标题关键词"],
                ],
            ],
        ],
        [
            "name": "list_events",
            "description": "获取系统日历中接下来若干天的日程列表。",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "days": ["type": "integer", "description": "查询天数（默认 2，范围 1–14）"],
                ],
            ],
        ],
        [
            "name": "control_focus",
            "description": "查看或控制岛仔番茄专注计时器（status / start / pause / reset / extend）。",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": ["type": "string", "enum": ["status", "start", "pause", "reset", "extend"]],
                    "minutes": ["type": "integer", "description": "extend 时延长的分钟数，默认 5"],
                ],
                "required": ["action"],
            ],
        ],
        [
            "name": "get_island_status",
            "description": "获取岛仔当前状态摘要（音乐播放、专注倒计时、待办与饮水进度、系统负载）。",
            "inputSchema": [
                "type": "object",
                "properties": [:],
            ],
        ],
    ]

    static func handleJSONRPC(_ body: Data, executor: (String, [String: Any]) -> (text: String, isError: Bool)) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            return jsonData([
                "jsonrpc": "2.0",
                "id": NSNull(),
                "error": ["code": -32700, "message": "无效的 JSON 请求"],
            ])
        }

        let id = object["id"]
        guard let method = object["method"] as? String else {
            return jsonData([
                "jsonrpc": "2.0",
                "id": id ?? NSNull(),
                "error": ["code": -32600, "message": "缺少 method 字段"],
            ])
        }

        if method == "notifications/initialized" || id == nil {
            return nil
        }

        let responseID = id ?? NSNull()
        switch method {
        case "initialize":
            return jsonData([
                "jsonrpc": "2.0",
                "id": responseID,
                "result": [
                    "protocolVersion": "2024-11-05",
                    "capabilities": ["tools": [:]],
                    "serverInfo": ["name": "daozai-mac", "version": AppInfo.version],
                ],
            ])
        case "ping":
            return jsonData(["jsonrpc": "2.0", "id": responseID, "result": [:]])
        case "tools/list":
            return jsonData([
                "jsonrpc": "2.0",
                "id": responseID,
                "result": ["tools": toolDefinitions],
            ])
        case "tools/call":
            let params = object["params"] as? [String: Any] ?? [:]
            guard let name = params["name"] as? String else {
                return jsonData([
                    "jsonrpc": "2.0",
                    "id": responseID,
                    "error": ["code": -32602, "message": "tools/call 缺少工具名 name"],
                ])
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            let result = executor(name, args)
            return jsonData([
                "jsonrpc": "2.0",
                "id": responseID,
                "result": [
                    "content": [["type": "text", "text": result.text]],
                    "isError": result.isError,
                ],
            ])
        default:
            return jsonData([
                "jsonrpc": "2.0",
                "id": responseID,
                "error": ["code": -32601, "message": "不支持的方法：\(method)"],
            ])
        }
    }

    private static func jsonData(_ dict: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: dict, options: [])) ?? Data(#"{"jsonrpc":"2.0","error":{"code":-32603,"message":"serialization failed"}}"#.utf8)
    }

    // MARK: - 工具实现

    private func executeTool(name: String, arguments: [String: Any]) -> (text: String, isError: Bool) {
        guard let model else { return ("岛仔实例不可用", true) }
        let today = DayKey.string(Date())

        switch name {
        case "list_todos":
            let items = model.todos.displayOrder(today: today)
            let progress = model.todos.progress(today: today)
            let list: [[String: Any]] = items.map { item in
                [
                    "id": item.id,
                    "text": item.text,
                    "done": item.done(for: today),
                    "due": item.due ?? "",
                    "repeat": TodoRepeat.label(item.repeatMask),
                ]
            }
            let payload: [String: Any] = ["today": today, "done": progress.done, "total": progress.total, "items": list]
            return (Self.prettyJSON(payload), false)

        case "add_todo":
            guard let text = arguments["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return ("参数 text 不能为空", true)
            }
            let due = (arguments["due"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let repeatMask: Int
            switch (arguments["repeat_days"] as? String)?.lowercased() {
            case "daily": repeatMask = TodoRepeat.all
            case "weekdays": repeatMask = TodoRepeat.workdays
            case "weekends": repeatMask = TodoRepeat.weekend
            default: repeatMask = 0
            }
            guard let created = model.todos.add(text, due: (due?.isEmpty == false ? due : nil), repeatMask: repeatMask) else {
                return ("添加待办失败", true)
            }
            return (Self.prettyJSON(["added": true, "id": created.id, "text": created.text, "due": created.due ?? ""]), false)

        case "toggle_todo":
            let targetID = arguments["id"] as? String
            let query = (arguments["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            let matched: TodoItem?
            if let targetID, !targetID.isEmpty {
                matched = model.todos.items.first { $0.id == targetID }
            } else if !query.isEmpty {
                matched = model.todos.items.first { $0.text.lowercased().contains(query) }
            } else {
                return ("请提供 id 或 query 参数", true)
            }
            guard let item = matched else { return ("未找到匹配的待办", true) }
            model.todos.toggle(item.id, today: today)
            let updated = model.todos.item(item.id)?.done(for: today) ?? false
            return (Self.prettyJSON(["id": item.id, "text": item.text, "done": updated]), false)

        case "list_events":
            let days = min(max(arguments["days"] as? Int ?? 2, 1), 14)
            let now = Calendar.current.startOfDay(for: Date())
            guard let end = Calendar.current.date(byAdding: .day, value: days, to: now) else {
                return ("日期计算失败", true)
            }
            let collected = model.calendar.events.filter { $0.start < end && $0.end >= now }
            let extra = model.calendar.monthEvents.values.flatMap { $0 }
                .filter { $0.start < end && $0.end >= now }
            var seen = Set<String>()
            let merged = (collected + extra).filter { seen.insert($0.id).inserted }.sorted { $0.start < $1.start }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            let rows: [[String: Any]] = merged.map { event in
                [
                    "title": event.title,
                    "start": formatter.string(from: event.start),
                    "end": formatter.string(from: event.end),
                    "allDay": event.isAllDay,
                    "location": event.location,
                    "calendar": event.calendarTitle,
                ]
            }
            return (Self.prettyJSON(["days": days, "access": "\(model.calendar.access)", "events": rows]), false)

        case "control_focus":
            let action = (arguments["action"] as? String)?.lowercased() ?? "status"
            switch action {
            case "status": break
            case "start": if !model.focus.running { model.focus.toggle() }
            case "pause": if model.focus.running { model.focus.toggle() }
            case "reset": model.focus.reset()
            case "extend": model.focus.extend(minutes: min(max(arguments["minutes"] as? Int ?? 5, 1), 60))
            default: return ("未知的 action：\(action)", true)
            }
            let info: [String: Any] = [
                "phase": model.focus.phase == .focus ? "专注" : "休息",
                "running": model.focus.running,
                "remaining": model.focus.clockText,
                "completedToday": model.focus.completedToday,
            ]
            return (Self.prettyJSON(info), false)

        case "get_island_status":
            let progress = model.todos.progress(today: today)
            var payload: [String: Any] = [
                "version": AppInfo.version,
                "isOpen": model.isOpen,
                "page": model.page.rawValue,
                "todos": ["done": progress.done, "total": progress.total],
                "focus": [
                    "phase": model.focus.phase == .focus ? "专注" : "休息",
                    "running": model.focus.running,
                    "remaining": model.focus.clockText,
                ],
                "water": ["drunkML": model.health.drunk, "goalML": model.health.waterGoal],
            ]
            if let track = model.nowPlaying.current {
                payload["music"] = ["title": track.displayTitle, "artist": track.artist, "playing": track.isPlaying, "player": track.player.name]
            }
            if let sample = model.performance.latest {
                var perf: [String: Any] = [
                    "cpuPercent": Int((sample.cpu * 100).rounded()),
                    "memoryPercent": Int((sample.memoryFraction * 100).rounded()),
                ]
                if let gpu = sample.gpu {
                    perf["gpuPercent"] = Int((gpu * 100).rounded())
                }
                payload["performance"] = perf
            }
            return (Self.prettyJSON(payload), false)

        default:
            return ("未知工具：\(name)", true)
        }
    }

    private static func prettyJSON(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }
}

/// 供 Claude Desktop / Cursor / Antigravity 通过 stdio 调用的轻量桥接进程。
enum MCPStdioBridge {
    static func run() -> Int32 {
        let port = MCPServer.clampPort(UserDefaults.standard.object(forKey: MCPServer.portDefaultsKey) as? Int ?? MCPServer.defaultPort)
        guard let endpoint = URL(string: "http://127.0.0.1:\(port)/mcp") else { return 1 }

        let session = URLSession(configuration: .ephemeral)
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let body = trimmed.data(using: .utf8) else { continue }

            var request = URLRequest(url: endpoint, timeoutInterval: 10)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body

            let sem = DispatchSemaphore(value: 0)
            var responseData: Data?
            var statusCode = 0
            var reqError: Error?

            session.dataTask(with: request) { data, response, error in
                responseData = data
                statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                reqError = error
                sem.signal()
            }.resume()
            sem.wait()

            if statusCode == 202 {
                continue
            }
            if let data = responseData, !data.isEmpty, statusCode == 200,
               let text = String(data: data, encoding: .utf8) {
                writeLine(text)
            } else {
                let errID: Any = ((try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["id"]) ?? NSNull()
                let message = reqError == nil
                    ? "请先在岛仔「设置 → 通用 → MCP 助手接口」中开启服务"
                    : "连接岛仔 MCP 失败（请确认岛仔已运行并开启 MCP 接口）：\(reqError!.localizedDescription)"
                let errObj: [String: Any] = [
                    "jsonrpc": "2.0",
                    "id": errID,
                    "error": ["code": -32000, "message": message],
                ]
                if let errData = try? JSONSerialization.data(withJSONObject: errObj, options: []),
                   let text = String(data: errData, encoding: .utf8) {
                    writeLine(text)
                }
            }
        }
        return 0
    }

    private static func writeLine(_ text: String) {
        let out = text.replacingOccurrences(of: "\n", with: " ") + "\n"
        if let data = out.data(using: .utf8) {
            FileHandle.standardOutput.write(data)
            fflush(stdout)
        }
    }
}
