import SwiftUI
import Combine

/// Lay out the last row around the center. Once a cell gets too small,
/// grow the scrollable canvas rather than shrinking the previews further.
struct OverviewGrid {
    static let header: CGFloat = 86
    static let footer: CGFloat = 66

    static func viewport(in panel: CGSize) -> CGSize {
        CGSize(width: panel.width - 64, height: panel.height - header - footer)
    }

    let count: Int
    let columns: Int
    let cell: CGSize
    let height: CGFloat
    let width: CGFloat

    init(count: Int, viewport: CGSize) {
        self.count = count
        width = viewport.width
        let aspect = viewport.width / max(1, viewport.height)
        let ideal = Int((CGFloat(count) * aspect / 1.42).squareRoot().rounded())
        columns = max(1, min(count, Int(viewport.width / 236), ideal))
        let rows = max(1, (count + columns - 1) / columns)
        cell = CGSize(width: min(740, viewport.width / CGFloat(columns)),
                      height: max(200, min(560, viewport.height / CGFloat(rows))))
        height = max(viewport.height, CGFloat(rows) * cell.height)
    }

    func center(_ index: Int) -> CGPoint {
        let row = index / columns
        let items = min(columns, count - row * columns)
        let rows = (count + columns - 1) / columns
        return CGPoint(x: width / 2 + (CGFloat(index % columns) + 0.5 - CGFloat(items) / 2) * cell.width,
                       y: height / 2 + (CGFloat(row) + 0.5 - CGFloat(rows) / 2) * cell.height)
    }
}

@MainActor
final class PinOverviewPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    private let board: PinBoard
    private var onDismiss: (() -> Void)?
    private let phase = OverviewPhase()

    var selectedIDs: [UUID] { phase.selected }

    init(board: PinBoard, screen: NSScreen, onDismiss: @escaping () -> Void) {
        self.board = board
        self.onDismiss = onDismiss
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        title = "贴图总览"
        level = .popUpMenu
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let material = NSVisualEffectView(frame: CGRect(origin: .zero, size: frame.size))
        material.blendingMode = .behindWindow
        material.material = .fullScreenUI
        material.state = .active
        let view = PinOverview(board: board, phase: phase, screen: screen.frame,
            dismiss: { [weak self] id in self?.dismiss(selecting: id) },
            arrange: { [weak self] layout in
                guard let self, !self.phase.closing else { return }
                let ids = self.selectedIDs
                self.dismiss(immediately: true)
                if let layout { board.arrange(ids, as: layout, in: screen.visibleFrame) }
                else { board.restoreArrangement() }
            })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.frame = material.bounds
        host.autoresizingMask = [.width, .height]
        material.addSubview(host)
        contentView = material
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func present() {
        makeKeyAndOrderFront(nil)
        contentView?.layoutSubtreeIfNeeded()
        DispatchQueue.main.async { [weak self] in
            guard let self, !phase.closing else { return }
            setExpanded(true)
            contentView?.layoutSubtreeIfNeeded()
            displayIfNeeded()
            focusSearch()
        }
    }

    private func focusSearch() {
        func field(in view: NSView) -> NSTextField? {
            if let text = view as? NSTextField, text.isEditable { return text }
            for subview in view.subviews {
                if let text = field(in: subview) { return text }
            }
            return nil
        }
        if let contentView, let input = field(in: contentView) {
            initialFirstResponder = input
            makeFirstResponder(input)
        }
    }

    private func setExpanded(_ expanded: Bool) {
        // A newly ordered panel can still be reported as occluded until its first frame.
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(animate ? .easeInOut(duration: 0.19) : nil) { phase.expanded = expanded }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            phase.commandClick = event.modifierFlags.contains(.command)
        } else if event.type == .keyDown {
            phase.commandClick = false
        }
        if event.type == .keyDown, event.keyCode == 53,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            dismiss()
            return
        }
        if event.type == .mouseMoved {
            let point = event.locationInWindow
            phase.pointer.send(CGPoint(x: point.x, y: frame.height - point.y))
        }
        super.sendEvent(event)
    }

    override func resignKey() {
        super.resignKey()
        if !phase.closing { dismiss(immediately: true) }
    }

    @objc private func screenChanged() { dismiss(immediately: true) }

    func dismiss(selecting id: UUID? = nil, immediately: Bool = false) {
        guard onDismiss != nil, !phase.closing || immediately else { return }
        phase.closing = true
        setExpanded(false)
        if immediately || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            finish(id)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.19) { [weak self] in self?.finish(id) }
        }
    }

    private func finish(_ id: UUID?) {
        guard let callback = onDismiss else { return }
        onDismiss = nil
        orderOut(nil)
        contentView = nil
        close()
        callback()
        if let id { board.locatePin(id) }
    }
}

