import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct NewTaskView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: LabelStore
    @State private var link = ""
    @State private var part = ""
    @State private var timestamps = ""
    @State private var automatic = true
    @State private var sampling = FrameSamplingPlan()
    @State private var authorized = false
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("片源") {
                    TextField("BV 号、完整链接或 b23.tv 短链接", text: $link)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("分 P（留空按链接，默认 1）", text: $part)
                        .keyboardType(.numberPad)
                    Text("使用本地视频时留空链接。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Toggle("我有权使用此视频进行标注", isOn: $authorized)
                    }
                }
                Section("取帧") {
                    Picker("时间来源", selection: $automatic) {
                        Text("自动生成").tag(true)
                        Text("手动时间戳").tag(false)
                    }
                    if automatic {
                        FrameSamplingOptions(plan: $sampling)
                        Text("获取视频后自动读取真实帧时间，无需填写毫秒。")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        TextEditor(text: $timestamps)
                            .frame(minHeight: 96)
                            .accessibilityLabel("时间戳（毫秒）")
                        Text("例如 500、1000、1500。支持换行或逗号分隔。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let issue { Section { Text(issue).foregroundStyle(.red) } }
                if store.importing { Section { ProgressView("正在读取片源信息…") } }
            }
            .disabled(store.importing)
            .interactiveDismissDisabled(store.importing)
            .navigationTitle("新建标注任务")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }.disabled(store.importing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建", systemImage: "plus") { submit() }
                        .disabled(store.importing || (automatic ? !sampling.valid : timestamps.isEmpty) ||
                                  (!link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !authorized))
                }
            }
        }
    }

    private func submit() {
        let tokens = timestamps.split { $0.isWhitespace || ["、", "，", ","].contains($0) }
        let numbers = tokens.compactMap { Int64($0) }
        let override = Int(part)
        guard (automatic && sampling.valid) || (!numbers.isEmpty && numbers.count == tokens.count &&
              numbers.allSatisfy({ (0...604_800_000).contains($0) })),
              part.isEmpty || override.map({ (1...10000).contains($0) }) == true else {
            issue = "请输入非负整数毫秒和有效分 P。"
            return
        }
        issue = nil
        Task {
            do {
                try await store.create(link: link, part: override, times: numbers, sampling: automatic ? sampling : nil)
                dismiss()
            } catch {
                issue = "无法创建任务。\(error.localizedDescription)"
            }
        }
    }
}

struct FrameSamplingOptions: View {
    @Binding var plan: FrameSamplingPlan
    var body: some View {
        Picker("方式", selection: $plan.mode) {
            Text("按间隔抽帧").tag(FrameSamplingPlan.Mode.interval)
            Text("原视频逐帧").tag(FrameSamplingPlan.Mode.everyFrame)
        }
        if plan.mode == .interval {
            LabeledContent("间隔（秒）") {
                TextField("例如 1", value: Binding(get: { Double(plan.interval_ms) / 1000 }, set: { seconds in
                    plan.interval_ms = seconds.isFinite && (0...604800).contains(seconds) ? Int64((seconds * 1000).rounded()) : 0
                }), format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel("取帧间隔，秒")
            }
        }
        Text("最多生成 10 万帧；长视频建议按间隔抽帧，图像仅在标注时解码。")
            .font(.footnote).foregroundStyle(.secondary)
    }
}

struct FrameSamplingSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: LabelStore
    @State private var plan: FrameSamplingPlan
    @State private var issue: String?
    init(store: LabelStore) {
        self.store = store
        _plan = State(initialValue: store.workspace?.pendingSampling?.plan ?? FrameSamplingPlan())
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("自动取帧") { FrameSamplingOptions(plan: $plan) }
                if let issue { Text(issue).foregroundStyle(.red) }
            }
            .navigationTitle("生成待标帧")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("生成") {
                        do { try store.configureSampling(plan); dismiss() }
                        catch { issue = error.localizedDescription }
                    }.disabled(!plan.valid || store.generating)
                }
            }
        }
    }
}

struct ZoomScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State private var magnification: CGFloat = 1
    let image: UIImage

    var body: some View {
        NavigationStack {
            ZoomableImage(image: image, magnification: $magnification)
                .background(.black)
                .navigationTitle("原帧")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭", systemImage: "xmark") { dismiss() }
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button("缩小", systemImage: "minus.magnifyingglass") {
                            magnification = max(1, magnification / 1.5)
                        }.disabled(magnification <= 1)
                        Button("放大", systemImage: "plus.magnifyingglass") {
                            magnification = min(6, magnification * 1.5)
                        }.disabled(magnification >= 6)
                    }
                }
        }
    }
}

struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    @Binding var magnification: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.backgroundColor = .black
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 6
        scroll.delegate = context.coordinator
        let content = context.coordinator.content
        content.translatesAutoresizingMaskIntoConstraints = false
        content.contentMode = .scaleAspectFit
        content.image = image
        content.isAccessibilityElement = true
        content.accessibilityLabel = "当前视频原帧"
        content.accessibilityTraits = .image
        scroll.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            content.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        context.coordinator.parent = self
        if abs(scroll.zoomScale - magnification) > 0.01 {
            scroll.setZoomScale(magnification, animated: false)
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: ZoomableImage
        let content = UIImageView()

        init(_ parent: ZoomableImage) { self.parent = parent }
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }
        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            let binding = parent.$magnification
            DispatchQueue.main.async { binding.wrappedValue = scrollView.zoomScale }
        }
    }
}

struct DocumentPicker: UIViewControllerRepresentable {
    let types: [UTType]
    let completion: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        controller.delegate = context.coordinator
        controller.allowsMultipleSelection = false
        return controller
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let completion: (URL?) -> Void
        private var completed = false

        init(completion: @escaping (URL?) -> Void) { self.completion = completion }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finish(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }

        private func finish(_ url: URL?) {
            guard !completed else { return }
            completed = true
            completion(url)
        }
    }
}

struct TaskListView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: LabelStore
    @State private var deleting: String?

    var body: some View {
        List {
            ForEach(store.library.workspaces.keys.sorted(), id: \.self) { id in
                if let workspace = store.library.workspaces[id] {
                    VStack(alignment: .leading, spacing: 4) {
                        Button {
                            store.switchTo(id)
                            if store.library.selected == id { dismiss() }
                        } label: {
                            VStack(alignment: .leading) {
                                Label(workspace.sources.first?.title ?? id, systemImage: "doc.text").font(.headline)
                                Text(id).font(.footnote).foregroundStyle(.secondary)
                                if store.library.selected == id {
                                    Label("当前任务", systemImage: "checkmark")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        Button("删除任务", systemImage: "trash", role: .destructive) { deleting = id }
                            .buttonStyle(.borderless)
                            .frame(minHeight: 44)
                            .accessibilityHint("先查看标注导出状态并确认删除")
                    }
                }
            }
        }
        .overlay {
            if store.library.workspaces.isEmpty {
                ContentUnavailableView("没有任务", systemImage: "list.bullet")
            }
        }
        .navigationTitle("任务列表")
        .alert("删除此任务？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { id in
            Button("删除", systemImage: "trash", role: .destructive) { store.removeTask(id) }
            Button("取消", systemImage: "xmark", role: .cancel) {}
        } message: { id in
            let warning = store.library.workspaces[id]?.hasUnexported == true
                ? "此任务有未导出的标注。删除后无法恢复。"
                : "此任务没有未导出的标注。"
            Text("\(warning) 将移除此任务与其本机缓存。")
        }
    }
}

struct UnitPosition: Identifiable {
    let region: UnitRegion
    let index: Int
    let frameID: String
    var key: String { region.key(at: index) }
    var title: String { region.title(at: index) }
    var id: String { "\(frameID)-\(region.rawValue)-\(key)" }
}

struct UnitRoster: Decodable {
    struct Champion: Decodable, Identifiable {
        let id: String
        let name: String
        let icon_path: String?

        var iconURL: URL? {
            guard let icon_path,
                  icon_path.range(of: "^tft-(champion|item)/[A-Za-z0-9_.-]+[.]png$", options: .regularExpression) != nil else { return nil }
            return URL(string: "https://ddragon.leagueoflegends.com/cdn/16.24.1/img/\(icon_path)")
        }
    }

    let patch: String
    let units: [Champion]

    static let bundled: UnitRoster? = {
        guard let url = Bundle.main.url(forResource: "roster-19.2", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(UnitRoster.self, from: data)
    }()

    static let statuses = [("empty", "明确为空"), ("occupied_unknown", "占用 · 身份未知"), ("hidden", "不可见")]

    static func display(_ mark: UnitMark?) -> String {
        guard let mark else { return "未标注" }
        if let name = mark.display_name { return name }
        if mark.state == "known" {
            if let roster = bundled, roster.patch == mark.patch,
               let champion = roster.units.first(where: { $0.id == mark.champion_id }) {
                return champion.name
            }
            return mark.champion_id ?? "身份未知"
        }
        return statuses.first { $0.0 == mark.state }?.1 ?? "未知"
    }
}

struct UnitPicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    let position: UnitPosition
    let current: UnitMark?
    var image: UIImage? = nil
    let choose: (UnitMark?) -> Void

    var body: some View {
        List {
                if search.isEmpty {
                    Section("位置状态") {
                        LabeledContent("当前标注", value: UnitRoster.display(current))
                        ForEach(UnitRoster.statuses, id: \.0) { state, label in
                            Button(label, systemImage: positionSymbol(state)) { set(UnitMark(state: state)) }
                        }
                        if current != nil {
                            Button("恢复为未标注", systemImage: "eraser", role: .destructive) { set(nil) }
                        }
                    }
                }

                if let roster = UnitRoster.bundled {
                    Section("中文棋子名册 · 补丁 \(roster.patch)") {
                        let matches = roster.units.filter {
                            search.isEmpty || $0.name.localizedStandardContains(search) || $0.id.localizedStandardContains(search)
                        }
                        if !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                           !matches.contains(where: { $0.name == search }) {
                            Button("记录可见名称“\(search)”", systemImage: "text.cursor") {
                                set(UnitMark(state: "visible_name", display_name: search.trimmingCharacters(in: .whitespacesAndNewlines)))
                            }
                        }
                        if matches.isEmpty { Text("未找到名录棋子").foregroundStyle(.secondary) }
                        GalleryGrid(entries: matches, selected: current?.champion_id) { champion in
                            set(UnitMark(state: "known", champion_id: champion.id, patch: roster.patch, display_name: champion.name))
                        }
                    }
                } else {
                    Section { Text("棋子名册不可用，仍可记录位置状态。") }
                }
            }
            .safeAreaInset(edge: .top) { PickerFramePreview(image: image, frameID: position.frameID) }
            .searchable(text: $search, prompt: "搜索中文名或 ID")
            .navigationTitle("\(position.region.title) · \(position.title)")
            .navigationBarTitleDisplayMode(.inline)
    }

    private func positionSymbol(_ state: String) -> String {
        switch state {
        case "empty": "square.dashed"
        case "hidden": "eye.slash"
        default: "questionmark.circle"
        }
    }

    private func set(_ mark: UnitMark?) {
        choose(mark)
        dismiss()
    }
}

struct GalleryGrid: View {
    let entries: [UnitRoster.Champion]
    let selected: String?
    let choose: (UnitRoster.Champion) -> Void
    @ScaledMetric(relativeTo: .body) private var tileWidth = 94.0

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 8)], spacing: 12) {
            ForEach(entries) { entry in
                Button {
                    choose(entry)
                } label: {
                    VStack(spacing: 4) {
                        AsyncImage(url: entry.iconURL) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFit()
                            } else {
                                Image(systemName: "square.dashed").foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                        Text(entry.name).foregroundStyle(.primary)
                        if entries.contains(where: { $0.id != entry.id && $0.name == entry.name }) {
                            Text(entry.id).font(.caption2).foregroundStyle(.secondary)
                        }
                        if selected == entry.id {
                            Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                        }
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 68)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(entry.name)
                .accessibilityHint(entry.id)
                .accessibilityAddTraits(selected == entry.id ? .isSelected : [])
            }
        }
    }
}

