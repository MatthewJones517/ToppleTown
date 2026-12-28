<div align="center">

<img src="web/icons/Icon-192.png" alt="Topple Town icon" width="96" />

# Topple Town

**Fling rocks. Topple towers.**

A stylized 3D physics slingshot game built with Flutter and [Flutter Scene](https://pub.dev/packages/flutter_scene).

[![Watch the Demo](https://img.shields.io/badge/Watch-Demo%20Video-FF0000?style=for-the-badge&logo=youtube)](https://www.youtube.com/watch?v=hr-2-3200rQ)
[![Download for Windows](https://img.shields.io/badge/Download-Windows%20x64-2ea44f?style=for-the-badge&logo=windows)](https://github.com/MatthewJones517/ToppleTown/releases/latest)
[![Flutter Scene](https://img.shields.io/badge/Engine-flutter__scene-02569B?style=for-the-badge&logo=flutter)](https://pub.dev/packages/flutter_scene)
[![Rapier Physics](https://img.shields.io/badge/Physics-Rapier%203D-E44D26?style=for-the-badge)](https://rapier.rs)
[![SoLoud Audio](https://img.shields.io/badge/Audio-SoLoud-7B61FF?style=for-the-badge)](https://solhsa.com/soloud/)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow?style=for-the-badge)](LICENSE)

<br />

<img src="docs/screenshots/title.jpg" alt="Topple Town title screen" width="100%" />

</div>

---

## About This Experiment

**Topple Town** started as an experiment to see what it's like to build a complete, polished 3D game using **[Flutter Scene](https://pub.dev/packages/flutter_scene)** (powered by Flutter GPU), **[Rapier](https://rapier.rs)** (`flutter_scene_rapier`), and **SoLoud** (`flutter_scene_soloud`).

**Honestly, I came away seriously impressed with Flutter Scene.** Putting together a full 3D game loop entirely in Dart—with stylized toon materials, ink outlines, directional shadows, destructible glass and TNT fireworks, dynamic follow-cameras, particle effects, and spatialized audio—felt remarkably smooth and cohesive:

- **Real performance headroom:** The game hits 144+ fps with directional shadows and 150+ active dynamic physics bodies even on an integrated Intel GPU (see [docs/engine-notes.md](docs/engine-notes.md) for measured numbers).
- **Seamless 3D + Flutter UI:** Overlaying crisp, animated HUD elements, level-select cards, and score tallies over a live 3D `SceneView` is just standard Flutter widget composition.
- **Testable physics out of the box:** Rapier runs completely headless inside `flutter test` with no window or GPU, making it possible to automatically verify that every level stands still until hit and replay real solutions for every star rating.
- **Self-contained asset pipeline:** Every 3D model and every sound effect/music track in this repo is generated from scripts (`tools/blender` and `tools/audio`) and imported directly through Flutter Scene's build hooks.

If you're curious about building 3D experiences or games in Flutter, [`docs/engine-notes.md`](docs/engine-notes.md) also documents the practical notes, benchmarks, and gotchas discovered along the way.

## Download & Play (Windows)

Want to try it without setting up a Flutter toolchain? Grab the prebuilt Windows executable from the **[Releases](https://github.com/MatthewJones517/ToppleTown/releases/latest)** page:

1. Download `ToppleTown-v1.0.0-windows-x64.zip` from the latest release.
2. Extract the archive.
3. Run `ToppleTown\topple_town.exe`.

> [!NOTE]
> The game has been developed and tested on Windows desktop (x64). Because the executable isn't code-signed, Windows SmartScreen may ask you to click **More info -> Run anyway** on first launch.

## Screenshots

<table>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/aiming.jpg" alt="Aiming at Tipsy Towers with the slingshot and trajectory arc" />
      <p align="center"><em>Point-and-pull slingshot aiming with a live trajectory arc and power meter</em></p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/tipsy_collapse.jpg" alt="Tipsy Towers collapsing mid-shot" />
      <p align="center"><em>Dynamic action camera following twin leaning towers as they buckle and topple</em></p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/glasshouse_blast.jpg" alt="TNT explosion shattering The Glasshouse" />
      <p align="center"><em>Fireworks crates shattering glass panels and cubes in The Glasshouse</em></p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/keep_collapse.jpg" alt="Smashing the spire of Keep of the Very Tall King" />
      <p align="center"><em>Toppling the spire in Keep of the Very Tall King</em></p>
    </td>
  </tr>
</table>

## Levels

Pull back the sling, let a rock fly, and knock every villager off their structure in as few rocks as possible:

1. **First Fling** — *A wobbly welcome.*
2. **Tipsy Towers** — *Two towers, one bad idea.*
3. **The Glasshouse** — *Whatever you do, throw stones.*
4. **Keep of the Very Tall King** — *Long live the king. Briefly.*

A level is cleared when no villager is left standing, and lost if you run out of rocks first. Star ratings depend on how few rocks a clear took (thresholds are defined in [`lib/game/contract/scoring.dart`](lib/game/contract/scoring.dart)).

## Controls

| Input | Action |
| --- | --- |
| **Click on a target, pull back, release** | Aim at that spot and fire — the further you pull, the harder the shot |
| **W / S**, **Up / Down**, or **Mouse Wheel** | Raise and lower the aim point |
| **A / D** or **Left / Right** | Move the aim point sideways |
| **R** | Restart the current level |
| **Esc** | Pause |
| **F11** or **Alt + Enter** | Toggle fullscreen |

## Building from Source

Requires the [Flutter SDK](https://docs.flutter.dev/get-started/install) (developed with Flutter 3.50 / Dart 3.14). Currently developed and tested on **Windows desktop**; the other platform folders are stock Flutter scaffolding and have not been tested.

```bash
flutter pub get
flutter run -d windows --enable-flutter-gpu
```

> `--enable-flutter-gpu` is only needed for `flutter run`. A compiled Windows build (`flutter build windows`, outputting `build/windows/x64/runner/Release/topple_town.exe`) enables Flutter GPU automatically in `windows/runner/main.cpp`.

## Running Tests

```bash
flutter analyze
flutter test
```

The physics simulation runs headlessly inside `flutter test` with no window or GPU: every level is verified to rest stably until struck, and recorded solutions are replayed for every star tier ([`test/levels`](test/levels)). The UI is checked against golden reference images in [`test/ui/goldens`](test/ui/goldens).

## Project Structure

| Path | Description |
| --- | --- |
| [`lib/main.dart`](lib/main.dart) | Entry point; wires the game together and documents the `--scenario` scripting flags |
| [`lib/game`](lib/game) | Core simulation and rules (`game_sim.dart`), live game loop and camera director (`slingshot_game.dart`, `camera_director.dart`), and tuning (`tuning.dart`) |
| [`lib/game/contract`](lib/game/contract) | Clean boundaries between simulation, visuals, audio, and UI |
| [`lib/game/levels`](lib/game/levels) | The four playable levels, built with a compact level-builder DSL |
| [`lib/render`](lib/render) | Stylized 3D look: toon shading, ink outlines, stage environment, and particle VFX |
| [`lib/audio`](lib/audio) | Audio mixer and SoLoud spatial audio backend |
| [`lib/ui`](lib/ui) | Flutter UI drawn over the 3D scene: menus, HUD, pause, and results tally |
| [`lib/dev`](lib/dev) | Developer harnesses: frame capture, frame-time profiler, and standalone renderer/audio/UI previews |
| [`test`](test) | Unit, headless physics, level-solution, and UI golden tests |
| [`tools/blender`](tools/blender), [`tools/audio`](tools/audio) | Procedural generators for all 3D models (`.glb`) and audio assets (`.ogg`) |
| [`tools/levels`](tools/levels) | Automated shot-search tool used to calibrate level difficulty and star thresholds |
| [`docs/engine-notes.md`](docs/engine-notes.md) | Measured facts, benchmarks, and gotchas from building on `flutter_scene` + Rapier |

## Rebuilding Procedural Assets

<details>
<summary>How to regenerate all sounds and 3D models from scratch</summary>

All sounds and 3D models are generated by scripts in `tools/`. Each script writes to an ignored `out/` folder beside itself, while the game loads the committed copies in `assets/audio` and `assets/models`. Use `--install` to copy freshly built assets into `assets/`, and `--check` to verify that `out/` and `assets/` match. Run all commands from the repository root.

### Sounds (Python 3 + `ffmpeg` on `PATH`)

```bash
python tools/audio/build.py              # build tools/audio/out and verify
python tools/audio/verify.py             # re-verify without rebuilding
python tools/audio/build.py --install    # build, verify, and copy .ogg files into assets/audio
python tools/audio/build.py --check      # compare tools/audio/out/ogg against assets/audio
```

`--only poof,explosion` limits a build (and `--install`) to specific sounds. `--install` refuses to run with `--no-verify`.

### 3D Models (Blender)

```bash
blender --background --factory-startup --python-exit-code 1 --python tools/blender/build_all.py --
blender --background --factory-startup --python-exit-code 1 --python tools/blender/build_all.py -- --install
python tools/blender/build_all.py --check
```

The first command builds and verifies every model in `tools/blender/out` against the asset contract. `--install` copies all `.glb` files and `manifest.json` into `assets/models` (even when `--only id,id` limited what was rebuilt). `--check` compares `tools/blender/out` with `assets/models` without requiring Blender.

`--install` never deletes removed assets automatically—delete obsolete files by hand if a sound or model is removed.

</details>

## License

This project is licensed under the [MIT License](LICENSE). Bundled UI fonts (*Titan One* and *Fredoka*) are licensed under the SIL Open Font License (see `assets/fonts/`).
