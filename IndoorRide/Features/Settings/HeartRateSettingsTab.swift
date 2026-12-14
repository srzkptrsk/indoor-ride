import SwiftUI

struct HeartRateSettingsTab: View {
    @Bindable var preferences: AppPreferences

    private var profile: HeartRateProfileConfig {
        preferences.heartRateProfile
    }

    private var useBirthDateBinding: Binding<Bool> {
        Binding(
            get: { preferences.heartRateProfile.birthDate != nil },
            set: { useDOB in
                var updated = preferences.heartRateProfile
                if useDOB {
                    let age = updated.age ?? HeartRateProfileConfig.defaultAge
                    updated.birthDate = Calendar.current.date(byAdding: .year, value: -age, to: Date())
                } else {
                    updated.age = updated.effectiveAge()
                    updated.birthDate = nil
                }
                preferences.heartRateProfile = updated
            }
        )
    }

    private var birthDateBinding: Binding<Date> {
        Binding(
            get: {
                preferences.heartRateProfile.birthDate
                    ?? Calendar.current.date(byAdding: .year, value: -HeartRateProfileConfig.defaultAge, to: Date())
                    ?? Date()
            },
            set: { newDate in
                var updated = preferences.heartRateProfile
                updated.birthDate = newDate
                preferences.heartRateProfile = updated
            }
        )
    }

    private var ageBinding: Binding<Int> {
        Binding(
            get: { preferences.heartRateProfile.effectiveAge() },
            set: { newAge in
                var updated = preferences.heartRateProfile
                updated.age = min(max(newAge, 10), 100)
                preferences.heartRateProfile = updated
            }
        )
    }

    private var restingHRBinding: Binding<Int> {
        Binding(
            get: { preferences.heartRateProfile.effectiveRestingHR },
            set: { newVal in
                var updated = preferences.heartRateProfile
                updated.restingHeartRate = min(max(newVal, 30), 120)
                preferences.heartRateProfile = updated
            }
        )
    }

    private var maxHRSourceBinding: Binding<MaxHRSource> {
        Binding(
            get: { preferences.heartRateProfile.maxHRSource },
            set: { newSource in
                var updated = preferences.heartRateProfile
                updated.maxHRSource = newSource
                if newSource != .estimated && updated.configuredMaxHR == nil {
                    updated.configuredMaxHR = updated.estimatedMaxHR()
                }
                preferences.heartRateProfile = updated
            }
        )
    }

    private var configuredMaxHRBinding: Binding<Int> {
        Binding(
            get: { preferences.heartRateProfile.configuredMaxHR ?? preferences.heartRateProfile.estimatedMaxHR() },
            set: { newVal in
                var updated = preferences.heartRateProfile
                updated.configuredMaxHR = min(max(newVal, 100), 240)
                preferences.heartRateProfile = updated
            }
        )
    }

    private var zoneMethodBinding: Binding<HRZoneMethod> {
        Binding(
            get: { preferences.heartRateProfile.zoneMethod },
            set: { newMethod in
                var updated = preferences.heartRateProfile
                updated.zoneMethod = newMethod
                preferences.heartRateProfile = updated
            }
        )
    }

    private var maxGapBinding: Binding<Double> {
        Binding(
            get: { preferences.heartRateProfile.clampedMaxInterpolationGapSeconds },
            set: { newGap in
                var updated = preferences.heartRateProfile
                updated.maxInterpolationGapSeconds = min(
                    max(newGap, HeartRateProfileConfig.minInterpolationGapSeconds),
                    HeartRateProfileConfig.maxInterpolationGapSecondsLimit
                )
                preferences.heartRateProfile = updated
            }
        )
    }