private final class OverviewPhase: ObservableObject {
    let pointer = PassthroughSubject<CGPoint, Never>()
    @Published var expanded = false
    @Published var selected: [UUID] = []
    @Published var notice = ""
    var commandClick = false
    var closing = false
}

private struct PinOverview: View {
    @ObservedObject var board: PinBoard
    @ObservedObject var phase: OverviewPhase
    let screen: CGRect
    let dismiss: (UUID?) -> Void
    let arrange: (PinArrangement?) -> Void
    @State private var query = ""
    @State private var favorites = false
    @State private var scanning = false
    @State private var found: [UUID: String] = [:]
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var phrase: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func select(_ pin: ScreenPin) {
        guard phase.commandClick || !phase.selected.isEmpty else { dismiss(pin.id); return }
        let members = board.members(of: pin.panel)
        guard members.allSatisfy(\.canArrange) else {
            phase.notice = members.contains(where: \.isEditing) ? "请先完成编辑" : "请先翻回原图"
            return
        }
        phase.notice = ""
        let ids = members.map(\.id)
        if phase.selected.contains(pin.id) { phase.selected.removeAll { ids.contains($0) } }
        else { phase.selected.append(contentsOf: ids) }
    }

    @ViewBuilder private var controls: some View {
        if phase.selected.isEmpty {
            HStack(spacing: 16) {
                Text(phase.notice.isEmpty ? "⌘ 多选排列或编组     ·     回车定位第一张     ·     Esc 退出" : phase.notice)
                    .foregroundStyle(.secondary)
                if board.canRestoreArrangement {
                    Button { arrange(nil) } label: { Label("还原上次排列", systemImage: "arrow.uturn.backward") }
                        .buttonStyle(.bordered)
                }
            }.font(.callout)
        } else {
            HStack(spacing: 12) {
                Text(phase.notice.isEmpty ? "已选 \(phase.selected.count) 张" : phase.notice)
                    .monospacedDigit().foregroundStyle(.secondary)
                Divider().frame(height: 18)
                ForEach(PinArrangement.allCases, id: \.self) { layout in
                    Button { arrange(layout) } label: {
                        Label(layout.rawValue, systemImage: layout.symbol)
                            .frame(minWidth: 58, minHeight: 24)
                    }
                    .disabled(phase.selected.count < 2)
                    .help("按选择顺序" + layout.rawValue)
                }
                let grouped = board.isWholeGroup(phase.selected)
                Button {
                    if grouped, let pin = board.pins.first(where: { phase.selected.contains($0.id) }) {
                        board.ungroup(pin)
                    } else if !board.groupPins(phase.selected) { return }
                    dismiss(nil)
                } label: {
                    Label(grouped ? "解散" : "编组", systemImage: grouped ? "square.on.square.dashed" : "square.stack.3d.up")
                        .frame(minWidth: 58, minHeight: 24)
                }
                .disabled(phase.selected.count < 2)
                .help(grouped ? "解散分组并保留当前位置" : "编成一组，一起移动和收纳")
                Divider().frame(height: 18)
                Button {
                    phase.selected = []
                    phase.notice = ""
                } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                .buttonStyle(.plain).help("取消多选").accessibilityLabel("取消多选")
            }
            .buttonStyle(.bordered)
            .padding(.horizontal, 16).padding(.vertical, 7)
            .capinGlass()
        }
    }

