import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 展开后的「置物」页：上面切换「置物架 / 剪贴板」，下面是文件一排或最近复制的文字。
struct ShelfPage: View {
    @ObservedObject var shelf: ShelfStore
    @ObservedObject var clipboard: ClipboardHistory
    @ObservedObject var model: IslandModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                tabs
                if let notice = model.shelfNotice {
                    Text(notice)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .transition(.opacity)
                }
                Spacer()
                if shelf.tab == .files {
                    if !shelf.items.isEmpty {
                        clearButton(confirming: shelf.confirmingClear, help: "清空置物架（文件本身不动）") {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { shelf.clearTapped() }
                        }
                    }
                    smallButton("添加", symbol: "plus") { shelf.chooseFiles() }
                        .help("从电脑选择文件")
                } else if clipboard.enabled {
                    clipboardToolbar
                }
            }
            ZStack {
                if shelf.tab == .files {
                    ShelfFiles(shelf: shelf, todos: model.todos)
                        .transition(.opacity.combined(with: .offset(x: -14)))
                } else {
                    ClipboardList(clipboard: clipboard, todos: model.todos)
                        .transition(.opacity.combined(with: .offset(x: 14)))
                }
                if model.isDraggingFiles {
                    DropOverlay()
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
            }
            .animation(Motion.page, value: shelf.tab)
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: model.isDraggingFiles)
        }
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            tab(.files, "置物架")
            tab(.clipboard, "剪贴板")
        }
        .padding(2)
        .background(Capsule().fill(Color.ink.opacity(0.08)))
    }

    private func tab(_ value: ShelfStore.Tab, _ title: String) -> some View {
        let selected = shelf.tab == value
        return Button {
            withAnimation(Motion.page) {
                shelf.tab = value
                if value == .files { clipboard.endSearch() }
            }
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(selected ? Color.ink : Color.ink.opacity(0.5))
                .padding(.horizontal, 10)
                .frame(height: 19)
                .background(Capsule().fill(selected ? Color.ink.opacity(0.22) : Color.clear))
        }
        .buttonStyle(PressScaleStyle())
    }

    @ViewBuilder
    private var clipboardToolbar: some View {
        HStack(spacing: 5) {
            if clipboard.isSearching {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.ink.opacity(0.5))
                    IslandTextField(
                        text: $clipboard.searchQuery,
                        placeholder: "搜剪贴板…",
                        focusRequest: clipboard.searchFocusRequest,
                        fontSize: 11,
                        onSubmit: {},
                        onCancel: { withAnimation(Motion.page) { clipboard.endSearch() } }
                    )
                    .frame(width: 108, height: 16)
                    Button {
                        withAnimation(Motion.page) { clipboard.endSearch() }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.ink.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                    .help("关闭搜索（Esc）")
                }
                .padding(.horizontal, 7)
                .frame(height: 20)
                .background(Capsule().fill(Color.ink.opacity(0.11)))
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            } else {
                smallButton("搜索", symbol: "magnifyingglass") {
                    withAnimation(Motion.page) { clipboard.beginSearch() }
                }
                .help("按关键词检索剪贴板历史")
            }

            let pinnedCount = clipboard.list.items.filter(\.pinned).count
            Button {
                withAnimation(Motion.page) { clipboard.pinnedOnly.toggle() }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: clipboard.pinnedOnly ? "pin.fill" : "pin")
                        .font(.system(size: 9, weight: .semibold))
                    Text(pinnedCount > 0 ? "固定 \(pinnedCount)" : "仅固定")
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                }
                .foregroundStyle(clipboard.pinnedOnly ? Color.white : Color.ink.opacity(0.75))
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(Capsule().fill(clipboard.pinnedOnly ? Color(red: 0.35, green: 0.62, blue: 1) : Color.ink.opacity(0.1)))
            }
            .buttonStyle(PressScaleStyle())
            .help("只显示已固定的剪贴板内容")

            if clipboard.list.items.contains(where: { !$0.pinned }) {
                clearButton(confirming: clipboard.confirmingClear, help: "清空未固定的记录") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { clipboard.clearTapped() }
                }
            }
        }
    }

    private func smallButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.ink.opacity(0.75))
                .padding(.horizontal, 9)
                .frame(height: 20)
                .background(Capsule().fill(Color.ink.opacity(0.1)))
        }
        .buttonStyle(PressScaleStyle())
    }

    private func clearButton(confirming: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(confirming ? "再点一次" : "清空")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.ink.opacity(confirming ? 1 : 0.75))
                .padding(.horizontal, 9)
                .frame(height: 20)
                .background(Capsule().fill(confirming ? Color(red: 0.6, green: 0.14, blue: 0.18) : Color.ink.opacity(0.1)))
                .animation(.easeOut(duration: 0.15), value: confirming)
        }
        .buttonStyle(PressScaleStyle())
        .help(help)
    }
}

