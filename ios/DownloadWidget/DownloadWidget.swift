import ActivityKit
import SwiftUI
import WidgetKit

@main
struct DownloadWidgetBundle: WidgetBundle {
    var body: some Widget { VideoDownloadWidget() }
}

struct VideoDownloadWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadActivityAttributes.self) { context in
            DownloadActivityView(state: context.state, part: context.attributes.part, stale: context.isStale)
                .padding()
                .activityBackgroundTint(Color(uiColor: .secondarySystemBackground))
                .activitySystemActionForegroundColor(.primary)
                .widgetURL(context.attributes.deepLink)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("视频 · P\(context.attributes.part)", systemImage: "arrow.down.circle")
                        .font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.phase).font(.subheadline.weight(.medium))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    DownloadActivityProgress(state: context.state, stale: context.isStale)
                }
            } compactLeading: {
                Image(systemName: "arrow.down").accessibilityLabel("视频下载")
            } compactTrailing: {
                if let fraction = context.state.fraction {
                    Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                } else { Image(systemName: "ellipsis") }
            } minimal: {
                Image(systemName: "arrow.down.circle").accessibilityLabel(context.state.phase)
            }
            .widgetURL(context.attributes.deepLink)
        }
    }
}

struct DownloadActivityView: View {
    let state: DownloadActivityAttributes.ContentState
    let part: Int
    let stale: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("视频获取 · P\(part)", systemImage: "arrow.down.circle")
                Spacer()
                Text(state.phase)
            }
            .font(.headline)
            DownloadActivityProgress(state: state, stale: stale)
        }
    }
}

struct DownloadActivityProgress: View {
    let state: DownloadActivityAttributes.ContentState
    let stale: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let fraction = state.fraction { ProgressView(value: fraction).tint(.primary) }
            else { ProgressView().progressViewStyle(.linear) }
            Text(state.bytes).font(.subheadline.weight(.medium)).monospacedDigit()
            if stale { Text("上次进度 · 点按查看最新状态").font(.caption).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}
