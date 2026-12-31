import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct NewTaskView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: LabelStore
    @State private var link = ""
    @State private var part = ""
    @State private var timestamps = ""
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
                Section("分 P 内时间戳（毫秒）") {
                    TextEditor(text: $timestamps)
                        .frame(minHeight: 96)
                        .accessibilityLabel("时间戳（毫秒）")
                    Text("例如 500、1000、1500。支持换行或逗号分隔。")
                        .font(.footnote).foregroundStyle(.secondary)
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
                        .disabled(store.importing || timestamps.isEmpty ||
                                  (!link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !authorized))
                }
            }
        }
    }

    private func submit() {
        let tokens = timestamps.split { $0.isWhitespace || ["、", "，", ","].contains($0) }
        let numbers = tokens.compactMap { Int64($0) }
        let override = Int(part)
        guard !numbers.isEmpty, numbers.count == tokens.count,
              numbers.allSatisfy({ (0...604_800_000).contains($0) }),
              part.isEmpty || override.map({ (1...10000).contains($0) }) == true else {
            issue = "请输入非负整数毫秒和有效分 P。"
            return
        }
        issue = nil
        Task {
            do {
                try await store.create(link: link, part: override, times: numbers)
                dismiss()
            } catch {
                issue = "无法创建任务。\(error.localizedDescription)"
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
                                Label(workspace.task.frames.first?.source.title ?? id, systemImage: "doc.text").font(.headline)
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
        NavigationStack {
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
            .safeAreaInset(edge: .top) { PickerFramePreview(image: image) }
            .searchable(text: $search, prompt: "搜索中文名或 ID")
            .navigationTitle("\(position.region.title) · \(position.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }
                }
            }
        }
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

struct ObservationEdit: Identifiable {
    let frameID: String
    let field: ObservationField
    let record: SparseObservation?
    var id: String { "\(frameID)-\(field.id)-\(record?.id.uuidString ?? "new")" }
}

struct ObservationEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SparseObservation
    @State private var reading: String
    @State private var count: String
    let edit: ObservationEdit
    let image: UIImage?
    let save: (SparseObservation?) -> Void

    private static let catalogs: [String: UnitRoster] = {
        guard let url = Bundle.main.url(forResource: "observations-19.2", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: UnitRoster].self, from: data)) ?? [:]
    }()

    init(edit: ObservationEdit, image: UIImage? = nil, save: @escaping (SparseObservation?) -> Void) {
        self.edit = edit
        self.image = image
        self.save = save
        let current = edit.record ?? SparseObservation(field: edit.field.id)
        _draft = State(initialValue: current)
        _reading = State(initialValue: current.number.map(String.init) ?? current.name ?? "")
        _count = State(initialValue: current.count.map(String.init) ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("字段状态", selection: $draft.state) {
                        Text("已确认").tag("known")
                        Text("明确为空 / 无").tag("empty")
                        Text("不可见").tag("hidden")
                        Text("未知").tag("unknown")
                        Text("不适用").tag("not_applicable")
                    }
                    if let prompt = edit.field.locationPrompt {
                        TextField(prompt, text: optional($draft.position))
                            .accessibilityLabel("位置")
                    }
                    Picker("归属", selection: optional($draft.owner)) {
                        Text("未标").tag("")
                        ForEach(Choices.owner, id: \.0) { key, title in Text(title).tag(key) }
                    }
                    if edit.field.id == "unit_item" {
                        TextField("所属棋子位置，如 board:1,2", text: optional($draft.holder_position))
                    }
                    Picker("区域可见性", selection: optional($draft.visibility)) {
                        Text("未标").tag("")
                        ForEach(Choices.visibility, id: \.0) { key, title in Text(title).tag(key) }
                    }
                }
                if draft.state == "known" {
                    Section {
                        if edit.field.id == "unit_star" || edit.field.id == "sidebar_event_star" {
                            Picker("可见星级", selection: $reading) {
                                Text("请选择").tag("")
                                ForEach(1...4, id: \.self) { count in Text("\(count) 星").tag(String(count)) }
                            }
                        } else {
                            TextField(edit.field.numeric ? "可见整数" : "画面名称或可见状态", text: $reading)
                                .keyboardType(edit.field.numeric ? .numbersAndPunctuation : .default)
                                .onChange(of: reading) { _, name in
                                    if name != draft.name { draft.stable_id = nil; draft.catalog_version = nil }
                                }
                        }
                        if !edit.field.numeric {
                            TextField("可见数量（可留空）", text: $count).keyboardType(.numberPad)
                            catalogMatches
                        }
                    }
                }
                Section {
                    TextField("同帧细节（可留空）", text: optional($draft.note), axis: .vertical)
                    if edit.record != nil {
                        Button("恢复为未标", systemImage: "eraser", role: .destructive) {
                            save(nil)
                            dismiss()
                        }
                    }
                }
            }
            .safeAreaInset(edge: .top) { PickerFramePreview(image: image) }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(edit.field.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", systemImage: "checkmark") {
                        save(prepared)
                        dismiss()
                    }
                    .disabled(!prepared.valid || (draft.state == "known" && !edit.field.numeric && !count.isEmpty && Int(count) == nil))
                }
            }
        }
    }

    @ViewBuilder private var catalogMatches: some View {
        if let choice = edit.field.catalog,
           let roster = choice == .champions ? UnitRoster.bundled : Self.catalogs[choice.rawValue] {
            NavigationLink {
                ObservationGallery(roster: roster, selected: draft.stable_id, image: image) { entry in
                    draft.name = entry.name
                    reading = entry.name
                    draft.stable_id = entry.id
                    draft.catalog_version = roster.patch
                }
            } label: {
                Label("打开可搜索图鉴", systemImage: "square.grid.2x2")
            }
            if let id = draft.stable_id {
                LabeledContent("名录 ID", value: id)
            }

        }
    }

    private var prepared: SparseObservation {
        var result = draft
        result.position = clean(draft.position)
        result.holder_position = clean(draft.holder_position)
        result.note = clean(draft.note)
        result.name = draft.state == "known" && !edit.field.numeric ? clean(reading) : nil
        result.number = draft.state == "known" && edit.field.numeric ? clean(reading).flatMap { Int($0) } : nil
        result.count = draft.state == "known" && !edit.field.numeric ? Int(count) : nil
        if result.name == nil {
            result.stable_id = nil
            result.catalog_version = nil
        }
        return result
    }

    private func clean(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    private func optional(_ value: Binding<String?>) -> Binding<String> {
        Binding(get: { value.wrappedValue ?? "" }, set: { value.wrappedValue = $0.isEmpty ? nil : $0 })
    }
}

