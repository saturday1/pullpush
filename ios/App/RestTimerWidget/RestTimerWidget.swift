import ActivityKit
import WidgetKit
import SwiftUI

// RestTimerAttributes is defined in App/RestTimerAttributes.swift
// and added to this target's Compile Sources

struct RestTimerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestTimerAttributes.self) { context in
            let startTime = context.state.endTime.addingTimeInterval(-Double(context.state.totalSeconds))
            let isPaused = context.state.isPaused
            // While paused endTime is stale — never show "done" for a frozen timer
            let isExpired = !isPaused && context.state.endTime < Date()
            // ceil matches both the app (Math.ceil) and the running timer text
            let pausedSecs = Int(ceil(context.state.pausedSecondsRemaining))
            let pausedFormatted = String(format: "%d:%02d", pausedSecs / 60, pausedSecs % 60)

            // Lock screen banner
            VStack(spacing: 10) {
                HStack(spacing: 16) {
                    Image("PullPushLogo")
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 56, height: 56)

                    VStack(alignment: .leading, spacing: 4) {
                        if isExpired {
                            Text("✓ KLAR")
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                                .foregroundColor(.green)
                        } else {
                            Text(context.state.label.uppercased())
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.primary.opacity(0.85))
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)

                            if isPaused {
                                HStack(spacing: 6) {
                                    Image(systemName: "pause.fill")
                                        .font(.system(size: 20))
                                        .foregroundColor(.primary.opacity(0.5))
                                    Text(pausedFormatted)
                                        .font(.system(size: 32, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundColor(.primary.opacity(0.5))
                                }
                            } else {
                                Text(timerInterval: Date()...context.state.endTime, countsDown: true)
                                    .font(.system(size: 32, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundColor(.primary)
                            }
                        }
                    }

                    Spacer()
                }

                if !isExpired {
                    if isPaused {
                        let fraction = context.state.totalSeconds > 0
                            ? context.state.pausedSecondsRemaining / Double(context.state.totalSeconds)
                            : 0
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                            .tint(.white.opacity(0.5))
                            .scaleEffect(y: 1.5)
                            .clipShape(Capsule())
                    } else {
                        ProgressView(timerInterval: startTime...context.state.endTime, countsDown: true) {
                            EmptyView()
                        } currentValueLabel: {
                            EmptyView()
                        }
                        .progressViewStyle(.linear)
                        .tint(.white)
                        .scaleEffect(y: 1.5)
                        .clipShape(Capsule())
                    }
                }
            }
            .padding()
            .background(Color(UIColor.systemBackground))

        } dynamicIsland: { context in
            let isPaused = context.state.isPaused
            let isExpired = !isPaused && context.state.endTime < Date()
            let pausedSecs = Int(ceil(context.state.pausedSecondsRemaining))
            let pausedFormatted = String(format: "%d:%02d", pausedSecs / 60, pausedSecs % 60)
            // Guard against inverted range crash when timer has expired
            let safeEnd = isExpired ? Date() : context.state.endTime

            return DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    HStack(spacing: 10) {
                        Image("PullPushLogo")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 20, height: 20)
                        if isExpired {
                            Text("✓")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundColor(.green)
                        } else if isPaused {
                            HStack(spacing: 4) {
                                Image(systemName: "pause.fill")
                                    .font(.system(size: 16))
                                    .foregroundColor(.primary.opacity(0.5))
                                Text(pausedFormatted)
                                    .font(.system(size: 24, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundColor(.primary.opacity(0.5))
                            }
                        } else {
                            Text(timerInterval: Date()...safeEnd, countsDown: true)
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                                .monospacedDigit()
                        }
                    }
                }
            } compactLeading: {
                Image("PullPushLogo")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 14, height: 14)
            } compactTrailing: {
                if isExpired {
                    Text("✓")
                        .font(.caption2)
                        .fontWeight(.bold)
                        .foregroundColor(.green)
                } else if isPaused {
                    Image(systemName: "pause.fill")
                        .font(.caption2)
                        .foregroundColor(.primary.opacity(0.5))
                } else {
                    // Trailing-aligned so the digits hug the far edge instead of the sensor
                    // cutout, which otherwise swallows the first digit on iOS 27.
                    Text(timerInterval: Date()...safeEnd, countsDown: true)
                        .font(.caption2)
                        .fontWeight(.bold)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 38, alignment: .trailing)
                }
            } minimal: {
                Image("PullPushLogo")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 14, height: 14)
            }
        }
    }
}