struct ObservationGallery: View {
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    let roster: UnitRoster
    let selected: String?
    var image: UIImage? = nil
    let choose: (UnitRoster.Champion) -> Void

    var body: some View {
        let entries = roster.units.filter {
            search.isEmpty || $0.name.localizedStandardContains(search) || $0.id.localizedStandardContains(search)
        }
        ScrollView {
            if entries.isEmpty { ContentUnavailableView.search(text: search) }
            GalleryGrid(entries: entries, selected: selected) { entry in
                choose(entry)
                dismiss()
            }
            .padding()
        }
        .searchable(text: $search, prompt: "搜索中文名或 ID")
        .safeAreaInset(edge: .top) { PickerFramePreview(image: image) }
        .navigationTitle("图鉴 · 补丁 \(roster.patch)")
    }
}

struct PickerFramePreview: View {
    let image: UIImage?
    var height: CGFloat? = nil
    var frameID: String = ""
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var zoom = false
    var body: some View {
        if let image {
            Button { zoom = true } label: {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity).frame(height: height ?? (verticalSizeClass == .compact ? 64 : 120))
            }
            .buttonStyle(.plain).accessibilityLabel("放大当前帧截图")
            .accessibilityIdentifier("sheet-frame-preview")
            .accessibilityValue(frameID)
            .background(Color(uiColor: .secondarySystemBackground))
            .fullScreenCover(isPresented: $zoom) { ZoomScreen(image: image) }
        }
    }
}
