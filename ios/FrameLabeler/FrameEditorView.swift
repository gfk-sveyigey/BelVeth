import SwiftUI
import UIKit

struct FrameEditorView: View {
    @ObservedObject var store: LabelStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var unitPosition: UnitPosition?
    @State private var observationEdit: ObservationEdit?
    @State private var zoom: UIImage?
    @State private var previewTime = ""
    @State private var enteringPreview = false
    @State private var confirmingCandidate = false
    @State private var submitting = false
    @FocusState private var matchFocused: Bool
    private var picture: UIImage? { (store.frame ?? store.candidate).map { UIImage(cgImage: $0.image) } }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                fixedPreview(height: max(56, min(240, geometry.size.height * 0.34)))
                if let request = store.request { fields(request).id(request.id) }
            }
        }
        .navigationTitle(store.workspace.map { "第 \($0.index + 1) / \($0.task.frames.count) 帧" } ?? "标注")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { editorToolbar }
        .sheet(item: $unitPosition) { position in
            UnitPicker(position: position, current: store.editingLabels?.units?[position.region][position.key], image: picture) { mark in
                guard store.request?.id == position.frameID else { return }
                store.update { labels in
                    var units = labels.units ?? UnitLabels()
                    units[position.region][position.key] = mark
                    labels.units = units.isEmpty ? nil : units
                }
            }
        }
        .sheet(item: $observationEdit) { edit in
            ObservationEditor(edit: edit, image: picture) { replacement in
                guard store.request?.id == edit.frameID else { return }
                store.update { labels in
                    var records = labels.observations ?? []
                    if let id = edit.record?.id, let index = records.firstIndex(where: { $0.id == id }) {
                        if let replacement { records[index] = replacement } else { records.remove(at: index) }
                    } else if let replacement { records.append(replacement) }
                    labels.observations = records.isEmpty ? nil : records
                }
            }
            .interactiveDismissDisabled()
        }
        .fullScreenCover(isPresented: Binding(get: { zoom != nil }, set: { if !$0 { zoom = nil } })) {
            if let zoom { ZoomScreen(image: zoom) }
        }
        .alert("预览指定时间", isPresented: $enteringPreview) {
            TextField("毫秒", text: $previewTime).keyboardType(.numberPad)
            Button("预览") {
                if let ms = Int64(previewTime), (0...604_800_000).contains(ms) { store.refresh(previewAt: ms) }
                else { store.issue = "请输入有效的非负整数毫秒。" }
            }
            Button("取消", role: .cancel) {}
        } message: { Text("按当前文件的容器时间轴输入毫秒值。") }
        .alert("使用这张人工选帧？", isPresented: $confirmingCandidate) {
            Button("使用此帧") { store.confirmCandidate() }
            Button("取消", role: .cancel) { store.refresh() }
        } message: { Text("不同画面从空白草稿开始；新标注保存成功前保留旧记录。") }
    }

    private func fixedPreview(height: CGFloat) -> some View {
        VStack(spacing: 4) {
            if let picture {
                Button { zoom = picture } label: {
                    Image(uiImage: picture).resizable().scaledToFit()
                        .frame(maxWidth: .infinity).frame(height: height)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .padding(8).background(.regularMaterial, in: Circle()).padding(6)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("缩放当前帧截图，\(store.request?.time_ms ?? 0) 毫秒")
                .accessibilityValue(store.request?.id ?? "")
                .accessibilityIdentifier("fixed-frame-preview")
            } else {
                VStack(spacing: 8) {
                    if store.loading { ProgressView("取帧中…") }
                    else { Label("尚无截图", systemImage: "photo") }
                }
                .frame(maxWidth: .infinity).frame(height: height)
            }
            HStack {
                Text("\(store.request?.time_ms ?? 0) 毫秒").monospacedDigit()
                Spacer()
                Text(store.hasDraft ? "草稿已保存" : store.mark.map { $0.disposition == "skipped" ? "已跳过" : "已标注" } ?? "待标注")
            }
            .font(.caption).foregroundStyle(.secondary).padding(.horizontal).padding(.bottom, 4)
        }
        .background(Color(uiColor: .secondarySystemBackground))
    }

    private func fields(_ request: FrameRequest) -> some View {
        let labels = store.editingLabels ?? Labels()
        return Form {
            if let issue = store.frameIssue {
                Section {
                    Text(issue).font(.subheadline)
                    Button("重试取帧", systemImage: "arrow.clockwise") { store.refresh() }
                }
            } else if store.frame == nil, !store.loading, store.candidate == nil {
                Section { Text("返回获取视频页，下载或绑定此分 P 后即可标注。") }
            }
            if store.candidate != nil {
                Section {
                    Label("人工预览 · 尚未选用", systemImage: "eye")
                    Button("选用预览帧", systemImage: "checkmark") { confirmingCandidate = true }
                    Button("返回原帧", systemImage: "arrow.uturn.backward") { store.refresh() }
                }
            }
            Group {
                Section("场景") {
                    picker("画面", Choices.game, labels.game_state) { $0.game_state = $1 }
                    picker("阶段", Choices.phase, labels.phase) { $0.phase = $1 }
                    picker("视角", Choices.view, labels.view) { $0.view = $1 }
                }
                Section {
                    DisclosureGroup("棋子标注") { unitFields(labels, request: request) }
                    DisclosureGroup("可见信息 · \(labels.observations?.count ?? 0) 条") {
                        SparseObservationFields(observations: labels.observations ?? [], frameID: request.id) { observationEdit = $0 }
                    }
                    DisclosureGroup("区域、边界与叠加层") { advancedFields(labels, frameID: request.id) }
                }
                Section {
                    if let status = store.status { Text(status).font(.footnote).foregroundStyle(.secondary) }
                    if store.draft?.clearedLabels != nil {
                        Button("撤销清空本帧", systemImage: "arrow.uturn.backward") { store.restoreDraft(undoClear: true) }
                    }
                    if store.hasDraft {
                        Button(store.mark == nil ? "丢弃本帧草稿" : "恢复本帧已保存标注", systemImage: "arrow.uturn.backward") { store.restoreDraft() }
                    }
                    if store.canRestorePrevious {
                        Button("恢复本帧上一版标注", systemImage: "clock.arrow.circlepath") { store.restorePrevious() }
                    }
                }
            }
            .disabled(store.frame == nil)
            Section {
                DisclosureGroup("帧信息与时间校准") {
                    LabeledContent("帧 ID", value: request.id)
                    Text(request.source.title)
                    if let cid = store.frame?.cid ?? request.source.cid ?? store.mark?.cid { LabeledContent("CID", value: String(cid)) }
                    if let evidence = (store.frame ?? store.candidate)?.evidence {
                        LabeledContent("实际 PTS", value: "\(evidence.pts_ms.formatted(.number.precision(.fractionLength(3)))) 毫秒")
                        LabeledContent("原始尺寸", value: "\(evidence.width) × \(evidence.height)")
                        Text(evidence.selection == "manual" ? "人工选帧" : "自动取帧").font(.footnote)
                    }
                    if store.local != nil, !store.loading {
                        Button("人工预览时间", systemImage: "clock") {
                            previewTime = String(request.time_ms); enteringPreview = true
                        }
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("frame-edit-form")
    }

    private func unitFields(_ labels: Labels, request: FrameRequest) -> some View {
        ForEach(UnitRegion.allCases) { region in
            let marks = labels.units?[region] ?? [:]
            DisclosureGroup("\(region.title) · 已标 \(marks.count) 处") {
                if region == .board { picker("棋盘归属", Choices.owner, labels.owners["board"] ?? "unknown") { $0.owners["board"] = $1 } }
                ForEach(0..<region.count, id: \.self) { index in
                    let position = UnitPosition(region: region, index: index, frameID: request.id)
                    Button { unitPosition = position } label: {
                        LabeledContent(position.title, value: UnitRoster.display(marks[position.key]))
                    }
                    .frame(minHeight: 44)
                }
            }
        }
    }
    private func advancedFields(_ labels: Labels, frameID: String) -> some View {
        Group {
            picker("边界", Choices.boundary, labels.boundary) { $0.boundary = $1 }
            TextField("局号（留空为未知）", text: Binding(get: { store.editingLabels?.match ?? "" }, set: { value in
                guard store.request?.id == frameID else { return }
                store.update { $0.match = value }
            }))
                .textInputAutocapitalization(.never).autocorrectionDisabled().focused($matchFocused)
                .accessibilityIdentifier("match-field")
            ForEach(Choices.regions, id: \.0) { key, name in
                DisclosureGroup(name) {
                    picker("归属", Choices.owner, labels.owners[key] ?? "unknown") { $0.owners[key] = $1 }
                    picker("可见性", Choices.visibility, labels.visibility[key] ?? "unknown") { $0.visibility[key] = $1 }
                }
            }
            picker("叠加层状态", Choices.overlayState, labels.overlay_status) {
                $0.overlay_status = $1
                if $1 == "unknown" { $0.overlays = [] }
            }
            DisclosureGroup("可见叠加层 · \(labels.overlays.count) 项") {
                ForEach(Choices.overlays, id: \.0) { key, name in
                    Toggle(name, isOn: Binding(get: { store.editingLabels?.overlays.contains(key) == true }, set: { enabled in
                        store.update {
                            $0.overlays.removeAll { $0 == key }
                            if enabled { $0.overlays.append(key); if $0.overlay_status == "unknown" { $0.overlay_status = "partial" } }
                            $0.overlays.sort()
                        }
                    }))
                }
            }
        }
    }
    private func picker(_ title: String, _ choices: [Choices.Entry], _ value: String,
                        apply: @escaping (inout Labels, String) -> Void) -> some View {
        Picker(title, selection: Binding(get: { value }, set: { value in store.update { apply(&$0, value) } })) {
            ForEach(choices, id: \.0) { key, title in Text(title).tag(key) }
        }
        .pickerStyle(.menu)
    }
    private func completionButton(keyboard: Bool = false) -> some View {
        let frameID = store.request?.id
        return ToolbarCompletionButton(
            enabled: store.frame != nil && !store.loading && !store.importing && !store.completing && !submitting,
            identifier: keyboard ? "complete-frame-keyboard" : "complete-frame",
            evidenceValue: completionEvidenceValue
        ) {
            guard !submitting, let frameID else { return }
            submitting = true
            matchFocused = false
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            // End text editing before taking the snapshot. Retain the originating ID
            // so a late binding/second tap cannot write into the following frame.
            Task { @MainActor in
                await Task.yield()
                defer { submitting = false }
                if store.finishFrame(expectedID: frameID) == .finished { dismiss() }
            }
        }
        .frame(minWidth: 56, minHeight: 44)
        .fixedSize()
    }

    private var completionEvidenceValue: String {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-fixture") { return colorScheme == .dark ? "dark" : "light" }
        #endif
        return ""
    }

    @ToolbarContentBuilder private var editorToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("保存本帧") { _ = store.completeFrame() }
                    .disabled(store.frame == nil || submitting)
                    .accessibilityIdentifier("save-frame")
                Button("一键重标", systemImage: "pencil.circle") { store.beginRelabel() }
                    .disabled(store.frame == nil)
                Button("清空本帧草稿", systemImage: "eraser") { store.beginRelabel(clear: true) }
                    .disabled(store.frame == nil)
                Button("跳过此帧", systemImage: "forward.end") { store.skip() }
            } label: { Label("本帧操作", systemImage: "ellipsis.circle") }
        }
        ToolbarItem(placement: .bottomBar) {
            Button("上一帧", systemImage: "chevron.left") { if let index = store.workspace?.index { store.openFrame(index - 1) } }
                .labelStyle(.iconOnly).accessibilityLabel("上一帧")
                .disabled(store.workspace?.index == 0 || store.importing || submitting || store.completing)
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) { completionButton() }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            Button("下一帧", systemImage: "chevron.right") { if let index = store.workspace?.index { store.openFrame(index + 1) } }
                .labelStyle(.iconOnly).accessibilityLabel("下一帧")
                .disabled((store.workspace.map { $0.index + 1 >= $0.task.frames.count } ?? true) || store.importing || submitting || store.completing)
        }
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("收起键盘") { matchFocused = false }
            completionButton(keyboard: true)
        }
    }
}

