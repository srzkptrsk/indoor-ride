# Indoor Ride

Native macOS 14+ SwiftUI app for Bluetooth **FTMS (Fitness Machine Service)** indoor cycling bikes and smart trainers. Built with zero external dependencies and no cloud or network services required.

## Screenshots

### Live Workout Telemetry
![Indoor Ride — Workout View](docs/screenshots/workout.jpg)

### Ride History & Activity Calendar
![Indoor Ride — History View](docs/screenshots/history.jpg)

## Supported Trainers & Sensors

Indoor Ride connects directly over **Bluetooth Low Energy (BLE)** using the standard **Fitness Machine Service (FTMS)** protocol:

| Bluetooth Service / Characteristic | UUID | Role |
|---|---|---|
| **Fitness Machine Service (FTMS)** | `0x1826` | Required — device discovery and connection |
| **Indoor Bike Data** | `0x2AD2` | Required — live speed, cadence, power, distance, resistance, calories, heart rate, elapsed time |
| **Fitness Machine Control Point** | `0x2AD9` | Optional — Start, Stop/Pause, and Reset commands (skipped in **Passive Mode**) |
| **Fitness Machine Feature / Ranges / Status** | `0x2ACC`, `0x2AD6`, `0x2AD8`, `0x2ADA`, `0x2AD3` | Optional — capability discovery and status notifications |

### Compatible Hardware
- **Tested on:** **OVICX** Bluetooth FTMS indoor spin bikes (e.g. `XQ0212034271`), including handling of trailing reserved bytes, split-packet merging, and FTMS Control Point recovery.
- **Smart Indoor Spin / Exercise Bikes** advertising BLE FTMS (`0x1826`) + Indoor Bike Data (`0x2AD2`): OVICX, YESOUL, Schwinn IC4/IC8, Bowflex C6, Renpho AI Smart Bike, Domyos / Decathlon, Stages SB20, Wahoo KICKR Bike, Tacx NEO Bike, Wattbike Atom, Merach, and other FTMS-compliant indoor bikes.
- **Smart Direct-Drive & Wheel-On Trainers** advertising BLE FTMS (`0x1826`) + Indoor Bike Data (`0x2AD2`): Wahoo KICKR / Core / Snap, Tacx NEO / Flux, Elite Direto / Suito / Zumo, Saris H3, JetBlack Volt, ThinkRider, Magene, etc.

### Not Supported
- **ANT+-only** trainers or sensors (macOS native BLE only).
- **Standalone speed/cadence (`0x1816` CSC) or power-only (`0x1818` CPS)** sensors that do not advertise FTMS (`0x1826`).
- **Non-cycling FTMS machines** (treadmills `0x2ACD`, rowers `0x2AD1`, cross-trainers `0x2ACE`).
- **Proprietary non-FTMS bikes** (e.g. Peloton or Echelon without an FTMS bridge).

## Features

- **Live Workout Cockpit:** Real-time speed, cadence, power, average power, resistance level, distance, energy (kcal), and elapsed time, plus a live Swift Charts trend for Power, Speed, and Cadence.
- **Auto-Start, Auto-Pause & Passive Mode:** Automatically starts recording when you begin pedaling, pauses when stopped, auto-saves after 5 minutes idle, or runs in Passive Mode without sending FTMS control commands.
- **Ride History & Calendar:** Monthly activity calendar with daily distance milestones, KPI summary cards, search/sort controls, and detailed per-ride breakdowns.
- **Apple Health & Export:** Export rides as `.fit` or `.tcx` files, with optional automatic `.fit` export to an iCloud Drive folder for syncing with Apple Health (e.g. via HealthFit).
- **Diagnostics:** Built-in BLE packet hex inspector, parsed FTMS fields view, and filterable diagnostic log console.
- **Menu Bar App:** Compact macOS menu bar popover with live metrics and quick controls.

## Architecture (Feature-First)

```text
IndoorRide/
├── App/               # App entry point, DI container, WindowManager, AppShellView
├── Core/
│   ├── FTMS/          # BikeData, FTMSParser, FTMSConstants, DistanceTracker, CyclingPhysics
│   ├── Bluetooth/     # TrainerServiceProtocol, FTMSControlPoint, BluetoothTrainerService
│   ├── Persistence/   # Ride & RideTrack models, JSONFileRideRepository, AppPreferences
│   ├── Export/        # FITExporter, TCXExporter
│   ├── HealthSync/    # iCloud Drive .fit auto-export service
│   ├── Diagnostics/   # Structured DiagnosticLog
│   └── Formatting/    # Centralized MetricFormatter
├── DesignSystem/      # AppTheme tokens, IndoorTrainerIcon & reusable UI components
├── Resources/         # Assets.xcassets (macOS AppIcon)
└── Features/
    ├── Workout/       # Live cockpit, Hero telemetry, Swift Charts trend, Control dock
    ├── History/       # KPI summary, activity calendar, daily grouping, ride detail view
    ├── Devices/       # Bluetooth trainer discovery sheet with RSSI signal bars
    ├── HealthSync/    # Apple Health (.fit) iCloud Drive sync configuration sheet
    ├── Diagnostics/   # Packet hex inspector, parsed fields grid, filterable log console
    └── MenuBar/       # macOS menu bar tray popover with live metrics & quick controls
```

## Run on a Mac

1. Install Xcode and open `IndoorRide.xcodeproj`.
2. Select the `IndoorRide` scheme and **My Mac**, then press `Cmd+R`. If Xcode asks for signing, select **Sign to Run Locally** (or your development team) in Signing & Capabilities. The bundle ID is `com.piatrouski.indoorride`.
3. Allow Bluetooth access. Disconnect other apps from the bike, wake the bike, and select the advertised FTMS device (e.g. `XQ0212034271`).
4. Start pedaling (Auto-Start) or click **Start Workout**. If Start returns FTMS result `04`, try **Start Fresh…** (stops and resets the trainer before starting). Alternatively, toggle **Passive Mode**, which records telemetry without writing control commands.
5. **Finish Workout** saves the session locally. **Save Locally Only** is available if the trainer does not accept Stop. Disconnecting or quitting during an active workout automatically saves the session locally.

Command line Release install to `/Applications` (runs tests, builds Release, installs, and launches):

```sh
./install.sh
```

Or build Debug manually:

```sh
xcodebuild -project IndoorRide.xcodeproj -scheme IndoorRide -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/IndoorRide.app
```

## Tests

```sh
./test-parser.sh
```

Tests compile the standalone Core modules with Swift and verify real OVICX packets, split-packet merging, FTMS Control Point sequences, distance tracking, backward-compatible `Ride` JSON persistence, and formatters.
