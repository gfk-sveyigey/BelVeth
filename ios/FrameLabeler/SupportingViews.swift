import SwiftUI
import UIKit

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
                    Button("取消") { dismiss() }.disabled(store.importing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") { submit() }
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
                        Button("关闭") { dismiss() }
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
