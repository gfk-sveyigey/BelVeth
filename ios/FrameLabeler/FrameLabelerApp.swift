import SwiftUI
import UIKit
import UniformTypeIdentifiers

@main
struct FrameLabelerApp: App {
    @UIApplicationDelegateAdaptor(DownloadAppDelegate.self) private var delegate
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            LabelerView().preferredColorScheme(ProcessInfo.processInfo.arguments.contains("--ui-dark-appearance") ? .dark : nil)
            #else
            LabelerView()
            #endif
        }
    }
}

final class DownloadAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        DownloadManager.shared.recover()
        return true
    }
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == BackgroundTransport.identifier else { completionHandler(); return }
        DownloadManager.shared.connectBackground(completion: completionHandler)
    }
}

private enum LabelRoute: Hashable { case frames, editor, tasks }
private enum ImportKind: String, Identifiable {
    case task, video
    var id: String { rawValue }
    var types: [UTType] {
        self == .task ? [.json] : [.mpeg4Movie, .quickTimeMovie] + [UTType(filenameExtension: "m4v")].compactMap { $0 }
    }
}

struct LabelerView: View {
    @StateObject private var store = LabelStore()
    @StateObject private var downloads = DownloadManager.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var path = [LabelRoute]()
    @State private var fileType: ImportKind?
    @State private var creating = false
    @State private var samplingSettings = false
    @State private var exporting = false
    @State private var exportTask: TaskFile?
    @State private var confirmingDetach = false
    #if DEBUG
    @State private var activityEvidence = ""
    #endif