    var body: some View {
        let pins = board.overviewMatches(phrase, favorites: favorites, found: found)
        VStack(spacing: 0) {
            HStack {
                Label("贴图总览", systemImage: "rectangle.grid.2x2.fill").font(.headline)
                Text("\(pins.count)").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button { dismiss(nil) } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                    .buttonStyle(.plain).help("退出总览 (Esc)")
            }
            .overlay {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索名称或图中文字", text: $query)
                        .textFieldStyle(.plain).focused($focused)
                        .onSubmit { if let pin = pins.first { dismiss(pin.id) } }
                    if scanning { ProgressView().controlSize(.small) }
                    if !query.isEmpty {
                        Button { query = ""; focused = true } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                    }
                    Divider().frame(height: 16)
                    Button { favorites.toggle(); focused = true } label: {
                        Label("收藏", systemImage: favorites ? "star.fill" : "star")
                            .foregroundStyle(favorites ? Color.yellow : Color.primary)
                    }.buttonStyle(.plain).help("仅收藏").accessibilityValue(favorites ? "开启" : "关闭")
                }
                .padding(.horizontal, 18).frame(width: min(440, screen.width * 0.48), height: 42)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.18)))
            }
            .padding(.horizontal, 38).frame(height: OverviewGrid.header)
            GeometryReader { proxy in
                let grid = OverviewGrid(count: pins.count, viewport: proxy.size)
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        Color.clear.contentShape(Rectangle()).onTapGesture { dismiss(nil) }
                        ForEach(Array(pins.enumerated()), id: \.element.id) { index, pin in
                            let center = grid.center(index)
                            let source = pin.panel.shelf?.tab.frame ?? pin.contentFrame
                            let fly = !reduceMotion && pin.isVisible && screen.contains(CGPoint(x: source.midX, y: source.midY))
                            let origin = CGPoint(x: source.midX - screen.minX - 32, y: screen.maxY - source.midY - OverviewGrid.header)
                            OverviewTile(pin: pin, size: grid.cell, pointer: phase.pointer,
                                number: phase.selected.firstIndex(of: pin.id).map { $0 + 1 },
                                select: { select(pin) }, favorite: { board.changeFavorite(pin) },
                                close: {
                                    board.close(pin)
                                    if board.pins.isEmpty { dismiss(nil) }
                                })
                                .zIndex(Double(pins.count - index))
                                .scaleEffect(phase.expanded || !fly ? 1 : min(1.6, source.width / grid.cell.width))
                                .position(phase.expanded || !fly ? center : origin)
                                .opacity(phase.expanded ? 1 : (fly ? 0.85 : 0))
                        }
                    }
                    .frame(width: grid.width, height: grid.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .overlay {
                    if pins.isEmpty {
                        ContentUnavailableView(board.pins.isEmpty ? "还没有贴图" : (scanning ? "正在本机识别…" : "没有匹配的贴图"),
                            systemImage: "rectangle.on.rectangle", description: Text(board.pins.isEmpty ? "截图钉住后，在这里查看" : "试试其他关键词或取消收藏筛选"))
                            .allowsHitTesting(false)
                    }
                }
            }.padding(.horizontal, 32)
            controls.frame(height: OverviewGrid.footer - 12).padding(.bottom, 12)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: phase.selected.isEmpty)
        }
        .background(Color.black.opacity(0.36).onTapGesture { dismiss(nil) })
        .environment(\.colorScheme, .dark)
        .onChange(of: board.searchRevision) { _, _ in
            guard !phase.selected.isEmpty else { return }
            phase.selected.removeAll { id in !board.pins.contains { $0.id == id && $0.canArrange } }
        }
        .onChange(of: phase.expanded) { _, expanded in if expanded { focused = true } }
        .task(id: SearchRun(query: phrase, changes: board.searchRevision)) {
            found = [:]
            scanning = !phrase.isEmpty
            guard scanning else { return }
            do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            for pin in board.pins.reversed() {
                guard !Task.isCancelled else { return }
                if let text = await board.searchText(for: pin), !Task.isCancelled { found[pin.id] = text }
            }
            if !Task.isCancelled { scanning = false }
        }
    }

    private struct SearchRun: Equatable {
        let query: String
        let changes: Int
    }
}

