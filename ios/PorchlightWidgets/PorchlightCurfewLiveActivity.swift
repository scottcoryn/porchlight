import ActivityKit
import SwiftUI
import WidgetKit

struct PorchlightCurfewLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PorchlightCurfewAttributes.self) { context in
            lockScreen(context: context)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.state.teenName)
                        .font(.headline)
                        .foregroundStyle(Color(red: 0.957, green: 0.945, blue: 0.918))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.countdown)
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(statusColor(context.state.status))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.status)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(statusColor(context.state.status))
                            .lineLimit(1)
                        Text("\(context.state.homeLabel) · Curfew \(context.state.curfewClock)")
                            .font(.caption)
                            .foregroundStyle(Color(red: 0.659, green: 0.702, blue: 0.780))
                            .lineLimit(1)
                    }
                }
            } compactLeading: {
                Text(context.state.teenName.prefix(1))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(statusColor(context.state.status))
            } compactTrailing: {
                Text(context.state.countdown)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(Color(red: 1.0, green: 0.722, blue: 0.302))
                    .lineLimit(1)
            } minimal: {
                Text(context.state.countdown)
                    .font(.caption2.monospacedDigit().weight(.bold))
                    .foregroundStyle(statusColor(context.state.status))
                    .lineLimit(1)
            }
        }
    }

    private func lockScreen(context: ActivityViewContext<PorchlightCurfewAttributes>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(context.state.teenName)
                    .font(.headline)
                    .foregroundStyle(Color(red: 0.957, green: 0.945, blue: 0.918))
                    .lineLimit(1)
                Text(context.state.status)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(statusColor(context.state.status))
                    .lineLimit(1)
                Text("\(context.state.homeLabel) · Curfew \(context.state.curfewClock)")
                    .font(.caption)
                    .foregroundStyle(Color(red: 0.659, green: 0.702, blue: 0.780))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(context.state.countdown)
                .font(.title2.monospacedDigit().weight(.semibold))
                .foregroundStyle(Color(red: 1.0, green: 0.722, blue: 0.302))
                .lineLimit(1)
        }
        .padding(16)
        .activityBackgroundTint(Color(red: 0.118, green: 0.180, blue: 0.322))
        .activitySystemActionForegroundColor(Color(red: 0.976, green: 0.969, blue: 0.953))
    }

    private func statusColor(_ status: String) -> Color {
        if status == "Home safe" {
            return Color(red: 0.298, green: 0.831, blue: 0.627)
        }
        if status == "Left home!" {
            return Color(red: 1.0, green: 0.420, blue: 0.455)
        }
        return Color(red: 1.0, green: 0.722, blue: 0.302)
    }
}
