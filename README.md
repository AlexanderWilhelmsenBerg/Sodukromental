# Sodukromental

A portrait Sudoku game for Android. Slide tiles to free three missing 4s, hatch an amoeba with the DNA you earn, and send it to find the fourth. Grow the grid from 4×4 to 9×9, design helpers, learn variant rules, build a settlement, and choose a companion to keep through prestige.

The **Sudoku** tab opens independently of the colony. Browse the Logic Masters Deutschland catalog and the 28 original game boards, filter by rule, or look for a verified Cracking the Cryptic solve. Automatic puzzle-content downloads are off by default. The Library displays each puzzle’s available play, diagram, or source options.

The Phase 2 debug build adds branching ecology hatches, living pixel villages and native offline solving tools. Residents fetch digits, carry torches along earned paths and build with letters from the screen. After classic 9×9, a Renban worm introduces the first variant with a practice example. [Phase 2 playtest guide](docs/phase-2-debug-handoff.md)

The living-colony specification gives each resident a personal neural policy for choosing work, neighbors and routes across the colony. Residents can develop different building, fetching and social habits as they live among the letter-built homes. The planned Library overview lists puzzle IDs with scraping problems and explains what can still be played offline. [Creature decisions and habits](docs/phase-3-creature-decisions.md) · [Living colony and full-screen rain](docs/phase-3-living-colony.md) · [Scrape results overview](docs/phase-3-library.md#scrape-results-overview)

Phase 4 has prepared pixel art for the settlement, from a woven nest and two different cottages to a canal cistern and a hilltop observatory. The next Android debug handoff also plans a board-first layout for both solvers, three ordinary 4s that come loose when the opening slide is ready, and a creature-led 9×9 break that turns numbers into draggable pieces. [Building art and previews](docs/phase-4-building-art.md) · [Phase 4 milestones and playable slices](docs/phase-4-delivery-plan.md) · [Board-first layout](docs/phase-4-board-first.md) · [Resident neural layer](docs/phase-4-neural-layer.md)

## Run locally

Use Flutter 3.44.4 with Dart 3.12.2 and JDK 21. The Android build uses SDK 36. On a configured Android host, run the following from the repository root.

```sh
flutter pub get --enforce-lockfile
flutter test
flutter run
```

Build an installable tester APK with `flutter build apk --debug`. The GitHub Actions **Build APK** workflow offers Debug and Release. Use Debug for feedback. The separate **Desktop and iOS compile checks** workflow is available for port verification.

## Debug testing

Try *The Greatest Fog* offline or copy a puzzle’s event log with the [Android hotfix handoff](docs/phase-3-library.md#android-debug-handoff). The [Phase 2 playtest guide](docs/phase-2-debug-handoff.md) covers the campaign and the [Phase 1 handoff](docs/debug-handoff.md) documents the earlier build. The [slice register](docs/debug-release-slices.md) tracks the implementation against the [release plan](docs/release-plan.md) and [game specification](docs/game-specification.md). Story, mechanics and UI/UX findings feed the [independent review](docs/agent-review.md).

Logic Masters puzzles credit their setters and link to their original pages. The bundled fonts include their licenses in `assets/fonts`.
