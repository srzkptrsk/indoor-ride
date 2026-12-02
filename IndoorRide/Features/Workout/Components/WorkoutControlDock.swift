import SwiftUI

struct WorkoutControlDock: View {
    let isConnected: Bool
    let isRecording: Bool
    let isBusy: Bool
    let canStart: Bool
    let canStartFresh: Bool
    @Binding var passiveMode: Bool
    @Binding var autoPause: Bool
    let statusMessage: String
    let storageError: String?
    let onStart: () -> Void
    let onRequestFreshStart: () -> Void
    let onFinish: () -> Void
    let onFinishLocally: () -> Void
    let onOpenDevices: () -> Void

    var body: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    if isRecording {
                        Button(action: onFinish) {
                            Label("Finish Workout", systemImage: "stop.fill")
                                .font(.callout.weight(.semibold))
                                .padding(.horizontal, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.Accent.coral)
                        .controlSize(.large)
                        .disabled(isBusy)

                        Button(action: onFinishLocally) {
                            Label("Save Locally Only", systemImage: "tray.and.arrow.down")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .disabled(isBusy)
                    } else {
                        Button(action: onStart) {
                            Label("Start Workout", systemImage: "play.fill")
                                .font(.callout.weight(.semibold))
                                .padding(.horizontal, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.Accent.emerald)
                        .controlSize(.large)
                        .disabled(!canStart)

                        if isConnected && !passiveMode {
                            Button(action: onRequestFreshStart) {
                                Label("Start Fresh…", systemImage: "arrow.counterclockwise")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .disabled(!canStartFresh)
                        }

                        if !isConnected {
                            Button(action: onOpenDevices) {
                                Label("Find Trainer", systemImage: "antenna.radiowaves.left.and.right")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                        }
                    }

                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .padding(.leading, 4)
                    }

                    Spacer()

                    HStack(spacing: 16) {
                        HStack(spacing: 8) {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text("Auto-Pause")
                                    .font(.callout.weight(.medium))
                                Text("Pause when stopped")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Toggle("Auto-Pause", isOn: $autoPause)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                        }

                        Divider()
                            .frame(height: 26)
                            .opacity(0.6)

                        HStack(spacing: 8) {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text("Passive Mode")
                                    .font(.callout.weight(.medium))
                                Text("No FTMS control")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Toggle("Passive Mode", isOn: $passiveMode)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .disabled(isRecording || isBusy)
                        }
                    }
                }

                Divider()
                    .opacity(0.6)

                HStack(spacing: 8) {
                    Image(systemName: isRecording ? "record.circle" : "info.circle")
                        .font(.caption)
                        .foregroundStyle(isRecording ? AppTheme.Accent.emerald : .secondary)

                    Text(statusMessage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)

                    Spacer()
                }

                if let storageError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(AppTheme.Accent.coral)
                        Text(storageError)
                            .font(.callout)
                            .foregroundStyle(AppTheme.Accent.coral)
                    }
                }
            }
        }
    }
}