// An automatic SwiftUI toolbar Button becomes a 36pt native bar item, ignoring
// a minimum frame on its Text label. Host a standard UIButton as a custom item
// so its intrinsic control/hit area (not only the text) remains at least 44pt.
private struct ToolbarCompletionButton: UIViewRepresentable {
    let enabled: Bool
    let identifier: String
    let evidenceValue: String
    let action: () -> Void

    final class Control: UIButton {
        override var intrinsicContentSize: CGSize {
            let size = super.intrinsicContentSize
            return CGSize(width: max(56, size.width), height: max(44, size.height))
        }
    }
    final class Coordinator {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
    }
    func makeCoordinator() -> Coordinator { Coordinator(action: action) }
    func makeUIView(context: Context) -> Control {
        let button = Control(type: .system)
        button.setTitle("完成", for: .normal)
        button.titleLabel?.font = .preferredFont(forTextStyle: .body)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.setContentCompressionResistancePriority(.required, for: .vertical)
        button.addAction(UIAction { [coordinator = context.coordinator] _ in coordinator.action() }, for: .touchUpInside)
        return button
    }
    func updateUIView(_ button: Control, context: Context) {
        context.coordinator.action = action
        button.isEnabled = enabled
        button.accessibilityLabel = "完成"
        button.accessibilityHint = "保存本帧并进入下一帧；最后一帧返回列表"
        button.accessibilityIdentifier = identifier
        button.accessibilityValue = evidenceValue
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Control, context: Context) -> CGSize? {
        uiView.intrinsicContentSize
    }
}