// MARK: - 文件

struct ShelfFiles: View {
    @ObservedObject var shelf: ShelfStore
    let todos: TodoStore

    var body: some View {
        if shelf.items.isEmpty {
            VStack(spacing: 5) {
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(Color.ink.opacity(0.6))
                Text("把文件拖到这儿")
                    .font(.system(size: 12, weight: .semibold))
                Text("只记位置，不复制文件 · 勾选或 ⌘ 点按可多选批量拖出或处理")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.ink.opacity(0.45))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.ink.opacity(0.2), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
            )
        } else {
            let targets = shelf.toolTargets()
            let classified = ShelfTools.classify(urls: targets)
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    if shelf.isProcessingTool {
                        ProgressView()
                            .controlSize(.mini)
                        Text("正在处理…")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.ink.opacity(0.7))
                    } else if let notice = shelf.toolNotice {
                        Text(notice)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(shelf.toolNoticeIsError ? Color.orange : Color.green)
                            .lineLimit(1)
                    } else if !shelf.selected.isEmpty {
                        Text("已选 \(shelf.selected.count) 项 · 拖出可批量发送")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.ink.opacity(0.75))
                    } else {
                        Text("\(shelf.items.count) 项 · 勾选或右键可批量操作")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.ink.opacity(0.42))
                    }
                    Spacer(minLength: 4)
                    if !shelf.selected.isEmpty {
                        Button("取消选择") {
                            withAnimation(.easeOut(duration: 0.15)) { shelf.clearSelection() }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.ink.opacity(0.6))
                    }
                    Menu {
                        Button("压缩图片（\(classified.images.count)）") { shelf.runCompressImages() }
                            .disabled(classified.images.isEmpty || shelf.isProcessingTool)
                        Button("多图拼长图（\(classified.images.count)）") { shelf.runStitchImages() }
                            .disabled(classified.images.count < 2 || shelf.isProcessingTool)
                        Divider()
                        Button("截图识别文字并复制") { shelf.runOCRCopy() }
                            .disabled(classified.images.isEmpty || shelf.isProcessingTool)
                        Button("从截图提取待办") { shelf.runOCRExtractTodos(todos: todos) }
                            .disabled(classified.images.isEmpty || shelf.isProcessingTool)
                        Divider()
                        Button("PDF 摘录文本（\(classified.pdfs.count)）") { shelf.runExtractPDF() }
                            .disabled(classified.pdfs.isEmpty || shelf.isProcessingTool)
                        Button("打包为 ZIP（\(targets.count)）") { shelf.runArchiveZIP() }
                            .disabled(targets.isEmpty || shelf.isProcessingTool)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("工具")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(Color.ink.opacity(0.82))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.ink.opacity(0.12)))
                        .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("实用工具箱：压缩图片、拼长图、OCR 识别与提取待办、PDF 摘录、打包 ZIP（输出到下载/岛仔处理）")
                }
                .padding(.horizontal, 10)
                .padding(.top, 5)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(shelf.items, id: \.self) { url in
                            ShelfTile(url: url, shelf: shelf, todos: todos, fresh: shelf.recent.contains(url))
                                .transition(.asymmetric(
                                    insertion: AnyTransition.opacity.combined(with: .offset(x: 30)).combined(with: .scale(scale: 0.8)),
                                    removal: AnyTransition.opacity.combined(with: .scale(scale: 0.6))
                                ))
                        }
                    }
                    .padding(.horizontal, 4)
                    .animation(.spring(response: 0.4, dampingFraction: 0.78), value: shelf.items)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.ink.opacity(0.05)))
            // 打开页面时重新看一下文件还在不在（只在这时读文件信息，不在每次重绘时读）。
            .onAppear { shelf.refreshInfo() }
        }
    }
}