extension PinBoard {
    func overviewMatches(_ phrase: String, favorites: Bool, found: [UUID: String]) -> [ScreenPin] {
        pins.reversed().filter { pin in
            (!favorites || pin.favorite) && (phrase.isEmpty || pin.name.localizedCaseInsensitiveContains(phrase)
             || (pin.content.text ?? found[pin.id] ?? "").localizedCaseInsensitiveContains(phrase))
        }
    }
}

private struct OverviewTile: View {
    let pin: ScreenPin
    let size: CGSize
    let pointer: PassthroughSubject<CGPoint, Never>
    let number: Int?
    let select: () -> Void
    let favorite: () -> Void
    let close: () -> Void
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let width = max(40, size.width - 40), height = max(40, size.height - 68)
        let previewWidth = pin.content.image.map { min(width, height * CGFloat($0.width) / CGFloat($0.height)) } ?? width
        let previewHeight = pin.content.image.map { min(height, width * CGFloat($0.height) / CGFloat($0.width)) } ?? height
        let title = pin.name.isEmpty ? (pin.content.image.map { "\($0.width) × \($0.height)" } ?? "文字贴图") : pin.name
        VStack(spacing: 12) {
            Button(action: select) {
                Group {
                    if pin.isEditing {
                        // The saved image can still contain text hidden by a pending redaction.
                        Label("正在编辑", systemImage: "pencil.and.outline")
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(.regularMaterial)
                    } else if let image = pin.content.image {
                        Image(decorative: image, scale: 2).resizable().scaledToFit()
                    } else {
                        Text(pin.content.text ?? "").font(.system(size: 17)).lineSpacing(5)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .padding(22).background(.regularMaterial)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(number != nil ? Color.cyan : .white.opacity(hover ? 0.92 : 0.24), lineWidth: number != nil ? 3 : (hover ? 2 : 1)))
                .shadow(color: .black.opacity(0.32), radius: hover ? 15 : 8, y: 5)
                .frame(width: min(width, max(150, previewWidth)), height: max(56, previewHeight))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("定位" + title)
            HStack(spacing: 6) {
                if pin.favorite { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                if let group = pin.panel.groupNumber {
                    Label("第 \(group) 组", systemImage: "square.stack.3d.up")
                        .foregroundStyle(.cyan).fixedSize()
                }
                Text(title).fontWeight(.medium).lineLimit(1)
                if !pin.isVisible { Label("已隐藏", systemImage: "eye.slash").foregroundStyle(.secondary) }
                else if pin.panel.shelf != nil { Label("已贴边", systemImage: "sidebar.left").foregroundStyle(.secondary) }
            }.font(.callout).frame(height: 20).onTapGesture(perform: select)
        }
        .frame(width: min(width, max(150, previewWidth)))
        .overlay(alignment: .topLeading) {
            if let number {
                Text(String(number)).font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(.black).frame(width: 28, height: 28)
                    .background(.cyan, in: Circle()).shadow(radius: 3)
                    .padding(8).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 4) {
                Button(action: favorite) {
                    Image(systemName: pin.favorite ? "star.fill" : "star").frame(width: 30, height: 30)
                        .foregroundStyle(pin.favorite ? Color.yellow : Color.white)
                }.help(pin.favorite ? "取消收藏" : "收藏")
                if !pin.isEditing {
                    Button(action: close) {
                        Image(systemName: "xmark").frame(width: 30, height: 30)
                    }.help("关闭这张贴图")
                }
            }.buttonStyle(.plain).padding(3).background(.black.opacity(0.78), in: Capsule())
                .padding(6).opacity(hover ? 1 : 0).allowsHitTesting(hover)
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        // The panel may receive moves without an enter event after expanding under the pointer.
        .background {
            GeometryReader { proxy in
                Color.clear.onReceive(pointer) { point in
                    let inside = proxy.frame(in: .global).contains(point)
                    if hover != inside { hover = inside }
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hover)
    }
}
