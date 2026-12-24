# Contributing to Caffeine

Thanks for helping out!

## Reporting a bug

Open an issue and include:

- your macOS version and Mac model (Apple silicon or Intel)
- what you did, what you expected, and what happened
- for lid-closed or battery issues, the output of `pmset -g` and `pmset -g assertions`

## Making a change

1. Fork the repo and create a branch.
2. Run `bash test.sh`, then build with `bash build.sh` and try the app from `Caffeine.app`.
3. Keep it small: a few Swift files, no dependencies. Put decisions in `Sources/Logic.swift` or `Sources/Plan.swift` so they can be tested.
4. Open a pull request describing what changed and how you tested it.

The **Build** workflow tests and builds every pull request on a macOS runner, and attaches pictures of the panel as `snapshots`.
