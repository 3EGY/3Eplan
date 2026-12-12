# Instructions for AI coding agents (Claude Code, Codex and others)

**Read [`docs/HANDOFF_AR.md`](docs/HANDOFF_AR.md) first.** It is the full handoff (in Arabic): status, agreed decisions, what comes next, file map, build, release and Git rules. The roadmap and per-version details up to 0.20 are in [`docs/ROADMAP_AR.md`](docs/ROADMAP_AR.md).

## The essentials

- **Talk to the owner in Arabic** (status lines, summaries, questions). Code, file names, comments and commit messages stay in English.
- **Work branch: `phase-3/web`.** Never merge into `main` without the owner's explicit approval. `git pull` before editing.
- **This repository is public.** No secrets and no personal data. Stage files by name; never `git add -A` / `git add .`. Leave the two Arabic documents at the repo root as they are.
- **One feature = web and iPhone together.** Logic goes in `ThreeEPlan/Core` (shared Swift, no UIKit/ARKit/SwiftUI). The core also runs as WebAssembly with `FoundationEssentials` only. Then:
  - a bridge call in `web/core/Sources/E3Core/Bridge/*Calls.swift`;
  - the web UI in `web/site/src` (Vite, TypeScript, Preact, three.js);
  - the SwiftUI screens in `ThreeEPlan/`.
- **A new file in `ThreeEPlan/Core` must be added to `TestsLinux/run.sh`**, or the Linux core tests fail to compile. Add checks to `TestsLinux/main.swift`.
- UI text: `tr("English", "عربي")` (Swift) / `tr('English', 'عربي')` (TypeScript). Arabic and English only.
- **No Mac here: Swift is built and tested only by GitHub Actions.**
  - `Build and test` (`ios.yml`) gives the artifacts `3Eplan-unsigned-ipa` and `lighting-pictures` (simulator screenshots from `-demo <screen>`). It takes about 25–30 min.
  - `Web site` (`web.yml`) builds the core to WebAssembly and publishes https://3egy.github.io/3Eplan/ from `phase-3/web`.
- Local web: copy the built core with `git show origin/gh-pages:core.bin > web/site/public/core.bin`, then `cd web/site && npm ci && npm run dev -- --port 5199`. Check with `npm run check`.
- **Every build handed to the owner must change something visible.**
  - Bump `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml`. The next one is 0.27.0 build 29.
  - Look at the simulator pictures yourself.
  - Deliver `3Eplan-<version>-<build>-unsigned.ipa`. The owner installs it with Sideloadly.
  - Say plainly what was not tested on a real device.
- Docs-only commits: add `[skip ci]` to the message.
