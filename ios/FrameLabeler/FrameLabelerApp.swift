import SwiftUI
import UIKit
import CoreTransferable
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
    @State private var creating = false
    @State private var attaching = false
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
                        Button("导入任务 JSON") { fileType = .task }
                            .buttonStyle(.borderedProminent)
                        Button("打开本地示例") { store.loadExample() }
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
                        Button("打开本地示例", systemImage: "film") { store.loadExample() }
                        if store.workspace != nil {
                            Button(store.local == nil ? "绑定本地视频" : "更换本地视频", systemImage: "folder") { attaching = true }
                                .disabled(!store.canAttach)
                        }
                        if !store.library.workspaces.isEmpty {
                            Menu("切换任务") {
                                ForEach(store.library.workspaces.keys.sorted(), id: \.self) { id in
                                    Button(id) { store.switchTo(id) }
                                }
                            }
                        }
                    } label: {
                        Label("任务操作", systemImage: "ellipsis.circle")
                    }
                    .disabled(store.importing)
                }
                if let task = store.workspace?.task {
                    ToolbarItem(placement: .topBarLeading) {
                        ShareLink(item: ExportedTask(task: task), preview: SharePreview("逐帧标注 JSON"))
                            .accessibilityLabel("分享或存储 JSON")
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if store.importing {
                    ProgressView("正在准备任务或视频…")
                        .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .padding()
                }
            }
            .fileImporter(isPresented: Binding(get: { fileType != nil }, set: { if !$0 { fileType = nil } }),
                          allowedContentTypes: fileType == .video ? [.movie, .mpeg4Movie, .quickTimeMovie] : [.json],
                          onCompletion: importHandler(fileType))
            .confirmationDialog("绑定授权原视频", isPresented: $attaching, titleVisibility: .visible) {
                Button("选择视频文件") { fileType = .video }
            } message: {
                Text("请选择对应当前来源和分 P 的完整视频。标注时间从该分 P 的 PTS 起算。")
            }
            .sheet(isPresented: $creating) { NewTaskView(store: store) }
            .fullScreenCover(isPresented: Binding(get: { zoom != nil }, set: { if !$0 { zoom = nil } })) {
                if let zoom { ZoomScreen(image: zoom) }
            }
            .alert("操作未完成", isPresented: Binding(get: { store.issue != nil }, set: { if !$0 { store.issue = nil } })) {
                Button("好", role: .cancel) { store.issue = nil }
            } message: {
                Text(store.issue ?? "")
            }
        }
    }

    private func importHandler(_ kind: ImportKind?) -> (Result<URL, Error>) -> Void {
        { result in
            switch result {
            case .success(let url):
                if kind == .video { store.attach(url) } else { store.importTask(url) }
            case .failure(let error):
                store.issue = error.localizedDescription
            }
        }
    }

    private func editor(_ workspace: Workspace, _ request: FrameRequest) -> some View {
        let labels = store.mark?.labels ?? Labels()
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
                Section("局号与边界") {
                    TextField("局号 / 对局 ID（留空为未知）",
                              text: selection(labels.match) { $0.match = $1 })
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    picker("边界", Choices.boundary, selection(labels.boundary) { $0.boundary = $1 })
                }
                Section("场景") {
                    picker("对局状态", Choices.game, selection(labels.game_state) { $0.game_state = $1 })
                    picker("阶段", Choices.phase, selection(labels.phase) { $0.phase = $1 })
                    picker("视角", Choices.view, selection(labels.view) { $0.view = $1 })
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
            }
            .disabled(store.frame == nil)
            Section {
                if store.mark?.labels == nil, store.frame != nil {
                    Button("保存当前标签") { store.update { _ in } }
                }
                Button("跳过此帧") { store.skip() }
                    .disabled(store.mark?.disposition == "skipped")
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { store.navigate(to: workspace.index - 1) } label: {
                    Label("上一张", systemImage: "chevron.left").frame(minHeight: 44)
                }.disabled(workspace.index == 0)
                Spacer(minLength: 12)
                Button { store.navigate(to: workspace.index + 1) } label: {
                    Label("下一张", systemImage: "chevron.right").labelStyle(.titleAndIcon).frame(minHeight: 44)
                }.disabled(workspace.index + 1 >= workspace.task.frames.count)
            }
            .padding(.horizontal, 20)
            .background(.bar)
        }
    }

    @ViewBuilder private func preview(_ request: FrameRequest) -> some View {
        LabeledContent("请求时间", value: "\(request.time_ms) 毫秒")
        if let cid = store.frame?.cid ?? request.source.cid ?? store.mark?.cid {
            LabeledContent("CID", value: String(cid))
        }
        if let frame = store.frame {
            Button {
                zoom = frame.image
            } label: {
                Image(uiImage: frame.image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开并缩放当前原帧")
            LabeledContent("实际 PTS") {
                Text("\(frame.evidence.pts_ms.formatted(.number.precision(.fractionLength(3)))) 毫秒")
                    .monospacedDigit()
            }
            Button("缩放查看原帧", systemImage: "arrow.up.left.and.arrow.down.right") { zoom = frame.image }
        } else if store.loading {
            ProgressView("正在读取原帧…")
        } else if let error = store.frameIssue {
            Label(error, systemImage: "exclamationmark.triangle")
            Button("重试取帧") { store.refresh() }
        }
        if let local = store.local {
            LabeledContent("本地视频", value: local.displayName)
        } else if store.canAttach {
            Button("绑定本地视频", systemImage: "folder") { attaching = true }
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

    private enum ImportKind { case task, video }
}

struct ExportedTask: Transferable {
    var task: TaskFile

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { item in
            let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appending(path: "frame-labels-v1.json")
            try item.task.json().write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}
