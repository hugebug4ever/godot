# Mini-game startup templates

This directory builds the self-hosted Godot mini-game templates for branch
`minigame/4.7.2-startup-perf`. It is not an official or certified template.

The build pins:

- Godot `4.7.2-stable` plus this branch's startup implementation.
- `godot_for_minigame v0.3.4` compatibility contract.
- Emscripten `4.0.3` and SCons `4.11.1`.
- A non-SIMD, single-threaded, 2D-only release template.
- `compat` as the default startup policy. Staged scheduling and lazy
  initialization are opt-in through project settings.

Build and validate one flavor locally:

```bash
source /path/to/emsdk/emsdk_env.sh
minigame/scripts/build_wasm_template.sh release
minigame/scripts/build_wasm_template.sh trace
```

Set `MINIGAME_EMSDK_DIR` to let the script activate an existing emsdk. Set
`MINIGAME_BUILD_ROOT`, `MINIGAME_OUTPUT_ROOT`, or `MINIGAME_BUILD_JOBS` to
control cache, output, and parallelism.

The default output is under `.cache/minigame-template/output/<flavor>/`.
Each validated bundle has three files:

- `*.zip`: the five-file template bundle consumed by the exporter.
- `*.zip.sha256`: checksum for pinning in a game repository.
- `*.provenance.json`: source commit, toolchain, build flags, ABIs, and hashes.

The release bundle is the player template. The trace bundle enables
`MINIGAME_STARTUP_TRACE=1` and `MINIGAME_DEEP_TRACE=1` and is diagnostic only.
Dirty local source trees are allowed for development and recorded as dirty;
CI requires a clean tree.

Push a tag matching `minigame-v4.7.2.*`, or run the
`Minigame Startup Template` workflow manually, to build both flavors. A tag
automatically publishes GitHub Release assets, and the workflow refuses to
replace an existing release. A manual run accepts an optional release tag and
otherwise only uploads short-lived workflow artifacts.

Validate an existing bundle:

```bash
minigame/scripts/verify_wasm_template.sh \
  .cache/minigame-template/output/release/<bundle>.zip \
  .cache/minigame-template/output/release/<bundle>.provenance.json
```
