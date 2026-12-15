# TskViewer: instructions for agents

Native macOS 15+ menu bar app for the tsk board. Replies go back to agents in the Herdr app through `hc send` (addresses like `t1sz` from `Herdr: $HC_TERMINAL_ID` in the notes); the old Herdr TUI (`herdr agent …`, `w5Q:p3`) is no longer used. Overview: `README.md`.

- Decisions and the next move: `context/foundation/caissa-state.md`. Herdr facts: `context/foundation/herdr-agents.md`.
- SwiftPM with no external dependencies: `Sources/TskCore` holds the CLI clients and logic, `Sources/TskViewer` the SwiftUI/AppKit interface. Tests: `Tests/`.
- Before handing over: `swift build`, `swift test`. App bundle: `scripts/build-app.sh`. To put it in front of the user: `bash scripts/herdr-start.sh` (copies the build to `~/Applications/TskViewer.app` and swaps in an outdated running copy). It starts at login through the LaunchAgent from `scripts/install-login.sh`. Version lives only in `herdr-plugin.toml`; bump it on every release.
- Two ways an agent asks, both supported: tsk 0.14 fields (`block` from `tsk status blocked --why/--option`, `review` from `tsk status review --done/--check/--next`), answered with `tsk reply` and `tsk checks`; or the notes (`- ` options, `Czeka:`/`Zrobione:`), answered with an `Odp:` line (`tsk edit --notes` replaces the whole field). The answer goes back the way the question came (`TskTask.answersNatively`).
- Gdy wyjście modelu czyta program, prompt nie jest obsługą. Program przeżywa każde wyjście, a naprawia go autor tej zmiany; prompt może tylko zmniejszyć częstość.
