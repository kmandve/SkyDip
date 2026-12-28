# Voxfoil

**Voice control for Apple silicon Macs, with a fast way to take over.**

Voxfoil is an independent fork of [MiniSkydive](https://github.com/MiG-NJU/MiniSkydive). The name pairs *vox*, Latin for voice, with a *parafoil*, the wing a skydiver steers.

The goal is to make “scroll down twice” feel like a shortcut, let you point out “the row above that one,” and stop the instant you take over. Everyday commands should work without an API key or subscription.

> [!IMPORTANT]
> **Development baseline.** This checkout still runs MiniSkydive. The Voxfoil features below are planned. There is no Voxfoil installer or Mac performance result yet. See the [test record and next steps](IMPLEMENTATION_STATUS.md).

## What we're building toward

| When you say… | Expected behavior |
| --- | --- |
| “Next tab” | Switch once and check that the selection changed. Keep the command on the Mac. |
| “Open Chrome… actually, Safari” | Wait for the correction. Open only Safari. |
| “Click that one” | Match what you pointed at when you spoke. Check that it still exists. Ask if two targets fit. |
| “Stop” | Cancel queued input and speech locally. Physical Escape must work even if the backend stalls. |
| “Send this” | Show the destination and content in a native confirmation. A changed recipient cancels approval. |

The performance measure starts at the last voiced sample and ends at the first **correct visible change**. We count errors, retries and abandoned tasks too. Speed claims will include the hardware, sample size, settings and test commands.

## Try the baseline tests

Use a fresh checkout and Python 3.12. The Python tests use synthetic inputs and mock services. No inference key is required. On macOS, use a Swift 6 toolchain for the native tests.

```bash
git clone https://github.com/kmandve/Voxfoil.git
cd Voxfoil
python3.12 -m venv .venv
.venv/bin/python -m pip install -e '.[dev]'
.venv/bin/python -m pip install --no-deps silero-vad
.venv/bin/python -m pytest -q -rs
```

On a Mac, build and test the Swift package without installing the app or changing the backend registration.

```bash
(cd app && swift build && swift test)
```

For Linux desktop tests, use the [Xvfb setup in CI](.github/workflows/ci.yml) and the [baseline commands](IMPLEMENTATION_STATUS.md#reproduce-the-linux-check). The [Arena](skydive-arena/README.md) provides interactive tasks for separate evaluations.

## Before running the app

The inherited [settings](config.toml) allow desktop input, screen monitoring, screenshot storage, actions during partial speech and a shell tool. Model providers you configure may receive screen content and charge for requests. Use a disposable test account with synthetic content. Keep real credentials, private screens and personal messages out of tests and issue reports.

The upstream bundle script can replace an existing MiniSkydive backend registration. Stick to the package tests above until the fork has an isolated app identity and data folder.

## Contributing and credit

[Open a Voxfoil issue](https://github.com/kmandve/Voxfoil/issues/new) with a small, reproducible case, expected behavior and observed result. Follow the [contribution guide](CONTRIBUTING.md) and target this fork for Voxfoil changes. Never include raw session logs or private screenshots.

Voxfoil builds on the work of [MiG-NJU and MiniSkydive contributors](https://github.com/MiG-NJU/MiniSkydive/graphs/contributors). The [original README, citations and acknowledgments](https://github.com/MiG-NJU/MiniSkydive/blob/6b1879aba6bfd1e5c805eb148313190ae6629417/README.md) describe the upstream system and its published results. This fork has rewritten the English README for its own setup and roadmap. Other platform guides still describe upstream.

Source code is available under [Apache 2.0](LICENSE). Third-party assets, model weights and voices have their own terms. This project is independent of OpenAI and the MiniSkydive maintainers.
