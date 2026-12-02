import SwiftUI

struct CalendarEmojiSettingsSheet: View {
    @Binding var config: CalendarEmojiConfig
    let onDismiss: () -> Void

    private let quickEmojis = [
        "😐", "😴", "🛋️", "🙂", "😊", "😎", "🚴", "💪", "🔥", "⚡️", "🏅", "🏆", "👑", "🚀", "🌟"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    baseTiersCard
                    milestonesCard
                    previewCard
                    guidelinesCard
                }
            }

            footer
        }
        .padding(24)
        .frame(width: 490, height: 620)
        .background(AppTheme.canvasBackground)
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AppTheme.brandGradient)
                    .frame(width: 40, height: 40)
                Image(systemName: "face.smiling")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Calendar Emojis & Distance Goals")
                    .font(.title3.weight(.bold))
                Text("Default thresholds use recommended health & cycling endurance guidelines")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
    }

    private var baseTiersCard: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("BASE DAYS")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    EmojiPickerField(emoji: $config.restEmoji, presets: quickEmojis)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("0 km · Rest day")
                            .font(.callout.weight(.semibold))
                        Text("Shown on past days with no recorded rides")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                Divider()
                    .opacity(0.55)

                let firstKm = config.sortedMilestones.first.map { CalendarEmojiConfig.formatKm($0.minKm) } ?? "10"
                HStack(spacing: 12) {
                    EmojiPickerField(emoji: $config.lightEmoji, presets: quickEmojis)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("< \(firstKm) km · Recovery / Warm-up")
                            .font(.callout.weight(.semibold))
                        Text("Any ride shorter than your first milestone")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
        }
    }

    private var milestonesCard: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("DISTANCE MILESTONES")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        addMilestone()
                    } label: {
                        Label("Add Level", systemImage: "plus")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                ForEach($config.milestones) { $milestone in
                    HStack(spacing: 10) {
                        EmojiPickerField(emoji: $milestone.emoji, presets: quickEmojis)

                        HStack(spacing: 6) {
                            Text("≥")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.secondary)
                            TextField(
                                "km",
                                value: $milestone.minKm,
                                format: .number.precision(.fractionLength(0...1))
                            )
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 64)
                            .monospacedDigit()

                            Text("km")
                                .font(.callout)
                                .foregroundStyle(.secondary)

                            Stepper(
                                "",
                                value: $milestone.minKm,
                                in: 1...200,
                                step: 5
                            )
                            .labelsHidden()
                        }

                        Spacer()

                        if config.milestones.count > 1 {
                            Button(role: .destructive) {
                                config.milestones.removeAll { $0.id == milestone.id }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("Remove level")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var previewCard: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("CALENDAR LEGEND PREVIEW")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    ForEach(Array(config.legendItems.enumerated()), id: \.offset) { _, item in
                        HStack(spacing: 4) {
                            Text(item.emoji)
                                .font(.system(size: 14))
                            Text(item.label)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    Spacer()
                }
            }
        }
    }

    private var guidelinesCard: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Label("About Default Recommended Values", systemImage: "info.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)

                Text("Default km thresholds are calibrated from official aerobic health & indoor cycling training recommendations (converted from session duration at ~24–26 km/h):")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Link(
                            "WHO Physical Activity Guidelines",
                            destination: URL(string: "https://www.who.int/news-room/fact-sheets/detail/physical-activity")!
                        )
                        .font(.caption2.weight(.semibold))
                        Text("(150–300 min/wk → 10–20 km/day)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Link(
                            "British Cycling Training Plans",
                            destination: URL(string: "https://www.britishcycling.org.uk/knowledge/training-plans")!
                        )
                        .font(.caption2.weight(.semibold))
                        Text("(35 km endurance · 50 km half-century)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Reset to Recommended") {
                withAnimation(.easeInOut(duration: 0.15)) {
                    config = .recommendedDefaults
                }
            }
            .buttonStyle(.bordered)
            .disabled(config == .recommendedDefaults)

            Spacer()

            Button("Done") {
                config.milestones.sort { $0.minKm < $1.minKm }
                onDismiss()
            }
            .keyboardShortcut(.defaultAction)
            .controlSize(.large)
        }
    }

    private func addMilestone() {
        let highest = config.sortedMilestones.last?.minKm ?? 20
        let nextKm = min(200, highest + 10)
        config.milestones.append(CalendarEmojiMilestone(minKm: nextKm, emoji: "🚀"))
    }
}

private struct EmojiPickerField: View {
    @Binding var emoji: String
    let presets: [String]

    @State private var showPresets = false

    var body: some View {
        HStack(spacing: 4) {
            TextField("", text: Binding(
                get: { emoji },
                set: { newValue in
                    let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let last = trimmed.last {
                        emoji = String(last)
                    } else {
                        emoji = ""
                    }
                }
            ))
            .font(.system(size: 18))
            .multilineTextAlignment(.center)
            .textFieldStyle(.roundedBorder)
            .frame(width: 44)

            Button {
                showPresets.toggle()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 24)
            }
            .buttonStyle(.bordered)
            .popover(isPresented: $showPresets, arrowEdge: .bottom) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 6), count: 5), spacing: 6) {
                    ForEach(presets, id: \.self) { symbol in
                        Button {
                            emoji = symbol
                            showPresets = false
                        } label: {
                            Text(symbol)
                                .font(.system(size: 20))
                                .frame(width: 32, height: 32)
                                .background(
                                    emoji == symbol ? AppTheme.Accent.emerald.opacity(0.18) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
            }
        }
    }
}