    var body: some View {
        let resolvedMax = profile.resolvedMaxHR()
        let resolvedZones = profile.resolvedZones()

        Form {
            Section("Physiology") {
                Toggle("Use Date of Birth", isOn: useBirthDateBinding)

                if profile.birthDate != nil {
                    DatePicker(
                        "Date of Birth",
                        selection: birthDateBinding,
                        in: ...Date(),
                        displayedComponents: .date
                    )
                } else {
                    Stepper(value: ageBinding, in: 10...100) {
                        HStack {
                            Text("Age")
                            Spacer()
                            Text("\(profile.effectiveAge()) yrs")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Stepper(value: restingHRBinding, in: 30...120) {
                    HStack {
                        Text("Resting Heart Rate")
                        Spacer()
                        Text("\(profile.effectiveRestingHR) bpm")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                Picker("Max Heart Rate Source", selection: maxHRSourceBinding) {
                    ForEach(MaxHRSource.allCases) { source in
                        Text(source.displayName).tag(source)
                    }
                }

                if profile.maxHRSource == .estimated {
                    HStack {
                        Text("Estimated Max HR")
                        Spacer()
                        HStack(spacing: 6) {
                            Text("\(resolvedMax.bpm) bpm")
                                .font(.callout.weight(.semibold))
                                .monospacedDigit()
                            StatusPill(text: "Estimated", color: AppTheme.Accent.amber)
                        }
                    }
                    Text("Estimated via Tanaka formula (208 − 0.7 × age). Select Manual or Measured to use your known maximum heart rate.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Stepper(value: configuredMaxHRBinding, in: 100...240) {
                        HStack {
                            Text("Max Heart Rate")
                            Spacer()
                            HStack(spacing: 6) {
                                Text("\(resolvedMax.bpm) bpm")
                                    .font(.callout.weight(.semibold))
                                    .monospacedDigit()
                                StatusPill(text: resolvedMax.source.badgeLabel, color: AppTheme.Accent.emerald)
                            }
                        }
                    }
                }
            }

            Section("Heart Rate Zones") {
                Picker("Calculation Method", selection: zoneMethodBinding) {
                    ForEach(HRZoneMethod.allCases) { method in
                        Text(method.displayName).tag(method)
                    }
                }

                ForEach(Array(resolvedZones.enumerated()), id: \.element.id) { index, zone in
                    HStack(spacing: 10) {
                        Text("Z\(zone.id) \(zone.name)")
                            .font(.caption.weight(.semibold))
                            .frame(width: 96, alignment: .leading)

                        Stepper(
                            value: lowerPercentBinding(index: index),
                            in: lowerMin(index: index)...lowerMax(index: index),
                            step: 1
                        ) {
                            Text("\(Int(zone.lowerPercent.rounded()))%")
                                .font(.caption)
                                .monospacedDigit()
                        }
                        .frame(width: 92)

                        Text("–")
                            .foregroundStyle(.tertiary)

                        Stepper(
                            value: upperPercentBinding(index: index),
                            in: upperMin(index: index)...100,
                            step: 1
                        ) {
                            Text("\(Int(zone.upperPercent.rounded()))%")
                                .font(.caption)
                                .monospacedDigit()
                        }
                        .frame(width: 92)

                        Spacer()

                        Text(zone.rangeLabel)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                HStack {
                    Spacer()
                    Button("Reset Zones to Defaults") {
                        var updated = preferences.heartRateProfile
                        updated.zoneBoundaries = HRZoneBoundary.defaultZones
                        preferences.heartRateProfile = updated
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }

            Section("Data Quality & Interpolation") {
                Stepper(
                    value: maxGapBinding,
                    in: HeartRateProfileConfig.minInterpolationGapSeconds...HeartRateProfileConfig.maxInterpolationGapSecondsLimit,
                    step: 5
                ) {
                    HStack {
                        Text("Max Interpolation Gap")
                        Spacer()
                        Text("\(Int(profile.clampedMaxInterpolationGapSeconds)) s")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                Text("Gaps longer than this threshold are treated as missing heart rate data and rendered as breaks on the timeline.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(height: 540)
    }

    private func lowerMin(index: Int) -> Double {
        index == 0 ? 30 : profile.zoneBoundaries[index - 1].lowerPercent + 1
    }

    private func lowerMax(index: Int) -> Double {
        max(lowerMin(index: index), profile.zoneBoundaries[index].upperPercent - 1)
    }

    private func upperMin(index: Int) -> Double {
        min(99, profile.zoneBoundaries[index].lowerPercent + 1)
    }

    private func lowerPercentBinding(index: Int) -> Binding<Double> {
        Binding(
            get: { preferences.heartRateProfile.zoneBoundaries[index].lowerPercent },
            set: { newVal in
                var updated = preferences.heartRateProfile
                updated.zoneBoundaries[index].lowerPercent = newVal
                if index > 0 {
                    updated.zoneBoundaries[index - 1].upperPercent = newVal
                }
                preferences.heartRateProfile = updated
            }
        )
    }

    private func upperPercentBinding(index: Int) -> Binding<Double> {
        Binding(
            get: { preferences.heartRateProfile.zoneBoundaries[index].upperPercent },
            set: { newVal in
                var updated = preferences.heartRateProfile
                updated.zoneBoundaries[index].upperPercent = newVal
                if index < 4 {
                    updated.zoneBoundaries[index + 1].lowerPercent = newVal
                }
                preferences.heartRateProfile = updated
            }
        )
    }
}
