# AGENTS.md — IndoorRide Guidelines

## Code Structure & Modularity

- **Keep files focused and small (soft limit: ~300 lines).** Do not let a single Swift file grow into a monolithic ViewModel, Service, or View.
- **Decompose by responsibility.** When a type starts mixing distinct concerns (for example: session state machine, metric integration/accumulation, persistence sync, chart sampling, and UI presentation), extract cohesive helper types, value-type engines, or subcomponents rather than appending more methods to an already large file.
- **Refactor proactively.** If a file already exceeds 300 lines and you are adding substantial logic to it, split out a dedicated, testable unit first (and register new Swift files in `IndoorRide.xcodeproj/project.pbxproj` and `test-parser.sh` when pure-Swift).
- **Prefer pure, testable domain types.** Business logic (FTMS parsing, telemetry sanitization, physics, streak calculation, session accumulators, exporters) should live in small, deterministic `struct`/`enum` types under `Core/` or feature-local helper files so they can be verified directly in `Tests/main.swift`.
- **Keep SwiftUI views composable.** Break large screens into small subviews under `Features/<Feature>/Components/` and shared primitives under `DesignSystem/Components/`.

## Verification

- Run `./test-parser.sh` after changing any pure-Swift core or history logic.
- Verify the macOS app builds cleanly with:
  ```bash
  xcodebuild -project IndoorRide.xcodeproj -scheme IndoorRide -configuration Debug -derivedDataPath build/DerivedData build
  ```