struct ShelfTile: View {
    let url: URL
    @ObservedObject var shelf: ShelfStore
    let todos: TodoStore
    let fresh: Bool

    private var isSelected: Bool { shelf.selected.contains(url) }
    private var showSelectBadge: Bool { isSelected || shelf.hovered == url }

    var body: some View {
        let info = shelf.info(url)
        let exists = info.exists
        let index = shelf.items.firstIndex(of: url) ?? 0
        ZStack {
            VStack(spacing: 3) {
                Image(nsImage: shelf.icon(url))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 38, height: 38)
                    .opacity(exists ? 1 : 0.35)
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 2)
                Text(url.lastPathComponent)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 62)
                Text(info.detail)
                    .font(.system(size: 8.5))
                    .foregroundStyle(exists ? Color.ink.opacity(0.45) : Color.orange)
                    .lineLimit(1)
            }
            .frame(width: 66, height: 82)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.24) : Color.ink.opacity(shelf.hovered == url ? 0.09 : 0))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(isSelected ? Color.accentColor.opacity(0.7) : Color.clear, lineWidth: 1)
                    )
            )
            .overlay(
                ShelfDragHost(
                    url: url,
                    exists: exists,
                    shelf: shelf,
                    onClick: { commandHeld in
                        if commandHeld {
                            shelf.toggleSelect(url)
                        } else if exists {
                            shelf.open(url)
                        }
                    }
                )
            )
            .contentShape(Rectangle())
            .help(exists ? "\(url.path)\n点按打开，⌘ 点按多选，拖出可批量发送，拖到其他图标上排序" : "文件已移动或删除，可以从置物架移除")
            .onHover { inside in
                withAnimation(.easeOut(duration: 0.12)) {
                    if inside { shelf.hovered = url } else if shelf.hovered == url { shelf.hovered = nil }
                }
            }
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                guard let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: URL.self) { dropped, _ in
                    guard let dropped else { return }
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            if shelf.items.contains(where: { $0.standardizedFileURL == dropped.standardizedFileURL }) {
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                    shelf.reorder(moving: dropped, before: url)
                                }
                            } else {
                                shelf.add([dropped])
                            }
                        }
                    }
                }
                return true
            }
            .contextMenu {
                Button("打开") { shelf.open(url) }.disabled(!exists)
                Button(isSelected ? "取消选中" : "选中（用于批量拖出）") { shelf.toggleSelect(url) }
                Button("在访达中显示") { shelf.reveal(url) }.disabled(!exists)
                Button("复制完整路径") { shelf.copyPath(url) }
                if exists {
                    let ext = url.pathExtension.lowercased()
                    Divider()
                    if ShelfTools.imageExtensions.contains(ext) {
                        Button("压缩图片") { shelf.runCompressImages(primary: url) }
                        Button("识别文字并复制") { shelf.runOCRCopy(primary: url) }
                        Button("提取为待办") { shelf.runOCRExtractTodos(todos: todos, primary: url) }
                    } else if ShelfTools.pdfExtensions.contains(ext) {
                        Button("摘录 PDF 文本") { shelf.runExtractPDF(primary: url) }
                    }
                    Button("打包为 ZIP") { shelf.runArchiveZIP(primary: url) }
                }
                Divider()
                Button("前移") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { shelf.move(url, offset: -1) }
                }.disabled(index <= 0)
                Button("后移") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { shelf.move(url, offset: 1) }
                }.disabled(index >= shelf.items.count - 1)
                Button("移到最前") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { shelf.moveToFront(url) }
                }.disabled(index <= 0)
                Divider()
                Button("从置物架移除") {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { shelf.remove(url) }
                }
            }

            if showSelectBadge {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) { shelf.toggleSelect(url) }
                } label: {
                    ZStack {
                        Circle()
                            .fill(isSelected ? Color.accentColor : Color.black.opacity(0.45))
                            .overlay(Circle().strokeBorder(Color.white.opacity(isSelected ? 0.9 : 0.55), lineWidth: 1))
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(Color.white)
                        }
                    }
                    .frame(width: 15, height: 15)
                    .contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle())
                .padding(4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .help(isSelected ? "取消选中" : "选中文件以批量拖出")
            }

            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { shelf.remove(url) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7, weight: .heavy))
                    .foregroundStyle(Color.white)
                    .frame(width: 15, height: 15)
                    .background(Circle().fill(Color(red: 0.25, green: 0.18, blue: 0.2)))
                    .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle())
            .padding(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .help("从置物架移除，保留原文件")
        }
        .frame(width: 66, height: 82)
        .scaleEffect(fresh ? 1.06 : 1)
        .animation(.spring(response: 0.4, dampingFraction: 0.55), value: fresh)
    }
}