    var body: some View {
        NavigationStack(path: $path) {
            acquisition
                .navigationTitle("获取视频")
                .navigationDestination(for: LabelRoute.self) { route in
                    switch route {
                    case .frames: FrameListView(store: store) { index, relabel in
                        store.openFrame(index, relabel: relabel)
                        path.append(.editor)
                    }
                    case .editor: FrameEditorView(store: store)
                    case .tasks: TaskListView(store: store)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button("新建任务", systemImage: "plus") { creating = true }
                            Button("导入任务 JSON", systemImage: "doc.badge.plus") { fileType = .task }
                            Button("任务列表", systemImage: "list.bullet") { path.append(.tasks) }
                            if let task = store.workspace?.task, !task.frames.isEmpty {
                                Button("导出已保存标注", systemImage: "square.and.arrow.up") {
                                    exportTask = task; exporting = true
                                }
                            }
                        } label: { Label("任务操作", systemImage: "ellipsis.circle") }
                        .disabled(store.importing)
                    }
                }
                .sheet(isPresented: $creating) { NewTaskView(store: store) }
                .sheet(isPresented: $samplingSettings) { FrameSamplingSettingsView(store: store) }
                .sheet(item: $fileType) { kind in
                    DocumentPicker(types: kind.types) { url in
                        if let url {
                            if kind == .video { store.attach(url) } else { store.importTask(url) }
                        }
                        fileType = nil
                    }
                }
                .fileExporter(isPresented: $exporting, document: exportTask.map { TaskDocument(task: $0) },
                              contentType: .json, defaultFilename: "frame-labels-v\(exportTask?.schema_version ?? 1).json") { result in
                    defer { exportTask = nil }
                    switch result {
                    case .success: if let exportTask { store.recordExport(exportTask) }
                    case .failure(let error): store.issue = "无法导出 JSON。\(error.localizedDescription)"
                    }
                }
        }
        .alert("解绑当前分 P 的本地视频？", isPresented: $confirmingDetach) {
            Button("解绑", role: .destructive) { store.detach() }
            Button("取消", role: .cancel) {}
        } message: { Text("任务和标注保留，仅移除对应本地视频副本。") }
        .alert("操作未完成", isPresented: Binding(get: { store.issue != nil || downloads.issue != nil }, set: {
            if !$0 { store.issue = nil; downloads.issue = nil }
        })) {
            Button("好", role: .cancel) { store.issue = nil; downloads.issue = nil }
        } message: { Text(store.issue ?? downloads.issue ?? "") }
        .onChange(of: scenePhase) { _, phase in if phase == .active { downloads.recover() } }
        .onReceive(downloads.$ledger) { _ in
            Task { @MainActor in
                store.generateFramesIfReady()
                if store.frame == nil, !store.loading, let request = store.request, let workspace = store.workspace,
                   store.videoURL(request.source, in: workspace) != nil { store.refresh() }
            }
        }
        .onReceive(store.$library) { library in
            if store.libraryRecovered { downloads.syncOwners(library) }
            Task { @MainActor in store.generateFramesIfReady() }
        }
        .task {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--ui-activity-sample") {
                try? await Task.sleep(for: .seconds(1))
                activityEvidence = await DownloadActivities.showEvidenceSample()
            }
            #endif
        }
        .onOpenURL { url in
            guard url.scheme == "belveth-labeler", url.host == "download",
                  let id = UUID(uuidString: url.lastPathComponent), let job = downloads.ledger.jobs[id],
                  let taskID = job.taskIDs.sorted().first(where: { store.library.workspaces[$0] != nil }) else { return }
            store.switchTo(taskID)
            if let index = store.workspace?.task.frames.firstIndex(where: { $0.source.key == job.clip.key }) { store.navigate(to: index) }
            path = []
        }
    }

    private var acquisition: some View {
        Form {
            #if DEBUG
            if !activityEvidence.isEmpty { Section { Text(activityEvidence).accessibilityIdentifier("activity-evidence-status") } }
            #endif
            if let workspace = store.workspace {
                Section {
                    LabeledContent("当前任务", value: workspace.sources.first?.title ?? "标注任务")
                    ProgressView(value: Double(workspace.task.results?.count ?? 0), total: Double(max(1, workspace.task.frames.count))) {
                        Text("已处理 \(workspace.task.results?.count ?? 0) / \(workspace.task.frames.count) 帧")
                    }
                    if workspace.drafts?.isEmpty == false {
                        Label("\(workspace.drafts?.count ?? 0) 帧有本机草稿，进入后可继续", systemImage: "pencil.line")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Button { path.append(.frames) } label: {
                        Label("进入帧列表", systemImage: "rectangle.stack")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("open-frame-list")
                    if workspace.task.frames.isEmpty {
                        if let pending = workspace.pendingSampling { Text("视频就绪后自动生成 · " + pending.plan.title).font(.subheadline) }
                        if store.generating { ProgressView("正在读取视频帧时间…") }
                        if let issue = store.generationIssue {
                            Text(issue).font(.footnote).foregroundStyle(.secondary)
                            Button("重试自动取帧") { store.generateFramesIfReady(retry: true) }.disabled(store.generating)
                        }
                        Button("设置自动取帧…") { samplingSettings = true }.disabled(store.generating)
                    }
                    if workspace.removedFrames?.isEmpty == false {
                        Button("撤销删除上一帧", systemImage: "arrow.uturn.backward") { store.undoRemoveFrame() }.disabled(store.generating)
                    }
                }
                ForEach(sources(workspace), id: \.key) { clip in
                    Section(clip.title) {
                        SourceAcquisitionView(store: store, downloads: downloads, workspace: workspace, clip: clip) {
                            select(clip, in: workspace); fileType = .video
                        } detach: {
                            select(clip, in: workspace); confirmingDetach = true
                        }
                    }
                }
            } else {
                Section {
                    ContentUnavailableView("准备标注视频", systemImage: "film.stack", description: Text("新建任务自动取帧，或导入已有任务。"))
                    Button("新建任务", systemImage: "plus") { creating = true }.frame(minHeight: 44)
                    Button("导入任务 JSON", systemImage: "doc.badge.plus") { fileType = .task }.frame(minHeight: 44)
                }
            }
            if store.importing { Section { ProgressView("正在导入副本…") } }
            Section {
                DisclosureGroup("使用与构建信息") {
                    Text("下载交给系统后台传输。切后台后进度可能稍后更新；返回 App 会对齐状态。系统强退后需重新打开 App 并重试。")
                    Text("只使用你有权标注的视频。标注保存在本机，导出仅含已保存结果；草稿需在对应帧点完成或保存本帧。")
                    Text(buildIdentity).monospacedDigit()
                }
                .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .disabled(store.importing)
    }
    private var buildIdentity: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let commit = String((info["BelVethBuildCommit"] as? String ?? "").prefix(8))
        return "版本 \(info["CFBundleShortVersionString"] as? String ?? "1.1") (\(info["CFBundleVersion"] as? String ?? ""))\(commit.isEmpty ? "" : " · " + commit)"
    }
    private func sources(_ workspace: Workspace) -> [Clip] {
        workspace.sources
    }
    private func select(_ clip: Clip, in workspace: Workspace) {
        store.selectSource(clip)
    }
}

private struct SourceAcquisitionView: View {
    @ObservedObject var store: LabelStore
    @ObservedObject var downloads: DownloadManager
    let workspace: Workspace
    let clip: Clip
    let attach: () -> Void
    let detach: () -> Void
    @State private var cancelling = false
    var body: some View {
        Group {
            if let local = workspace.videos[clip.key] {
                Label("已获取 · 本地视频", systemImage: "checkmark.circle")
                Text(local.displayName).font(.subheadline).foregroundStyle(.secondary)
                Button("换绑本地视频", systemImage: "folder") { attach() }
                Button("解绑本地视频", systemImage: "link.badge.minus", role: .destructive) { detach() }
            } else if let job = downloads.job(for: clip) {
                Label(job.phase == .ready && !job.meetsVideoQuality ? "旧缓存待升级" : job.phase.title,
                      systemImage: job.phase == .ready && job.meetsVideoQuality ? "checkmark.circle" : "arrow.down.circle")
                if job.phase == .ready, let dimensions = job.verifiedDimensions, job.meetsVideoQuality {
                    Text("已校验 \(dimensions.description) · 720p 及以上").font(.subheadline).foregroundStyle(.secondary)
                } else if job.phase == .ready, !job.meetsVideoQuality {
                    Text("旧视频未通过 720p 尺寸校验，请重新获取。原文件与已有标注保留。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if job.phase == .downloading {
                    if let fraction = job.fraction { ProgressView(value: fraction) }
                    else { ProgressView().progressViewStyle(.linear) }
                    Text(job.byteText).font(.subheadline).monospacedDigit()
                } else if job.phase.active { ProgressView(job.phase == .verifying ? "下载已完成，正在校验视频…" : "正在查询分 P 与可用视频轨…") }
                if let issue = job.issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
                if job.phase.active {
                    Button("取消下载", systemImage: "xmark") { cancelling = true }
                } else if job.phase != .ready || store.videoURL(clip, in: workspace) == nil {
                    Button("重试获取", systemImage: "arrow.clockwise") { store.acquire(clip, in: workspace) }
                } else {
                    Text("视频已保存在本机，打开帧时取帧。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if !job.phase.active { Button("改用本地视频", systemImage: "folder") { attach() } }
            } else if store.videoURL(clip, in: workspace) != nil {
                Label("已获取 · 可离线取帧", systemImage: "checkmark.circle")
                Button("换绑本地视频", systemImage: "folder") { attach() }
            } else {
                if clip.bvid != nil {
                    Button("下载授权视频", systemImage: "arrow.down.circle") { store.acquire(clip, in: workspace) }
                        .frame(minHeight: 44)
                }
                Button("绑定本地视频", systemImage: "folder") { attach() }.frame(minHeight: 44)
                Text("获取至少 720p 的独立视频轨；不满足时会说明原因。同一视频与分 P 共用一份下载。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .alert("取消当前视频下载？", isPresented: $cancelling) {
            Button("取消下载", role: .destructive) { if let job = downloads.job(for: clip) { downloads.cancel(job.id) } }
            Button("继续下载", role: .cancel) {}
        } message: { Text("已传输部分将丢弃，之后可重试。已有截图标注和其他视频不受影响。") }
    }
}

struct FrameListView: View {
    @ObservedObject var store: LabelStore
    let open: (Int, Bool) -> Void
    var body: some View {
        List {
            if let workspace = store.workspace {
                Section {
                    ForEach(Array(workspace.task.frames.enumerated()), id: \.element.id) { index, request in
                        let mark = workspace.task.results?[request.id]
                        HStack(spacing: 12) {
                            Button { open(index, false) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("第 \(index + 1) 帧 · \(request.time_ms) 毫秒").foregroundStyle(.primary)
                                    Text("\(request.source.title) · \(workspace.drafts?[request.id] != nil ? "草稿" : mark.map { $0.disposition == "skipped" ? "已跳过" : "已标注" } ?? "待标注")")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Button(mark == nil ? "标注" : "重标") { open(index, mark != nil) }
                                .buttonStyle(.bordered).frame(minHeight: 44)
                                .accessibilityLabel("第 \(index + 1) 帧\(mark == nil ? "标注" : "一键重标")")
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("删除", role: .destructive) { store.removeFrame(id: request.id) }
                        }
                    }
                } footer: { Text("草稿自动保存在本机。点完成保存并进入下一帧，最后一帧返回列表；左滑可删除无用帧，删除可撤销，原视频保留。") }
            }
        }
        .overlay {
            if store.workspace?.task.frames.isEmpty == true {
                ContentUnavailableView("没有待标帧", systemImage: "rectangle.stack",
                    description: Text(store.workspace?.pendingSampling == nil ? "可撤销删除，或返回获取视频页自动生成。" : "视频就绪后会自动生成待标帧。"))
            }
        }
        .navigationTitle("帧列表")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.workspace?.removedFrames?.isEmpty == false {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("撤销删除上一帧", systemImage: "arrow.uturn.backward") { store.undoRemoveFrame() }
                        .disabled(store.generating)
                }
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
        FileWrapper(regularFileWithContents: try task.validated().json())
    }
}