struct PickerFramePreview: View {
    let image: UIImage?
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var zoom = false
    var body: some View {
        if let image {
            Button { zoom = true } label: {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity).frame(height: verticalSizeClass == .compact ? 64 : 120)
            }
            .buttonStyle(.plain).accessibilityLabel("放大当前帧截图")
            .background(Color(uiColor: .secondarySystemBackground))
            .fullScreenCover(isPresented: $zoom) { ZoomScreen(image: image) }
        }
    }
}

struct SparseObservationFields: View {
    let observations: [SparseObservation]
    let frameID: String
    let edit: (ObservationEdit) -> Void

    var body: some View {
        DisclosureGroup("常用观测") {
            ForEach(Array(ObservationField.groups.prefix(3)), id: \.0) { title, fields in
                group(title, fields: fields)
            }
        }
        DisclosureGroup("扩展观测") {
            ForEach(Array(ObservationField.groups.dropFirst(3)), id: \.0) { title, fields in
                group(title, fields: fields)
            }
        }
    }

    private func group(_ title: String, fields: [ObservationField]) -> some View {
        DisclosureGroup(title) {
            ForEach(fields) { field in
                let records = observations.filter { $0.field == field.id }
                if records.isEmpty {
                    Button(field.title, systemImage: "plus.circle") { edit(ObservationEdit(frameID: frameID, field: field, record: nil)) }
                        .accessibilityHint("此字段未标")
                } else {
                    DisclosureGroup("\(field.title) · \(records.count) 条") {
                        ForEach(records) { record in
                            Button {
                                edit(ObservationEdit(frameID: frameID, field: field, record: record))
                            } label: {
                                LabeledContent {
                                    Text(summary(record))
                                } label: {
                                    Label(record.position ?? field.title, systemImage: "pencil")
                                }
                            }
                        }
                        if field.locationPrompt != nil {
                            Button("添加位置", systemImage: "plus") {
                                edit(ObservationEdit(frameID: frameID, field: field, record: nil))
                            }
                        }
                    }
                }
            }
        }
    }

    private func summary(_ record: SparseObservation) -> String {
        switch record.state {
        case "known": return record.name ?? record.number.map(String.init) ?? "已确认"
        case "empty": return "明确为空 / 无"
        case "hidden": return "不可见"
        case "not_applicable": return "不适用"
        default: return "未知"
        }
    }
}
