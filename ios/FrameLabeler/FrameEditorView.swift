import SwiftUI
import UIKit

struct FrameEditorView: View {
    @ObservedObject var store: LabelStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var panel: AnnotationPanel?
    @State private var finishAfterSheet = false
    @State private var zoom: UIImage?
    @State private var confirmingCandidate = false
    @State private var submitting = false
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
        .sheet(item: $panel, onDismiss: {
            if finishAfterSheet { finishAfterSheet = false; dismiss() }
        }) { panel in
            AnnotationSheet(panel: panel, image: picture, request: store.request, local: store.local != nil) { labels, advance in
                guard let evidence = panel.evidence else { throw LabelError("尚未取得当前截图，请先取帧。") }
                let outcome = try store.saveSheet(labels, baseline: panel.baseline, expectedID: panel.frameID,
                                                  evidence: evidence, advance: advance)
                finishAfterSheet = outcome == .finished
                self.panel = nil
                return outcome
            } preview: { ms in
                self.panel = nil
                store.refresh(previewAt: ms)
            }
        }
        .onChange(of: store.request?.id) { _, _ in panel = nil }
        .fullScreenCover(isPresented: Binding(get: { zoom != nil }, set: { if !$0 { zoom = nil } })) {
            if let zoom { ZoomScreen(image: zoom) }
        }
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
        let unitCount = UnitRegion.allCases.reduce(0) { total, region in total + (labels.units?[region].count ?? 0) }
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
                Section {
                    panelRow(.scene, title: "场景与对局", summary: sceneSummary(labels))
                    panelRow(.units, title: "棋子标注", summary: unitCount == 0 ? "未标" : "已标 \(unitCount) 处")
                }
                Section("可选信息") {
                    ForEach(ObservationField.groups.indices, id: \.self) { index in
                        let group = ObservationField.groups[index]
                        let ids = Set(group.1.map(\.id))
                        let count = labels.observations?.filter { ids.contains($0.field) }.count ?? 0
                        panelRow(.observations(index), title: group.0, summary: count == 0 ? "未标" : "已标 \(count) 项")
                    }
                }
                Section {
                    panelRow(.regions, title: "区域与遮挡", summary: labels.overlays.isEmpty ? "按需标注" : "\(labels.overlays.count) 项叠加")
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
                panelRow(.info, title: "帧信息与时间校准", summary: "\(request.time_ms) 毫秒")
            }
            Section {
                Button("删除本帧", systemImage: "trash", role: .destructive) {
                    deleteFrame(expectedID: request.id)
                }
                .disabled(store.importing || store.completing || submitting)
                .accessibilityIdentifier("delete-frame")
            } footer: { Text("从待标帧和导出清单中移除；可撤销，不删除原视频。") }
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("frame-edit-form")
    }

    private func panelRow(_ section: AnnotationPanel.Section, title: String, summary: String) -> some View {
        Button {
            guard let request = store.request, store.frame != nil || section.key == "info" else { return }
            panel = AnnotationPanel(section: section, frameID: request.id, evidence: (store.frame ?? store.candidate)?.evidence,
                                    baseline: store.editingLabels ?? Labels())
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).foregroundStyle(.primary)
                    Text(summary).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
        }
        .accessibilityIdentifier("open-" + section.key)
        .accessibilityHint("在弹出表单中标注")
    }
    private func sceneSummary(_ labels: Labels) -> String {
        [Choices.game.first { $0.0 == labels.game_state }?.1,
         Choices.phase.first { $0.0 == labels.phase }?.1,
         Choices.view.first { $0.0 == labels.view }?.1].compactMap { $0 }.joined(separator: " · ")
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
    private func deleteFrame(expectedID: String) {
        guard store.request?.id == expectedID else { return }
        let wasLast = store.workspace.map { $0.index == $0.task.frames.count - 1 } ?? true
        if store.removeFrame(id: expectedID), wasLast { dismiss() }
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
                if let id = store.request?.id {
                    Button("删除本帧", systemImage: "trash", role: .destructive) { deleteFrame(expectedID: id) }
                        .disabled(store.importing || store.completing || submitting)
                }
                if store.workspace?.removedFrames?.isEmpty == false {
                    Button("撤销删除上一帧", systemImage: "arrow.uturn.backward") { store.undoRemoveFrame() }
                }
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
            Button("收起键盘") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
            completionButton(keyboard: true)
        }
    }
}

// An automatic SwiftUI toolbar Button becomes a 36pt native bar item, ignoring
// a minimum frame on its Text label. Host a standard UIButton as a custom item
// so its intrinsic control/hit area (not only the text) remains at least 44pt.
struct ToolbarCompletionButton: UIViewRepresentable {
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
