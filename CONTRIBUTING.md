# Contributing to Caffeine

Thanks for helping out!

## Reporting a bug

Open an issue and include:

- your macOS version and Mac model (Apple silicon or Intel)
- what you did, what you expected, and what happened
- for lid-closed or battery issues, the output of `pmset -g` and `pmset -g assertions`

## Making a change

1. Fork the repo and create a branch.
2. Build with `bash build.sh` and test the app from `Caffeine.app`.
3. Keep it small: the app is intentionally a single Swift file with no dependencies.
4. Open a pull request describing what changed and how you tested it.

The **Build** workflow compiles every pull request on a macOS runner, so you'll see straight away if something doesn't compile.
