# SkyDip development record

## Baseline · 2026-12-28

The public fork starts at [MiniSkydive 6b1879a](https://github.com/MiG-NJU/MiniSkydive/commit/6b1879aba6bfd1e5c805eb148313190ae6629417). Only repository documentation has changed. [MiniSkydive-Pro b768c6b](https://github.com/chensnathan/MiniSkydive-Pro/commit/b768c6b48c7cd6a88bd8a157d6db1817a735f7cb) shares ancestor `3979e60` and is a reference for experiments. No donor code has been merged.

The original Python suite ran under Linux x86_64, Xvfb and CPython 3.12.3. It finished in **59.50 seconds** with **353 passed, 3 skipped and 44 warnings**. The skipped tests require a cached SenseVoice model, Windows installers or Windows command execution. The warnings cover deprecated test client, screen capture and locale APIs.

This measures the time to run the tests. Mac speech latency, visual accuracy, energy use, stop latency and provider charges remain unmeasured. No live inference was used.

### Reproduce the Linux check

Start at the repository root with the environment in the [README](README.md#try-the-baseline-tests). The reference run used the desktop and audio libraries in the [Linux CI job](.github/workflows/ci.yml) in an isolated environment, including PortAudio, Tk, xdotool, Xvfb and xauth.

```bash
git rev-parse HEAD
.venv/bin/python -m pip install mss
xvfb-run -a .venv/bin/python -m pytest -q -rs --tb=short
```

## Work remaining

1. Record the native baseline on an Apple silicon Mac. Establish an isolated app identity, a synthetic replay, a local stop path and privacy controls before testing any live input.
2. Validate the optional vision route with synthetic data and enforce a free-only budget. A missing or uncertain balance must leave local commands available.
3. Route common commands locally. Bind every visual decision to the right frame, display and window, then verify the effect.
4. Compare local speech engines and improve interruption, verification and memory. Check the packaged app, rollback and release permissions.

### Resume on a Mac

Use a clean checkout. Run the [Python setup](README.md#try-the-baseline-tests) first, then record the following with the test result. Do not run a packaging or registration script for this baseline.

```bash
git status --short --branch
git rev-parse HEAD
sw_vers
uname -m
sysctl -n machdep.cpu.brand_string hw.memsize
swift --version
(cd app && swift build && swift test)
```

For each milestone, record what changed, the exact test command, observed results, remaining failures and the next safe step. Keep identifying information, credentials and screen content out of this file.

## SkyDip integration · 2026-12-28

The public fork is now SkyDip. The upstream native baseline at `89dc1c7` built on macOS with all 18 Swift tests passing. SkyDip keeps the original entry points separate. Its own authenticated loopback service owns no desktop input and reads no legacy registration. The provider and workflow suites use synthetic inputs. Live billing and private desktop data remain outside these checks.

Reproduce the portable checks with `.venv/bin/python -m pytest -q tests/test_skydip_*.py`. Next check the native executor against focused-window changes and cancellation on the Mac.