/// 基于 AppKit NSDraggingSource 的拖拽层：解决非激活面板下 SwiftUI .onDrag 兼容性差与无法批量拖出多选文件的问题。
private struct ShelfDragHost: NSViewRepresentable {
    let url: URL
    let exists: Bool
    let shelf: ShelfStore
    let onClick: (Bool) -> Void

    func makeNSView(context: Context) -> DragSourceView {
        let view = DragSourceView()
        view.url = url
        view.exists = exists
        view.shelf = shelf
        view.onClick = onClick
        return view
    }

    func updateNSView(_ nsView: DragSourceView, context: Context) {
        nsView.url = url
        nsView.exists = exists
        nsView.shelf = shelf
        nsView.onClick = onClick
    }

    final class DragSourceView: NSView, NSDraggingSource {
        var url: URL?
        var exists = true
        weak var shelf: ShelfStore?
        var onClick: ((Bool) -> Void)?

        private var downPoint: NSPoint?
        private var dragging = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            downPoint = convert(event.locationInWindow, from: nil)
            dragging = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard !dragging, let downPoint, let url, exists, let shelf else { return }
            let current = convert(event.locationInWindow, from: nil)
            if hypot(current.x - downPoint.x, current.y - downPoint.y) < 4 { return }
            dragging = true
            let batch = shelf.orderedSelection(primary: url)
            let items: [NSDraggingItem] = batch.enumerated().map { idx, fileURL in
                let item = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
                let icon = shelf.icon(fileURL)
                let offset = CGFloat(min(idx, 3)) * 5
                let frame = NSRect(
                    x: current.x - 19 + offset,
                    y: current.y - 19 - offset,
                    width: 38,
                    height: 38
                )
                item.setDraggingFrame(frame, contents: icon)
                return item
            }
            beginDraggingSession(with: items, event: event, source: self)
        }

        override func mouseUp(with event: NSEvent) {
            defer {
                downPoint = nil
                dragging = false
            }
            guard !dragging, downPoint != nil else { return }
            let commandHeld = event.modifierFlags.contains(.command)
            onClick?(commandHeld)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? [.move, .copy] : [.copy, .generic]
        }
    }
}

/// 拖文件进来时的遮罩：虚线框轻轻呼吸，托盘上下轻跳。用循环动画而不是逐帧重绘，拖动时不占主线程。
struct DropOverlay: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.55))
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.ink.opacity(0.9), style: StrokeStyle(lineWidth: 1.4, dash: [6, 5]))
                .phaseAnimator([false, true]) { content, bright in
                    content.opacity(Motion.reduced ? 1 : (bright ? 1 : 0.45))
                } animation: { _ in .easeInOut(duration: 0.7) }
            VStack(spacing: 6) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .phaseAnimator([false, true]) { content, up in
                        content.offset(y: Motion.reduced ? 0 : (up ? -3 : 0))
                    } animation: { _ in .easeInOut(duration: 0.45) }
                Text("松手放进置物架")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(Color.ink)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 剪贴板

struct ClipboardList: View {
    @ObservedObject var clipboard: ClipboardHistory
    let todos: TodoStore

