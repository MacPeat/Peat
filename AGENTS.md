# Peat agent guide

## How to work

- Keep changes focused and independently reviewable. Preserve unrelated work.
- When asked for a proposal, explain the trade-offs and recommend a direction. Show UI alternatives early with screenshots or a clickable preview so the maintainer can try them before extensive testing.
- Reproduce bugs and compare with a working setup. Keep game-specific adjustments in recipes. Change shared behavior when the evidence points to a broader problem.
- When revising documentation, describe how Peat works today. Include historical context only when it changes what the reader needs to do.

## Design principles

- Make common tasks straightforward and advanced options easy to find. Reuse native macOS controls, [PeatTheme](Peat/App/PeatTheme.swift) and [localized strings](docs/Localization.md). Keep terminology consistent across the app, CLI and guides.
- Name each bundled engine by Wine distribution and CPU translator together, such as **CrossOver Wine + Rosetta** or **WineHQ Wine + FEX**. Keep the profile ID separate.
- Keep Wine engines and graphics renderers independently selectable. Share compatible components across engines and respect explicit choices and version pins during updates.
- Show whether a setting affects one game or a whole environment. Preserve existing libraries and settings during migrations. Require explicit review before installing code from custom sources.

## Where changes belong

Target `MacPeat/Peat` for app work. Highball is upstream.

| Change | Where |
| --- | --- |
| App and CLI | SwiftUI in `Peat/App`, shared logic in `Packages/PeatKit` |
| Packages, profiles, checksums and renderer compatibility | Local [PeatCatalog](Packages/PeatCatalog/README.md) |
| Component builds and patches | [peat-runtimes](https://github.com/MacPeat/peat-runtimes). Pin sources and credit upstream projects. |
| Recipes, game data and play reports | [peat-compatibility](https://github.com/MacPeat/peat-compatibility) |
| Player guides | [peat-website](https://github.com/MacPeat/peat-website). Link to guides and GitHub Releases from the app READMEs. Keep technical documentation in Peat. |

Use the native Xcode project, SwiftPM and xcconfigs. Keep Python and project generators out of the app build. Use Swift 6 with complete concurrency checking. When data formats change, update [schemas](schemas), Swift validation and compatibility checks together.

## Verification and delivery

- Match verification to the change. Use [Peat Dev and a temporary `PEAT_HOME`](README.md#build-and-test-from-terminal) for app and CLI tests. Report what you observed and what remains unverified.
- If the local test suite passes for the changes you’re pushing, you may push directly to `main` and include `[skip ci]` in the commit message to skip the duplicate CI run.
- Base independent PRs on current `main`. Use descriptive branches without a `codex/` prefix. Explain the benefit, list checks run and include screenshots for visible changes.
- Keep release notes brief and lead with what matters most to players. Follow the [release guide](CONTRIBUTING.md#publish-a-notarized-release) and publish only when requested.
- If GitHub Actions can’t get a runner for a requested release, cancel any queued release for that version. Then [publish locally](CONTRIBUTING.md#local-backup) with `Scripts/release.sh publish` from an up-to-date `main` checkout.
