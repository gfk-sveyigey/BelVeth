import SwiftUI
import UIKit
import UniformTypeIdentifiers

@main
struct FrameLabelerApp: App {
    var body: some Scene {
        WindowGroup { LabelerView() }
    }
}

struct LabelerView: View {
    @StateObject private var store = LabelStore()
    @State private var fileType: ImportKind?
    @State private var retryKind: ImportKind?
    @State private var showingTasks = false
    @State private var exporting = false
    @State private var exportTask: TaskFile?
    @State private var unitPosition: UnitPosition?
    @State private var observationEdit: ObservationEdit?
    @State private var confirmingDetach = false
    @State private var creating = false
    @State private var enteringPreview = false
    @State private var previewTime = ""
    @State private var confirmingCandidate = false
    @State private var zoom: UIImage?

    var body: some View {
        NavigationStack {
            Group {
                if let workspace = store.workspace, let request = store.request {
                    editor(workspace, request)
                } else {
                    ContentUnavailableView {
                        Label("打开标注任务", systemImage: "film.stack")
                    } description: {
                        Text("导入时间戳 JSON，或用授权视频建立新任务。")
                    } actions: {
                        Button("导入任务 JSON", systemImage: "doc.badge.plus") { fileType = .task }
                            .buttonStyle(.borderedProminent)
                        Button("新建任务", systemImage: "plus") { creating = true }
                            .buttonStyle(.bordered)
                    }
                }
            }
            .disabled(store.importing)
            .navigationTitle("逐帧标注")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("新建任务", systemImage: "plus") { creating = true }
                        Button("导入任务 JSON", systemImage: "doc.badge.plus") { fileType = .task }
                        if store.workspace != nil {
                            Button(store.local == nil ? "绑定本地视频" : "更换本地视频", systemImage: store.local == nil ? "folder" : "arrow.trianglehead.clockwise.rotate.90") { fileType = .video }
                                .disabled(!store.canAttach)
                        }
                        Button("任务列表", systemImage: "list.bullet") { showingTasks = true }
                    } label: {
                        Label("任务操作", systemImage: "ellipsis.circle")
                    }
                    .disabled(store.importing)
                }
                if let task = store.workspace?.task {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("导出 JSON", systemImage: "square.and.arrow.up") {
                            exportTask = task
                            exporting = true
                        }
                        .disabled(store.importing)
                        .accessibilityLabel("导出标注 JSON 到文件")
                    }
                }
            }
            .safeAreaInset(edge: .top) {
                if store.importing {
                    ProgressView("正在准备任务或视频…").padding()
                }
                if let retryKind, !store.importing, store.issue == nil {
                    Button("重试导入", systemImage: "arrow.clockwise") { fileType = retryKind }
                        .buttonStyle(.bordered)
                        .padding(8)
                }
            }
            .navigationDestination(isPresented: $showingTasks) {
                TaskListView(store: store)
            }
            .background {
                Color.clear.sheet(item: $fileType) { kind in
                    DocumentPicker(types: kind.types) { url in
                        retryKind = nil
                        if let url {
                            retryKind = kind
                            if kind == .video { store.attach(url) } else { store.importTask(url) }
                        }
                        fileType = nil
                    }
                }
            }
            .onChange(of: store.importing) { _, importing in
                if !importing && store.issue == nil { retryKind = nil }
            }
            .fileExporter(isPresented: $exporting,
                          document: exportTask.map { TaskDocument(task: $0) },
                          contentType: .json, defaultFilename: "frame-labels-v\(exportTask?.schema_version ?? 1).json") { result in
                defer { exportTask = nil }
                switch result {
                case .success:
                    if let exportTask { store.recordExport(exportTask) }
                case .failure(let error):
                    store.issue = "无法导出 JSON。\(error.localizedDescription)"
                }
            }
            .sheet(item: $observationEdit) { edit in
                ObservationEditor(edit: edit) { replacement in
                    guard store.request?.id == edit.frameID else { return }
                    store.update { labels in
                        var records = labels.observations ?? []
                        if let id = edit.record?.id, let index = records.firstIndex(where: { $0.id == id }) {
                            if let replacement { records[index] = replacement }
                            else { records.remove(at: index) }
                        } else if let replacement {
                            records.append(replacement)
                        }
                        labels.observations = records.isEmpty ? nil : records
                    }
                }
            }
            .sheet(item: $unitPosition) { position in
                UnitPicker(position: position, current: store.editingLabels?.units?[position.region][position.key]) { mark in
                    guard store.request?.id == position.frameID else { return }
                    store.update { labels in
                        var units = labels.units ?? UnitLabels()
                        units[position.region][position.key] = mark
                        labels.units = units.isEmpty ? nil : units
                    }
                }
            }
            .sheet(isPresented: $creating) { NewTaskView(store: store) }
            .fullScreenCover(isPresented: Binding(get: { zoom != nil }, set: { if !$0 { zoom = nil } })) {
                if let zoom { ZoomScreen(image: zoom) }
            }
            .alert("解绑当前分 P 的本地视频？", isPresented: $confirmingDetach) {
                Button("解绑", systemImage: "link.badge.minus", role: .destructive) { store.detach() }
                Button("取消", systemImage: "xmark", role: .cancel) {}
            } message: {
                Text("任务和已有标签会保留。本机导入的视频副本将移除。")
            }
            .alert("预览指定时间", isPresented: $enteringPreview) {
                TextField("毫秒", text: $previewTime).keyboardType(.numberPad)
                Button("预览", systemImage: "eye") {
                    if let ms = Int64(previewTime), (0...604_800_000).contains(ms) { store.refresh(previewAt: ms) }
                    else { store.issue = "请输入有效的非负整数毫秒时间。" }
                }
                Button("取消", systemImage: "xmark", role: .cancel) {}
            } message: {
                Text("按当前文件的容器时间轴输入毫秒值。")
            }
            .alert("使用这张人工选帧？", isPresented: $confirmingCandidate) {
                Button("使用此帧", systemImage: "checkmark") { store.confirmCandidate() }
                Button("取消", systemImage: "xmark", role: .cancel) {}
            } message: {
                Text("导出会标记为人工选帧。若画面与已有标注对应的原帧不同，新标注从空白开始，保存时替换旧标注。")
            }
            .alert("操作未完成", isPresented: Binding(get: { store.issue != nil }, set: { if !$0 { store.issue = nil } })) {
                Button("好", systemImage: "checkmark", role: .cancel) { store.issue = nil }
            } message: {
                Text(store.issue ?? "")
            }
        }
    }

    private func editor(_ workspace: Workspace, _ request: FrameRequest) -> some View {
        let labels = store.editingLabels ?? Labels()
        let complete = workspace.task.results?.count ?? 0
        return Form {
            Section {
                preview(request)
                ProgressView(value: Double(complete), total: Double(workspace.task.frames.count)) {
                    Text("已处理 \(complete) / \(workspace.task.frames.count)")
                }
                LabeledContent("当前位置", value: "\(workspace.index + 1) / \(workspace.task.frames.count)")
                LabeledContent("帧 ID", value: request.id)
                if let mark = store.mark {
                    LabeledContent("标注状态", value: mark.disposition == "skipped" ? "已跳过" : "已标注")
                }
                if let status = store.status {
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text(request.source.title)
            }

            Group {
                Section {
                    picker("场景", Choices.game, selection(labels.game_state) { $0.game_state = $1 })
                    picker("阶段", Choices.phase, selection(labels.phase) { $0.phase = $1 })
                    picker("视角", Choices.view, selection(labels.view) { $0.view = $1 })
                } header: {
                    Text("画面场景")
                } footer: {
                    Text("局外或其他画面也可保存。阶段和视角可记为不适用，棋子可留空。")
                }
                Section {
                    picker("边界", Choices.boundary, selection(labels.boundary) { $0.boundary = $1 })
                    TextField("局号 / 对局 ID（留空为未知）",
                              text: selection(labels.match) { $0.match = $1 })
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("对局边界")
                } footer: {
                    Text("按当前画面证据标注。文件首尾和赛后结算均不自动决定边界。")
                }
                Section("区域归属与可见性") {
                    ForEach(Choices.regions, id: \.0) { key, name in
                        DisclosureGroup(name) {
                            picker("归属", Choices.owner, selection(labels.owners[key] ?? "unknown") { $0.owners[key] = $1 })
                            picker("可见性", Choices.visibility, selection(labels.visibility[key] ?? "unknown") { $0.visibility[key] = $1 })
                        }
                    }
                }
                Section("叠加层") {
                    picker("判断状态", Choices.overlayState, selection(labels.overlay_status) {
                        $0.overlay_status = $1
                        if $1 == "unknown" { $0.overlays = [] }
                    })
                    DisclosureGroup(labels.overlays.isEmpty ? "选择可见叠加层" : "已选 \(labels.overlays.count) 项") {
                        ForEach(Choices.overlays, id: \.0) { key, name in
                            Toggle(name, isOn: Binding(get: { labels.overlays.contains(key) }, set: { enabled in
                                store.update {
                                    if enabled {
                                        if !$0.overlays.contains(key) { $0.overlays.append(key) }
                                        if $0.overlay_status == "unknown" { $0.overlay_status = "partial" }
                                    } else {
                                        $0.overlays.removeAll { $0 == key }
                                    }
                                    $0.overlays.sort()
                                }
                            }))
                        }
                    }
                }
                Section("可见信息 · 可选") {
                    SparseObservationFields(observations: labels.observations ?? [], frameID: request.id) { observationEdit = $0 }
                }
                Section("棋子 · 可选") {
                    ForEach(UnitRegion.allCases) { region in
                        let marks = labels.units?[region] ?? [:]
                        DisclosureGroup("\(region.title) · 已标 \(marks.count) 处") {
                            if region == .board {
                                picker("棋盘归属", Choices.owner, selection(labels.owners["board"] ?? "unknown") { $0.owners["board"] = $1 })
                                Text("标注画面下侧四行。由上向下排，从画面左侧数列。")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            ForEach(0..<region.count, id: \.self) { index in
                                let position = UnitPosition(region: region, index: index, frameID: request.id)
                                Button {
                                    unitPosition = position
                                } label: {
                                    LabeledContent {
                                        Text(UnitRoster.display(marks[position.key]))
                                    } label: {
                                        Label(position.title, systemImage: "square.grid.2x2")
                                    }
                                }
                                .accessibilityHint("打开棋子标注")
                            }
                        }
                    }
                }
            }
            .disabled(store.frame == nil)
            Section {
                if store.editingLabels == nil, store.frame != nil {
                    Button("保存当前标签", systemImage: "checkmark") { store.update { _ in } }
                }
                Button("跳过此帧", systemImage: "forward.end") { store.skip() }
                    .disabled(store.mark?.disposition == "skipped")
            }
        }
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                Button("上一张", systemImage: "chevron.left") { store.navigate(to: workspace.index - 1) }
                    .disabled(workspace.index == 0 || store.importing)
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button("下一张", systemImage: "chevron.right") { store.navigate(to: workspace.index + 1) }
                    .disabled(workspace.index + 1 >= workspace.task.frames.count || store.importing)
            }
        }
    }

    @ViewBuilder private func preview(_ request: FrameRequest) -> some View {
        LabeledContent("请求时间", value: "\(request.time_ms) 毫秒")
        if let cid = store.frame?.cid ?? request.source.cid ?? store.mark?.cid {
            LabeledContent("CID", value: String(cid))
        }
        if let frame = store.frame ?? store.candidate {
            let picture = UIImage(cgImage: frame.image)
            Button {
                zoom = picture
            } label: {
                Image(uiImage: picture).resizable().scaledToFit()
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .padding(8)
                            .background(.regularMaterial, in: Circle())
                            .padding(6)
                            .accessibilityHidden(true)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开并缩放当前原帧")
            LabeledContent("实际 PTS") {
                Text("\(frame.evidence.pts_ms.formatted(.number.precision(.fractionLength(3)))) 毫秒")
                    .monospacedDigit()
            }
            let deviation = frame.evidence.pts_ms - Double(request.time_ms)
            LabeledContent("与请求时间偏差", value: "\(deviation.formatted(.number.precision(.fractionLength(3)))) 毫秒")
            if store.candidate != nil {
                Label("人工预览 · 尚未选用", systemImage: "eye")
                Button("选用预览帧", systemImage: "checkmark") { confirmingCandidate = true }
            } else if frame.evidence.selection == "manual" {
                Label("人工选帧", systemImage: "hand.tap")
            }
            Button("缩放查看原帧", systemImage: "arrow.up.left.and.arrow.down.right") { zoom = picture }
        } else if store.loading {
            ProgressView(store.frameStage)
        } else if let error = store.frameIssue {
            Label(error, systemImage: "exclamationmark.triangle")
            Button("重试取帧", systemImage: "arrow.clockwise") { store.refresh() }
        }
        if store.local != nil && !store.loading {
            Button("人工预览时间", systemImage: "clock") {
                previewTime = String(request.time_ms)
                enteringPreview = true
            }
        }
        if let local = store.local {
            LabeledContent("本地视频 · P\(request.source.part)", value: local.displayName)
            Button("换绑本地视频", systemImage: "arrow.trianglehead.clockwise.rotate.90") { fileType = .video }
            Button("解绑本地视频", systemImage: "link.badge.minus", role: .destructive) { confirmingDetach = true }
        } else if store.canAttach {
            Button("绑定本地视频", systemImage: "folder") { fileType = .video }
                .accessibilityHint("导入对应来源及分 P 的完整授权视频副本")
        }
        if request.source.bvid != nil, !store.online, store.local == nil {
            Button("读取授权 B站视频轨", systemImage: "film") { store.enableOnline() }
        }
    }

    private func selection(_ value: String, apply: @escaping (inout Labels, String) -> Void) -> Binding<String> {
        Binding(get: { value }, set: { newValue in store.update { apply(&$0, newValue) } })
    }

    private func picker(_ title: String, _ choices: [Choices.Entry], _ value: Binding<String>) -> some View {
        Picker(title, selection: value) {
            ForEach(choices, id: \.0) { key, title in Text(title).tag(key) }
        }
    }

    private enum ImportKind: String, Identifiable {
        case task, video
        var id: String { rawValue }
        var types: [UTType] {
            switch self {
            case .task: [.json]
            case .video: [.mpeg4Movie, .quickTimeMovie] + [UTType(filenameExtension: "m4v")].compactMap { $0 }
            }
        }
    }
}

struct TaskDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    var task: TaskFile

    init(task: TaskFile) { self.task = task }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw LabelError("无法读取 JSON。") }
        task = try JSONDecoder().decode(TaskFile.self, from: data).validated()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: try task.json())
    }
}
