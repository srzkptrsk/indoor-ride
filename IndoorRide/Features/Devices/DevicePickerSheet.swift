import SwiftUI

struct DevicePickerSheet: View {
    @Bindable var viewModel: DevicesViewModel
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header

            if viewModel.connectionState.isActiveConnection {
                connectedCard
            } else {
                discoverySection
            }

            footer
        }
        .padding(24)
        .frame(width: 480)
        .background(AppTheme.canvasBackground)
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AppTheme.brandGradient)
                    .frame(width: 40, height: 40)
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Bluetooth Trainers")
                    .font(.title3.weight(.bold))
                Text(viewModel.statusMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()
        }
    }

    private var connectedCard: some View {
        SurfaceCard(
            cornerRadius: AppTheme.Radius.card,
            padding: 18,
            tint: viewModel.connectionState.isConnected ? AppTheme.Accent.emerald : AppTheme.Accent.sky
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(viewModel.connectionState.deviceName)
                                .font(.headline)
                            StatusPill(
                                text: viewModel.connectionState.isConnected ? "Connected" : "Connecting",
                                color: viewModel.connectionState.isConnected ? AppTheme.Accent.emerald : AppTheme.Accent.sky,
                                isPulsing: !viewModel.connectionState.isConnected
                            )
                        }
                        Text("FTMS Service 0x1826")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button(role: .destructive) {
                        viewModel.disconnect()
                    } label: {
                        Text("Disconnect")
                    }
                    .buttonStyle(.bordered)
                    .disabled(viewModel.isControlBusy)
                }

                Divider()
                    .opacity(0.6)

                HStack(spacing: 10) {
                    capabilityBadge(
                        title: "Indoor Bike Data",
                        ready: viewModel.capabilities.dataReady
                    )
                    capabilityBadge(
                        title: "Control Point",
                        ready: viewModel.capabilities.controlReady
                    )
                    Spacer()
                    if viewModel.hasRememberedBike {
                        Button("Forget") {
                            viewModel.forgetRememberedBike()
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                }
            }
        }
    }

    private var discoverySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !viewModel.bluetoothState.isReady {
                SurfaceCard(padding: 20, tint: AppTheme.Accent.amber) {
                    HStack(spacing: 12) {
                        Image(systemName: "bolt.horizontal.circle.fill")
                            .font(.title2)
                            .foregroundStyle(AppTheme.Accent.amber)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Bluetooth Required")
                                .font(.headline)
                            Text(viewModel.bluetoothState.statusMessage)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            } else if viewModel.bikes.isEmpty {
                SurfaceCard(padding: 32) {
                    VStack(spacing: 10) {
                        if viewModel.isScanning {
                            ProgressView()
                                .controlSize(.regular)
                        } else {
                            IndoorTrainerIcon(lineWidth: 2.0)
                                .foregroundStyle(.secondary)
                                .frame(width: 30, height: 30)
                        }
                        Text(viewModel.isScanning ? "Searching for nearby FTMS bikes…" : "No trainers discovered")
                            .font(.headline)
                        Text("Wake your trainer by pedaling a few turns and make sure no other app is connected to it.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 320)
                    }
                    .frame(maxWidth: .infinity)
                }
                .frame(minHeight: 190)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(viewModel.bikes) { bike in
                            bikeRow(bike)
                        }
                    }
                }
                .frame(minHeight: 190, maxHeight: 260)
            }

            HStack(spacing: 10) {
                Button {
                    viewModel.toggleScan()
                } label: {
                    Label(
                        viewModel.isScanning ? "Stop Scanning" : "Scan for Trainers",
                        systemImage: viewModel.isScanning ? "stop.circle" : "arrow.clockwise"
                    )
                }
                .buttonStyle(.bordered)
                .disabled(!viewModel.bluetoothState.isReady)

                if viewModel.isScanning {
                    ProgressView()
                        .controlSize(.small)
                }

                Spacer()

                if viewModel.hasRememberedBike {
                    Button("Forget Saved Trainer") {
                        viewModel.forgetRememberedBike()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
        }
    }

    private func bikeRow(_ bike: NearbyBike) -> some View {
        SurfaceCard(cornerRadius: 12, padding: 12) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(AppTheme.Accent.sky.opacity(0.14))
                        .frame(width: 34, height: 34)
                    IndoorTrainerIcon(lineWidth: 1.7)
                        .foregroundStyle(AppTheme.Accent.sky)
                        .frame(width: 20, height: 20)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(bike.name)
                            .font(.headline)
                            .lineLimit(1)

                        if bike.isRemembered {
                            Label("Saved", systemImage: "star.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppTheme.Accent.amber)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(AppTheme.Accent.amber.opacity(0.14), in: Capsule())
                        }
                    }

                    HStack(spacing: 6) {
                        SignalBarsView(rssi: bike.rssi)
                        Text(bike.rssi < 0 ? "\(bike.rssi) dBm" : "Signal unknown")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                Spacer()

                Button("Connect") {
                    viewModel.connect(to: bike)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.Accent.emerald)
                .controlSize(.regular)
            }
        }
    }

    private func capabilityBadge(title: String, ready: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: ready ? "checkmark.circle.fill" : "clock")
                .font(.caption)
                .foregroundStyle(ready ? AppTheme.Accent.emerald : .secondary)
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(ready ? .primary : .secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.05), in: Capsule())
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("Done", action: onDismiss)
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
        }
    }
}
