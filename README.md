# redtwo-rocknix

**Star Wars Rogue Squadron II: Rogue Leader**, running natively on Linux aarch64 — a build of the
[Red Two](https://github.com/gminustwo/red_two) static recompilation plus a **ROCKNIX port** for
the Retroid Pocket Flip 2 and other aarch64 Linux handhelds. No Dolphin, no box64, no emulation:
one ELF, 60 fps on Turnip.

![cover](port/cover.png)

## What this is (and what isn't)

Framing first, so the credit lands where it belongs:

- **The game** is Rogue Squadron II: Rogue Leader — Factor 5 / LucasArts, 2001.
- **The recomp** is [Red Two](https://github.com/gminustwo/red_two) by gminustwo and
  contributors: a static recompilation of the GameCube original. That is the hard 90%, and it isn't
  mine. Upstream also enabled the aarch64 build path
  ([red_two#56](https://github.com/gminustwo/red_two/issues/56), validated natively on an AYN
  Odin 3) — but never shipped a Linux-aarch64 release.
- **This repo** is the layer on top: the build toolchain (debootstrap arm64 sysroot + clang
  cross-build, reproducible), the device bring-up (wayland/sway environment, windowing, saves,
  seeded shader cache, perf verification), and the ROCKNIX/PortMaster integration (ES gamelist,
  PortMaster-shaped port directory, exit-button fix). A port of the recomp, not of the disc.

Full credit stack: [CREDITS.md](CREDITS.md).

## Performance (Retroid Pocket Flip 2)

| | |
|---|---|
| Frame rate | 59.9 fps @ 60 Hz sustained (59.2–59.9 across 30 s windows) |
| Frame-time outliers | 0–15 frames > 25 ms per window; one 151 ms spike ever |
| Draws / frame | up to 5,777; game thread 85–89 % busy; present 0.1–0.2 ms/frame |
| Audio | ~6,000 MusyX blocks, **0 gaps, 0 dropped**, DSP surround channel in use |
| Widescreen | active (reticle in screen space; terrain span 568 rows vs hardware 71) |
| GPU | Turnip Adreno 650, Mesa 26.2.4, Vulkan; BC + ASTC, dual-source blending |

## Requirements

- An aarch64 Linux handheld running **ROCKNIX** (tested: Retroid Pocket Flip 2, SM8250, 4 KiB
  pages). Other aarch64 Linux boxes with Vulkan should work; untested elsewhere.
- Your **GSWE64 rev 0** disc image (Red Two recompiles the USA disc as base region; Europe GSWP64
  is built in addition). Placed in the port dir as `rogue_leader.rvz`.
- glibc ≥ 2.38 (the binary's max symbol version).

## Install

On the device (or via `scripts/push.sh` from any machine with ssh access):

```
/storage/roms/ports/
├── RedTwo.sh                 # ES-visible launcher (top level)
├── gamelist.xml              # merge in the entry from port/gameinfo.xml (see below)
└── redtwo/
    ├── red_two               # the binary (release asset)
    ├── rogue_leader.rvz      # your GSWE64 rev 0 disc image
    ├── RedTwo.sh             # same script, for manual/ssh launch
    ├── port.json             # PortMaster v2 manifest
    ├── gameinfo.xml          # ES metadata source
    ├── cover.png
    └── data/                 # saves + logs (XDG_DATA_HOME), survives system updates
```

1. Copy the `port/` contents into `/storage/roms/ports/redtwo/`, plus `RedTwo.sh` at the top of
   `/storage/roms/ports/`.
2. Put your disc image in as `redtwo/rogue_leader.rvz`.
3. `chmod +x` the scripts and the binary.
4. ES's Ports view is gamelist-driven: merge the `<game>` entry from `port/gameinfo.xml` into
   `/storage/roms/ports/gamelist.xml` (PortMaster normally writes this merge at install time;
   `scripts/push.sh` does it idempotently).
5. Re-enter the Ports system in ES. Launch.

## Notes

- **Saves** live under `<portdir>/data/` via `XDG_DATA_HOME`, so ROCKNIX system updates don't eat them.
- **Exit / panic button:** ROCKNIX's `input_sense` kill chain walks the `runemu.sh` process tree,
  which may not cross the `systemd-run --scope` boundary — the launcher registers its own process
  name for the frontend to find, traps TERM itself, and restores the idle kill-data on exit.
  Three layers, because handhelds deserve redundancy.
- **Shader cache:** ship `initial_pipeline_cache.db` (seeded via Red Two's tooling) to kill
  first-boot shader-compilation stutter on Turnip.
- **Windowing:** sway/i3 tiles new windows into a fraction of the output; the launcher polls
  `swaymsg` for the map, focuses it, and goes fullscreen.

## Building from source

- [docs/BUILD.md](docs/BUILD.md) — sysroot, toolchain, cross-build, verification.
- [`.github/workflows/build-arm64.yml`](.github/workflows/build-arm64.yml) — native arm64
  runner build (disc fetched from archive.org in-workflow; no disc upload needed).
- Release assets carry the stripped binary + a separate debug-symbols file.

## Layout

```
├── README.md
├── CREDITS.md
├── LICENSE
├── docs/
│   ├── PORTING-RUNBOOK.md    # the method: any recomp → any aarch64 handheld
│   ├── BUILD.md              # host → aarch64 ELF
│   └── DEVICE-NOTES.md       # ROCKNIX integration, device facts
├── port/                     # the port: launcher, manifests, metadata, cover
├── scripts/
│   ├── push.sh               # idempotent device deploy + gamelist merge
│   └── toolchain-aarch64.cmake
└── .github/workflows/build-arm64.yml
```

## Credits & license

Port layer (scripts, manifests, launcher, docs): **MIT** — see [LICENSE](LICENSE).
The recomp, its aarch64 enablement, and the game: [CREDITS.md](CREDITS.md).