    var body: some View {
        let visible = clipboard.filteredItems
        if !clipboard.enabled {
            VStack(spacing: 6) {
                Text("剪贴板记录已关闭")
                    .font(.system(size: 12, weight: .semibold))
                Text("开启后，最近复制的文字会出现在这里")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.ink.opacity(0.45))
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { clipboard.enabled = true }
                } label: {
                    Text("开启")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 22)
                        .background(Capsule().fill(Color.ink.opacity(0.14)))
                }
                .buttonStyle(PressScaleStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(dashed)
        } else if clipboard.list.items.isEmpty {
            VStack(spacing: 5) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Color.ink.opacity(0.6))
                Text("复制的文字会出现在这里")
                    .font(.system(size: 12, weight: .semibold))
                Text("只记文字，保存在本机；密码管理器标记为敏感的内容不记录")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.ink.opacity(0.45))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(dashed)
        } else if visible.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Color.ink.opacity(0.45))
                Text("没有匹配的记录")
                    .font(.system(size: 11.5, weight: .semibold))
                Button("清空筛选") {
                    withAnimation(Motion.page) {
                        clipboard.pinnedOnly = false
                        clipboard.endSearch()
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 10)
                .frame(height: 21)
                .background(Capsule().fill(Color.ink.opacity(0.12)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.ink.opacity(0.05)))
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 1) {
                    ForEach(visible) { clip in
                        ClipRow(clip: clip, clipboard: clipboard, todos: todos, flashing: clipboard.flashID == clip.id)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(5)
                .animation(.spring(response: 0.35, dampingFraction: 0.82), value: visible)
            }
            .onDisappear { clipboard.endSearch() }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.ink.opacity(0.05)))
            .overlay(alignment: .bottom) {
                if let notice = clipboard.notice {
                    Text(notice)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 10)
                        .frame(height: 20)
                        .foregroundStyle(Color.white)
                        .background(Capsule().fill(Color.black.opacity(0.7)))
                        .padding(.bottom, 4)
                        .transition(.opacity)
                }
            }
        }
    }

    private var dashed: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.ink.opacity(0.2), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
    }
}

struct ClipRow: View {
    let clip: Clip
    @ObservedObject var clipboard: ClipboardHistory
    let todos: TodoStore
    let flashing: Bool

    private static let blue = Color(red: 0.35, green: 0.62, blue: 1)

    var body: some View {
        HStack(spacing: 7) {
            Button {
                clipboard.copy(clip)
            } label: {
                HStack(spacing: 7) {
                    if clip.pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Self.blue)
                            .frame(width: 10)
                    } else {
                        Circle().fill(Color.ink.opacity(0.35)).frame(width: 4, height: 4).frame(width: 10)
                    }
                    Text(ClipList.preview(clip.text))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.ink.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    if flashing {
                        Label("已复制", systemImage: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.green)
                            .transition(.opacity.combined(with: .scale(scale: 0.7)))
                    } else {
                        Text(clip.at)
                            .font(.system(size: 9.5))
                            .monospacedDigit()
                            .foregroundStyle(Color.ink.opacity(0.35))
                    }
                }
                .padding(.horizontal, 6)
                .frame(height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(flashing ? Color.green.opacity(0.14) : Color.clear)
                )
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.ink.opacity(clipboard.hoveredID == clip.id ? 0.07 : 0))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(String(clip.text.prefix(400)) + (clip.text.count > 400 ? "…" : "") + "\n点按复制")
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: flashing)
            .onHover { inside in
                withAnimation(.easeOut(duration: 0.1)) {
                    if inside { clipboard.hoveredID = clip.id } else if clipboard.hoveredID == clip.id { clipboard.hoveredID = nil }
                }
            }
            .contextMenu {
                Button("复制内容") { clipboard.copy(clip) }
                Button(clip.pinned ? "取消固定" : "固定（清空时保留）") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { clipboard.togglePin(clip) }
                }
                Button("转为待办") {
                    todos.add(ClipList.preview(clip.text))
                    clipboard.showToast("已加入待办")
                }
                Divider()
                Button("删除这条记录", role: .destructive) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { clipboard.remove(clip) }
                }
            }

            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { clipboard.togglePin(clip) }
            } label: {
                Image(systemName: clip.pinned ? "pin.slash" : "pin")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(clip.pinned ? Self.blue : Color.ink.opacity(0.45))
                    .frame(width: 18, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .help(clip.pinned ? "取消固定" : "固定（清空时保留）")
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { clipboard.remove(clip) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(Color.ink.opacity(0.35))
                    .frame(width: 16, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .help("删除这条记录")
        }
    }
}
