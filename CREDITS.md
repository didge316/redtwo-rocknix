# Credits

The port layer stands on four sets of shoulders. In order of size:

## The game

**Star Wars Rogue Squadron II: Rogue Leader** — Factor 5 / LucasArts, 2001 (GameCube).
The port recompiles and plays your own disc image of it.

## The recompilation

**Red Two** — [gminustwo](https://github.com/gminustwo/red_two) and contributors.
A static recompilation of the GameCube original: decomp-derived C, the recomp runtime, and the
Dawn/Vulkan backend. Version used: v1.5.4. MIT licensed.

**aarch64 enablement** — upstream, [red_two#56](https://github.com/gminustwo/red_two/issues/56)
"Linux arm64: fix build and add CI", validated with a native build on an AYN Odin 3 (Fedora 41
container, clang 19). The code-side enablement was already upstream when this port started; what
was missing was a shipped Linux-aarch64 binary and a handheld/frontend integration.

Pinned dependencies: [Dawn prebuilt](https://github.com/encounter/dawn) `v20260807.225922`
(static `libwebgpu_dawn.a`), SDL3 3.4.20 (built static from source by the port's build).

## The disc image

Red Two needs the USA disc (**GSWE64 rev 0**) as base region. You supply your own copy of the
image. Reference rips used during development: archive.org item
`CentralArquivista-NintendoGameCube-US` (a Myrient backup) and, for a redump-synced comparison
rip, `GameCube-Redump-2024-Individual-Games-Part2`. Two independent rips of this disc differ by
~5 KB confined to unmapped gap regions the FST loader never reads — Redump itself flags it
"2 and more dumps [!]" — which is how the rip used here was proven clean.

## The platform

**ROCKNIX** (github.com/ROCKNIX) — the aarch64 Linux handheld distro the port targets; its
`runemu.sh` / `input_sense` launch-and-kill chain is documented in
[docs/DEVICE-NOTES.md](docs/DEVICE-NOTES.md). **PortMaster**
(portmaster.games) — the port packaging conventions (port.json, gameinfo.xml, port directory
layout) this port follows.

## The port layer

Build toolchain, device bring-up, and ROCKNIX/PortMaster integration: **didge316**.
The build plan was drafted with **Hermes**, an AI agent running 24/7 on a shuttle box; it was
audited claim-by-claim against the repo and web, merged with the fixes it exposed, and split by
domain (workflow vs cross-build vs device). The audit and the run of walls it climbed are written
up in [docs/PORTING-RUNBOOK.md](docs/PORTING-RUNBOOK.md) — including the ones Hermes' plan got
wrong, so the record stays honest.
