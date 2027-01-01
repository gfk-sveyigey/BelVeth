import SwiftUI
import UIKit

struct AnnotationPanel: Identifiable {
    enum Section {
        case scene, units, observations(Int), regions, info
        var key: String {
            switch self {
            case .scene: "scene"
            case .units: "units"
            case .observations(let index): "observations-\(index)"
            case .regions: "regions"
            case .info: "info"
            }
        }
        var title: String {
            switch self {
            case .scene: "场景与对局"
            case .units: "棋子标注"
            case .observations(let index): ObservationField.groups[index].0
            case .regions: "区域与遮挡"
            case .info: "帧信息与时间校准"
            }
        }
    }
    let section: Section
    let frameID: String
    let evidence: Evidence?
    let baseline: Labels
    var id: String { frameID + "-" + section.key }
}

// One sheet owns one local editing session. All nested lists stay in this
// NavigationStack; saving or cancelling always returns to the same frame.
struct AnnotationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var labels: Labels
    @State private var inputs: [ObservationInput]
    @State private var unitRegion = UnitRegion.board
    @State private var search = ""
    @State private var issue: String?
    @State private var saving = false
    @State private var previewTime: String
    let panel: AnnotationPanel
    let image: UIImage?
    let request: FrameRequest?
    let local: Bool
    let save: (Labels, Bool) throws -> FrameCompletion
    let preview: (Int64) -> Void
    private let originalInputs: [ObservationInput]

    init(panel: AnnotationPanel, image: UIImage?, request: FrameRequest?, local: Bool,
         save: @escaping (Labels, Bool) throws -> FrameCompletion, preview: @escaping (Int64) -> Void) {
        self.panel = panel; self.image = image; self.request = request; self.local = local
        self.save = save; self.preview = preview
        var entries = [ObservationInput]()
        if case .observations(let index) = panel.section {
            for field in ObservationField.groups[index].1 {
                let records = panel.baseline.observations?.filter { $0.field == field.id } ?? []
                if records.isEmpty { entries.append(ObservationInput(field: field)) }
                else { entries += records.map { ObservationInput(field: field, original: $0) } }
            }
        }
        originalInputs = entries
        _inputs = State(initialValue: entries)
        _labels = State(initialValue: panel.baseline)
        _previewTime = State(initialValue: String(request?.time_ms ?? 0))
    }

    private var isDirty: Bool { labels != panel.baseline || inputs != originalInputs }
    private var valid: Bool { inputs.allSatisfy(\.valid) }
    private var isInfo: Bool { if case .info = panel.section { return true }; return false }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                VStack(spacing: 0) {
                    PickerFramePreview(image: image, height: max(52, min(180, geometry.size.height * 0.28)), frameID: panel.frameID)
                    content
                }
            }
            .navigationTitle(panel.section.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isInfo ? "关闭" : "取消") { if !saving { dismiss() } }
                        .disabled(saving)
                        .accessibilityIdentifier("cancel-annotation-sheet")
                }
                if !isInfo {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { commit(advance: false) }
                            .disabled(!valid || saving)
                            .accessibilityIdentifier("save-annotation-sheet")
                    }
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("收起键盘") { endEditing() }
                        ToolbarCompletionButton(enabled: valid && !saving, identifier: "complete-sheet-keyboard", evidenceValue: "") {
                            commit(advance: true)
                        }
                        .frame(minWidth: 56, minHeight: 44)
                        .fixedSize()
                    }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isDirty || saving)
        .alert("操作未完成", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("好") { issue = nil }
        } message: { Text(issue ?? "") }
    }

    @ViewBuilder private var content: some View {
        if case .observations = panel.section {
            form.searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索标注项")
        } else { form }
    }
    private var form: some View {
        Form {
            switch panel.section {
            case .scene: scene
            case .units: units
            case .observations(let index): observations(index)
            case .regions: regions
            case .info: information
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("annotation-sheet-form")
    }

    private var scene: some View {
        Group {
            Section {
                choice("画面", Choices.game, $labels.game_state)
                choice("阶段", Choices.phase, $labels.phase)
                choice("视角", Choices.view, $labels.view)
            }
            Section("对局识别 · 可选") {
                TextField("局号（留空为未标）", text: $labels.match)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("match-field")
                choice("对局边界", Choices.boundary, $labels.boundary)
            }
        }
    }

    private var units: some View {
        Group {
            Section {
                Picker("区域", selection: $unitRegion) {
                    ForEach(UnitRegion.allCases) { region in Text(region.title).tag(region) }
                }.pickerStyle(.segmented)
            }
            Section(unitRegion.title) {
                ForEach(0..<unitRegion.count, id: \.self) { index in
                    let position = UnitPosition(region: unitRegion, index: index, frameID: panel.frameID)
                    NavigationLink {
                        UnitPicker(position: position, current: labels.units?[position.region][position.key], image: image) { mark in
                            var units = labels.units ?? UnitLabels()
                            units[position.region][position.key] = mark
                            labels.units = units.isEmpty ? nil : units
                        }
                    } label: {
                        LabeledContent(position.title, value: UnitRoster.display(labels.units?[position.region][position.key]))
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("unit-\(unitRegion.rawValue)-\(index)")
                }
            }
        }
    }

    @ViewBuilder private func observations(_ group: Int) -> some View {
        Section {
            Text("当前场景没有的项目选“不适用”；适用但被遮挡或看不清的项目选“不可见”。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        ForEach(ObservationField.groups[group].1.filter { search.isEmpty || $0.title.localizedStandardContains(search) }) { field in
            Section {
                ForEach(inputs.indices.filter { inputs[$0].field.id == field.id }, id: \.self) { index in
                    ObservationInputRow(input: $inputs[index], image: image, frameID: panel.frameID)
                }
                if field.locationPrompt != nil {
                    Button("添加\(field.title)", systemImage: "plus") { inputs.append(ObservationInput(field: field)) }
                        .accessibilityIdentifier("add-observation-" + field.id)
                }
            }
        }
    }

    private var regions: some View {
        Group {
            Section("画面区域") {
                ForEach(Choices.regions, id: \.0) { key, title in
                    NavigationLink(title) {
                        Form {
                            choice("归属", Choices.owner, dictionaryValue($labels.owners, key: key))
                            choice("可见性", Choices.visibility, dictionaryValue($labels.visibility, key: key))
                        }
                        .safeAreaInset(edge: .top) { PickerFramePreview(image: image, frameID: panel.frameID) }
                        .navigationTitle(title)
                    }
                }
            }
            Section("叠加内容") {
                choice("可判断范围", Choices.overlayState, Binding(get: { labels.overlay_status }, set: {
                    labels.overlay_status = $0
                    if $0 == "unknown" { labels.overlays = [] }
                }))
                ForEach(Choices.overlays, id: \.0) { key, title in
                    Toggle(title, isOn: Binding(get: { labels.overlays.contains(key) }, set: { enabled in
                        labels.overlays.removeAll { $0 == key }
                        if enabled { labels.overlays.append(key); if labels.overlay_status == "unknown" { labels.overlay_status = "partial" } }
                        labels.overlays.sort()
                    }))
                }
            }
        }
    }

    private var information: some View {
        Group {
            Section("当前截图") {
                LabeledContent("帧 ID", value: panel.frameID)
                if let request {
                    Text(request.source.title)
                    if let cid = request.source.cid { LabeledContent("CID", value: String(cid)) }
                }
                if let evidence = panel.evidence {
                    LabeledContent("实际 PTS", value: "\(evidence.pts_ms.formatted(.number.precision(.fractionLength(3)))) 毫秒")
                    LabeledContent("原始尺寸", value: "\(evidence.width) × \(evidence.height)")
                    Text(evidence.selection == "manual" ? "人工选帧" : "自动取帧").font(.subheadline)
                }
            }
            if local {
                Section("人工预览") {
                    TextField("整数毫秒", text: $previewTime).keyboardType(.numberPad)
                    Button("预览此时间") {
                        guard let ms = Int64(previewTime), (0...604_800_000).contains(ms) else {
                            issue = "请输入有效的非负整数毫秒。"; return
                        }
                        preview(ms)
                    }
                }
            }
        }
    }

    private func choice(_ title: String, _ values: [Choices.Entry], _ binding: Binding<String>) -> some View {
        Picker(title, selection: binding) { ForEach(values, id: \.0) { key, title in Text(key == "unknown" ? "未标" : title).tag(key) } }
            .pickerStyle(.menu)
    }
    private func dictionaryValue(_ binding: Binding<[String: String]>, key: String) -> Binding<String> {
        Binding(get: { binding.wrappedValue[key] ?? "unknown" }, set: { binding.wrappedValue[key] = $0 })
    }
    private func endEditing() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
    private func commit(advance: Bool) {
        guard !saving, valid else { return }
        saving = true
        endEditing()
        Task { @MainActor in
            await Task.yield()
            defer { saving = false }
            do { _ = try save(labels.applying(inputs), advance) }
            catch { issue = "内容仍保留在当前窗口。" + error.localizedDescription }
        }
    }
}

private struct ObservationInputRow: View {
    @Binding var input: ObservationInput
    @FocusState private var focused: Bool
    let image: UIImage?
    let frameID: String
    private var field: ObservationField { input.field }
    private static let catalogs: [String: UnitRoster] = {
        guard let url = Bundle.main.url(forResource: "observations-19.2", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: UnitRoster].self, from: data)) ?? [:]
    }()

    var body: some View {
        Group {
            Picker(field.title, selection: $input.state) {
                ForEach(ObservationInput.selectableStates, id: \.self) { state in
                    Text(SparseObservation.stateTitle(state)).tag(state)
                }
                if input.preservesLegacyState { Text(SparseObservation.stateTitle(input.state)).tag(input.state) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("state-" + field.id)
            .onChange(of: input.state) { _, state in focused = state == "known" }
            if input.isConfirmed {
                if let prompt = field.locationPrompt {
                    TextField(prompt, text: optional($input.draft.position))
                        .accessibilityLabel("位置")
                        .accessibilityIdentifier("position-" + field.id)
                }
                if field.id == "unit_star" || field.id == "sidebar_event_star" {
                    Picker("星级", selection: $input.reading) {
                        Text("请选择").tag("")
                        ForEach(1...4, id: \.self) { Text("\($0) 星").tag(String($0)) }
                    }
                } else {
                    TextField(field.inputPrompt, text: $input.reading)
                        .keyboardType(field.numeric ? .numbersAndPunctuation : .default)
                        .focused($focused)
                        .accessibilityLabel(field.title + "读数")
                        .accessibilityIdentifier("value-" + field.id)
                }
                if field.allowsQuantity {
                    TextField("数量（可留空）", text: $input.quantity).keyboardType(.numberPad)
                }
                catalog
                if field.locationPrompt != nil || input.original?.owner != nil || input.original?.visibility != nil || input.original?.note != nil {
                    NavigationLink("补充信息") {
                        ObservationDetails(input: $input)
                            .safeAreaInset(edge: .top) { PickerFramePreview(image: image, frameID: frameID) }
                    }
                }
                if !input.valid, !input.reading.isEmpty {
                    Text(field.numeric ? "请填写有效整数，并补全所需位置。" : "请补全名称和所需位置。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var catalog: some View {
        if let kind = field.catalog, let roster = kind == .champions ? UnitRoster.bundled : Self.catalogs[kind.rawValue] {
            NavigationLink("从图鉴选择") {
                ObservationGallery(roster: roster, selected: input.draft.stable_id, image: image) { entry in
                    input.reading = entry.name
                    input.draft.name = entry.name
                    input.draft.stable_id = entry.id
                    input.draft.catalog_version = roster.patch
                }
            }
        }
    }
    private func optional(_ binding: Binding<String?>) -> Binding<String> {
        Binding(get: { binding.wrappedValue ?? "" }, set: { binding.wrappedValue = $0.isEmpty ? nil : $0 })
    }
}

private struct ObservationDetails: View {
    @Binding var input: ObservationInput
    var body: some View {
        Form {
            if input.field.locationPrompt != nil || input.original?.owner != nil {
                Picker("归属", selection: optional($input.draft.owner)) {
                    Text("未标").tag("")
                    ForEach(Choices.owner, id: \.0) { key, title in Text(title).tag(key) }
                }
            }
            if input.original?.visibility != nil {
                Picker("区域可见性", selection: optional($input.draft.visibility)) {
                    Text("未标").tag("")
                    ForEach(Choices.visibility, id: \.0) { key, title in Text(title).tag(key) }
                }
            }
            if input.field.id == "unit_item" {
                TextField("所属棋子位置（可留空）", text: optional($input.draft.holder_position))
            }
            TextField("备注（可留空）", text: optional($input.draft.note), axis: .vertical)
        }
        .navigationTitle("补充信息")
    }
    private func optional(_ binding: Binding<String?>) -> Binding<String> {
        Binding(get: { binding.wrappedValue ?? "" }, set: { binding.wrappedValue = $0.isEmpty ? nil : $0 })
    }
}
