# TskViewer: instructions for agents

Native macOS 15+ menu bar app for the tsk board. Replies go back to agents through Herdr. Overview: `README.md`.

- Decisions and the next move: `context/foundation/caissa-state.md`. Herdr facts: `context/foundation/herdr-agents.md`.
- SwiftPM with no external dependencies: `Sources/TskCore` holds the CLI clients and logic, `Sources/TskViewer` the SwiftUI/AppKit interface. Tests: `Tests/`.
- Before handing over: `swift build`, `swift test`. App bundle: `scripts/build-app.sh`.
- tsk has no comments: `tsk edit --notes` replaces the whole notes field, and replies are `Odp:` lines at the end of it.
- Gdy wyjście modelu czyta program, prompt nie jest obsługą. Program przeżywa każde wyjście, a naprawia go autor tej zmiany; prompt może tylko zmniejszyć częstość.
