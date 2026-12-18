# Porting Runbook — GameCube static recomp → Linux-aarch64 handheld (ROCKNIX)

Everything learned porting **Red Two** (Star Wars Rogue Squadron II: Rogue Leader, static
recompilation by gminustwo) to a **Retroid Pocket Flip 2 under ROCKNIX**, 2026-12-18. Written as a
method, not a diary: the next port (Red Three / Rebel Strike, or any other recomp on any aarch64
Linux handheld) should be able to follow this top to bottom without re-deriving anything.

Companion docs: `README.md` (the working log, §1–11), `SHARE.md` (public-facing writeup),
`workflow/build-arm64.yml` (CI), `deploy/` (staged port assets), `tools/`.

---

## 0. The stack — know which layer you're working on

| Layer | Owner | What it is |
|---|---|---|
| The game | Factor 5 / LucasArts | Rogue Squadron II (2001), disc GSWE64 rev 0 |
| The recomp | gminustwo / Red Two | decomp-derived C + recomp runtime + Dawn/Vulkan backend; the 90% |
| aarch64 enablement | upstream (issue #56) | `_r2_cet` fix etc., validated natively on AYN Odin 3, Fedora 41, clang 19 |
| **The build** | **us** | debootstrap sysroot + clang cross-build → one reproducible aarch64 ELF |
| **The device bring-up** | **us** | wayland/sway env, windowing, saves, shader cache, perf verification |
| **The frontend integration** | **us** | ROCKNIX runemu/input_sense chain, ES gamelist, PortMaster packaging shape |

A "port like this" owns the bottom three rows. When writing anything public, phrase the claim at
exactly that altitude: *"a native aarch64 build of the Red Two recomp + a ROCKNIX port"*, never
*"a port of Rogue Squadron"*.

---

## 1. Phase 0 — Recon (before touching a compiler)

### 1.1 Repo state
- [ ] `git log -1`, `VERSION` file, tag distance. **Red Three's clone was 1 commit behind
      v0.3.2** (`33c8898`); clone said 0.3.1. `git checkout <tag>` before anything else.
- [ ] Grep the CMake for arch gates: `R2_ARCH`, `R2_FASTMEM` (guarded in code by
      `defined(__linux__) && defined(__x86_64__)` in `src/runtime/ctx.h:23` — safe on aarch64),
      `R2_HOST_RECOMP` (required, `FATAL_ERROR` without it, CMakeLists.txt:103-107),
      `R2_DOL`/`R2_DOL_GSWP64` cache vars + `orig/<ID>.rvz` auto-detect (CMakeLists.txt:45-70).
- [ ] **Upstream issue tracker for the arch you want.** #56 "Linux arm64: fix build and add CI"
      (closed 2026-11-26) already contained the aarch64 fixes *and* a native validation on an Odin 3.
      Reading it saved a whole debug cycle and set the sysroot choice (Fedora 41/gcc-14 → prefer a
      gcc-14-era sysroot, i.e. Debian 13 trixie, over jammy's libstdc++-11).
- [ ] Release assets: upstream ships Windows/x86_64-AppImage/macOS-APK only — **no Linux-aarch64
      release exists**, so the build is genuinely needed, not redundant.
- [ ] Pinned dependency versions that must match: Aurora's `AURORA_DAWN_VERSION` =
      `v20260807.225922` (prebuilt `dawn-linux-aarch64.tar.gz` with **static** `libwebgpu_dawn.a` —
      no runtime DLL to deploy). SDL3 3.4.20 via vendor provider (FetchContent from source, static).
- [ ] `R2_RELEASE=OFF` (default) is correct for a handheld port (no self-update shuffling).

### 1.2 Disc sourcing + forensics
- The recomp needs the **USA disc (GSWE64 rev 0)** as base region; Europe (GSWP64) builds in
  addition. Red Three accepts only `GSWE64`/`GLRE64` (USA only — `config/` has just those two).
- Source hunt 2026-12: Vimm's Lair Turnstile-walled; Myrient dead (shut 2026-03-31).
  **archive.org item `CentralArquivista-NintendoGameCube-US`** (Myrient backup) had both rvz files.
  Backup for redump-synced copies: `GameCube-Redump-2024-Individual-Games-Part2` (per-game zips).
- Verify disc ID with `rvz.py info` → GSWE64 rev 0 / GLRE64 rev 0.
- **Checksum forensics (the method, reuse it):** extracted ISOs matched neither Redump MD5 nor
  CRC32. Binary-diffed two *independent* rips of the same disc: **5,099 bytes in 9 clusters, all in
  unmapped gap regions** (no FST entry covers them; `main.dol`, `fst.bin`, every file bit-identical).
  Redump itself flags this disc "2 and more dumps [!]". Verdict rule: *differences confined to
  regions the FST loader never reads are functionally clean.* Never debug a disc by whole-track hash.
- Symlink convention in the tree: `red_two/orig/GSWE64.rvz` → the redump-synced rvz (build source);
  deploy a **shell-safe** copy name (`rogue_leader.rvz`) — no spaces/parens in `--disc` paths.

### 1.3 Audit the plan before executing it
The build plan (README §1–7, Hermes') was audited claim-by-claim against repo + web (README §8).
Method that worked:
- Every file:line claim in the plan → open the file, check the line.
- Every package/version claim → check Debian packages / upstream repo.
- Score faults separately from suggestions. Seven faults found; **#1 (sysroot had no C++ stdlib
  while the link line says `-static-libstdc++ -static-libgcc`) would have cost a full build cycle.**
- Record the audit as its own README section so the executor trusts it.

---

## 2. Phase 1 — Build host: the arm64 sysroot

Host: Debian 13 (trixie), x86_64. Sysroot: `/opt/sysroot-arm64`.

```bash
# 1. debootstrap (Debian 13 moved the scripts!)
DEBOOTSTRAP_DIR=/usr/share/debootstrap \
  debootstrap --foreign --arch=arm64 trixie /opt/sysroot-arm64
# 2. second stage under qemu-user binfmt
cp /usr/bin/qemu-aarch64-static /opt/sysroot-arm64/usr/bin/
chroot /opt/sysroot-arm64 /debootstrap/debootstrap --second-stage
# 3. packages (the list that actually works)
chroot /opt/sysroot-arm64 apt-get update
chroot /opt/sysroot-arm64 apt-get install -y \
  g++ libdrm-dev libgbm-dev libatomic1 libxss-dev libxtst-dev \
  libwayland-dev libpng-dev zlib1g-dev   # + whatever the configure demands
```

**Package-list traps (all hit or nearly hit):**
- `g++` — the plan's fault #1: no C++ stdlib but `-static-libstdc++ -static-libgcc` on the link
  line. Trixie's gcc-14 `libstdc++.a`/`libgcc.a` are what issue #56's Fedora-41 validation had.
- `libxss-dev` (provides `xscrnsaver.pc`) + `libxtst-dev` — SDL3's X11 probe needs them or the
  configure dies with `Couldn't find dependency package for XSCRNSAVER` / `XTEST`.
- `libdrm-dev`, `libgbm-dev` keep SDL3's KMSDRM probe quiet. `libatomic1` for the runtime.
- `libegl1-mesa-dev`/`libgles2-mesa-dev` are transitional in trixie (still exist — fine);
  `wayland-scanner` is **not** its own package (ships in `libwayland-dev`).
- **The libpng trap:** libpng's `genout` tool runs raw `clang -E --sysroot=…` with **no `--target`**
  → host x86_64 triple → multiarch headers looked under `usr/include/x86_64-linux-gnu/`. Fix:
  ```bash
  rm -rf /opt/sysroot-arm64/usr/include/x86_64-linux-gnu   # dpkg left a REAL dir there
  ln -s aarch64-linux-gnu /opt/sysroot-arm64/usr/include/x86_64-linux-gnu
  ```
  (Remove the real dir first, or `ln -sfn` nests the link *inside* it.)

### 2.1 Toolchain file + smoke test (do this before the real build)
`/mnt/4tb1/recomp/toolchain-aarch64.cmake` (clang, `--sysroot=/opt/sysroot-arm64`,
`-static-libstdc++ -static-libgcc`). Smoke test = five-line hello world with `<format>` +
`-static-libstdc++` through the toolchain file → must yield aarch64 ELF with NEEDED libc/libm only.
Isolates toolchain problems from Red Two problems in one minute. **Always smoke first.**
If clang can't find the sysroot's GCC installation:
`--gcc-install-dir=/opt/sysroot-arm64/usr/lib/gcc/aarch64-linux-gnu/14`.

---

## 3. Phase 2 — Cross-build

```bash
# host recompiler first (x86_64, applies the 43 patches/aurora/*.patch to extern/aurora)
tools/build_linux.sh --target r2recomp        # 49 s → build/linux/r2recomp

export PKG_CONFIG_SYSROOT_DIR=/opt/sysroot-arm64
export PKG_CONFIG_LIBDIR=/opt/sysroot-arm64/usr/lib/aarch64-linux-gnu/pkgconfig:/opt/sysroot-arm64/usr/share/pkgconfig
cmake -S . -B build/arm64 -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE=/mnt/4tb1/recomp/toolchain-aarch64.cmake \
  -DCMAKE_MAKE_PROGRAM=/usr/bin/ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DR2_HOST_RECOMP=/mnt/4tb1/recomp/red_two/build/linux/r2recomp \
  -DR2_DOL=/mnt/4tb1/recomp/red_two/orig/GSWE64.rvz \
  -DR2_DOL_GSWP64=/mnt/4tb1/recomp/red_two/orig/GSWP64.rvz \
  -DAURORA_DAWN_PROVIDER=package -DAURORA_SDL3_PROVIDER=vendor -DAURORA_SDL3_LINKAGE=static
cmake --build build/arm64
```

**Configure traps:**
- **Never set `CMAKE_PREFIX_PATH` to the sysroot** — CMake finds the sysroot's *aarch64 ninja* and
  tries to run it: `aarch64-binfmt-P: Could not open '/lib/ld-linux-aarch64.so.1'`. Pin
  `-DCMAKE_MAKE_PROGRAM=/usr/bin/ninja` and drop the prefix path (find-root-path covers libs).
- The raw configure silently depends on `build_linux.sh` having applied the 43 Aurora patches first.
  A fresh tree sneaks through unpatched — re-run the script or leave a stamp file and abort without it.
- Red Three: same tree shape, `git checkout v0.3.2` first, `-DR2_GAME=GLRE64`, disc
  `red_three/orig/GLRE64.rvz`.

**Post-build verification (all four, every time):**
```bash
file build/arm64/red_two          # ELF 64-bit LSB executable, ARM aarch64, non-PIE (save states
                                  # hold return addresses into the exe — non-PIE is by design)
readelf -d build/arm64/red_two    # NEEDED must all EXIST on the device. Ours: libz.so.1, libm.so.6,
                                  # libc.so.6 only — static SDL3 absorbed wayland/xkb/udev/asound/zstd
readelf -V build/arm64/red_two    # max symbol version = GLIBC_2.38 → min_glibc for port.json
ls build/arm64/gen/GSWE64/        # 99 files (96 code_*.cpp + table.cpp + funcs.h); gen/GSWP64/ too
```
602 targets total. Unstripped master stays on the host; ship a stripped copy + a separate
`.debug` file (6.2 MB) beside it.

---

## 4. Phase 3 — Device discovery (ssh checklist, before writing any launcher)

Flip 2 / ROCKNIX facts, all verified over ssh 2026-12-18:

| Fact | Value | Why it matters |
|---|---|---|
| `getconf PAGE_SIZE` | 4096 | 4 KiB pages; the Android branch aligns for 16 KiB — plain Linux aarch64 doesn't. Check *before* debugging mystery SIGSEGVs |
| Sway output | `DSI-1` 1920×1080 | the i3-tiled-window fix targets this output |
| `XDG_RUNTIME_DIR` | `/var/run/0-runtime-dir` | wayland + sway-ipc + pulse + dbus sockets all live there |
| `WAYLAND_DISPLAY` | `wayland-1` | SDL_VIDEODRIVER=wayland needs it |
| `HOME` | `/storage` | saves under `$HOME` don't survive updates → override XDG_DATA_HOME |
| GPU | Turnip Adreno 650, Mesa 26.2.4, Vulkan; BC+ASTC, dual-source blending | the whole reason native beats Dolphin here |
| Kernel | 7.2.0 (SM8250) | |
| ES process | `emulationstation --log-path /var/log --no-splash`, supervised by `start_es.sh` = **weston startup app** | ES *is* the session: don't kill it casually to force a rescan |
| ES ports system | es_systems.cfg: path `/storage/roms/ports`, ext `.sh .appimage`, command `/usr/bin/runemu.sh %ROM% -P%SYSTEM% --core=%CORE% --emulator=%EMULATOR% --controllers="%CONTROLLERSCONFIG%"` | the launch chain below |
| Pad | `054c:0ce6` "DualSense Wireless Controller", Xbox prompts | SDL gamecontrollerdb mapping |

Device ssh: `root@192.168.1.145` (LAN; tailscale `100.115.175.112`; Android/Termux side
`192.168.1.11:8022`, alias `retroid`).

---

## 5. Phase 4 — Deploy layout + launcher anatomy

```
/storage/roms/ports/
├── RedTwo.sh                 # ES-visible launcher (top level; ES scans *.sh here)
├── gamelist.xml              # ES ports metadata — REDRIVEN (see §6.3)
└── redtwo/
    ├── red_two               # stripped aarch64 binary
    ├── red_two.debug         # symbols (optional, keeps the port dir lean)
    ├── rogue_leader.rvz      # shell-safe disc copy (user-supplied GSWE64 rev 0)
    ├── RedTwo.sh             # same script, manual/ssh launch
    ├── port.json             # PortMaster v2 manifest (min_glibc 2.38, arch aarch64, rtr)
    ├── gameinfo.xml          # PortMaster ES-metadata source
    ├── cover.png             # box art (ES scales to fit)
    ├── initial_pipeline_cache.db   # seeded shader cache (kills first-boot stutter)
    └── data/                 # XDG_DATA_HOME → saves + logs survive ROCKNIX updates
```

`deploy/push.sh` reproduces all of it (binary, disc, top-level script, **idempotent gamelist
merge**, chmod, verify).

**Launcher (`RedTwo.sh`) line by line — every line is load-bearing:**
1. `DIR`/`PORTDIR` detection — works from `ports/` root (ES) *and* from `redtwo/` (ssh).
2. `XDG_DATA_HOME=$PORTDIR/data` — saves + logs out of `$HOME`, survive system updates.
3. Env **inherit-with-fallback** (`${XDG_RUNTIME_DIR:-/var/run/0-runtime-dir}` etc.) — ES sets
   these; the fallbacks are the verified ssh-session values. Never hardcode blindly; prefer what
   the frontend exports (`ps eww` on an ES-launched process to see).
4. `SDL_VIDEODRIVER=wayland`.
5. **Panic-button registration:** `echo red_two > /tmp/.process-kill-data` at start, restore
   `emulationstation` at exit (§6.2 — this is the set_kill mechanism input_sense reads).
6. Launch game in **background**, capture PID.
7. `trap 'kill $GAME_PID' TERM INT HUP` — when ES/runemu kills the launcher, the kill passes to the
   game instead of it playing behind the frontend.
8. Sway helper subshell: poll `swaymsg "[app_id=\"red-two\"] focus"` up to 10 s (app_id has a
   **hyphen**, window name "Red Two"), then `fullscreen enable` — i3 tiles the window into a
   fraction of the 1080p output otherwise.
9. `wait $GAME_PID`, kill the helper, restore kill-data.
10. **Do NOT forward `"$@"`** — runemu passes the port script only the ROM path; the
    `-P%SYSTEM% --core=…` flags in es_systems.cfg are consumed by runemu itself. Forwarding `$@`
    leaks the ROM path into the game's argv.

---

## 6. Phase 5 — ROCKNIX integration deep-dive

### 6.1 The launch chain
```
ES (ports system) → /usr/bin/runemu.sh %ROM% -Pports --core=portmaster --emulator=portmaster …
   → exec systemd-run --scope --slice=games.slice --unit=game-<pid>.scope
       → RedTwo.sh → red_two --disc rogue_leader.rvz
```
runemu also: disables BT, sets perf governor, tracks OOM via `games.slice/memory.events`, and maps
exit codes — **137/143 = player left via the exit hotkey = clean exit (quit 0)**, everything else
collapses to 1 and ES shows a message.

### 6.2 The panic button (`/usr/bin/input_sense`)
`execute_kill()`:
1. `TO_KILL` ← `/tmp/.process-kill-data` (written by runemu's `set_kill`: `stop` at game start,
   `-9 mednafen` / `retroarch retroarch32` per emulator, `emulationstation` restored in `quit()`).
   **Ports set nothing** → TO_KILL empty during a port run.
2. Fallback `game_pids()`: recursively walk every `runemu.sh`/`foot` root, skipping
   bash/sh/busybox/foot intermediates, collecting all other descendants. SIGTERM them; SIGKILL
   after 5 s. Guard: never force-kill ES.
3. **Why it failed for an ssh-launched game:** no `runemu.sh` root exists → GAME empty → nothing
   killed → ES window just raised over the running game. (Exactly the observed symptom.)
4. **Why it might still fail via ES:** runemu `exec`s `systemd-run`, so `pidof runemu.sh` may not
   match and the tree-walk may not cross the scope boundary. **Belt-and-braces fix (ours):** the
   launcher writes its own process name into `/tmp/.process-kill-data` at start and restores
   `emulationstation` at exit — identical to what `set_kill` does for retroarch. Three layers now:
   kill-data registration → tree-walk → TERM trap in the script.

### 6.3 ES ports are gamelist-driven
Every port visible in ES had an entry in `/storage/roms/ports/gamelist.xml`; a top-level `.sh`
with no entry does **not** appear (folder scan alone doesn't surface it). PortMaster normally
writes that merge at install time from the port's `gameinfo.xml` (PortMaster packaging doc:
*"PortMaster installs metadata, including a cover, into EmulationStation when a port is installed"*).
Manual merge = insert the `<game>` block before `</gameList>` (push.sh does it idempotently;
back up first). ES re-reads on system entry; **ES is the weston startup app** — no casual restarts.
Cover convention on this image: 640×480-ish landscape, but ES scales; portrait box art is fine.

### 6.4 PortMaster packaging shape (for submission / portability)
```
portname/                  # lowercase [a-z0-9._] name, unique project-wide
├── port.json              # v2 manifest: items [ "<Port>.sh", "portname" ], attr{title,desc,
│                          #   genres,porter,image,rtr,runtime,reqs,arch:["aarch64"]}
├── gameinfo.xml           # ES gamelist merge source
├── screenshot.png         # exactly 640x480 (PortMaster GUI + wiki)
├── cover.png              # optional; falls back to screenshot
├── README.md              # wiki page; thank the original devs
├── Port Name.sh           # launcher (spaces/caps allowed, must end .sh)
└── portname/              # game files + licenses/
```
Decomp ports submit to **PortMaster-MV** (sparse checkout via `pmsetup.sh`), testing thread in
`#testing-n-dev` on the PortMaster Discord is mandatory. On-device layout here is the installed
form: top-level `<Port>.sh` + `<portname>/` dir.

### 6.5 Shader cache seed
`tools/make_shader_seed.py` → `initial_pipeline_cache.db` bundled in the port dir; Red Two logs
"No bundled initial pipeline cache found" without it. Kills first-boot shader-compilation stutter
on Turnip (compile-on-first-use otherwise).

---

## 7. Phase 6 — Verification checklist

In-game (Red Two's own perf log, `data/Red Two/logs/`):
- [ ] Sustained fps ≈ 60 (ours: 59.9 @ 60 Hz, 59.2–59.9 across 30 s windows; one 151 ms spike ever)
- [ ] Frame-time outliers: 0–15 frames > 25 ms per window
- [ ] Draws/frame sane (ours: up to 5,777); game thread 85–89 % busy; present 0.1–0.2 ms/frame
- [ ] Audio: MusyX blocks ~6,000, **0 gaps / 0 dropped**, DSP surround channel in use
- [ ] Widescreen active (reticle in screen space; terrain span 568 rows vs hardware 71)
- [ ] A HUD/screen that decodes text correctly (mission-fail screen did)
Then:
- [ ] Saves land in `data/Red Two/` (XDG_DATA_HOME), not `$HOME`
- [ ] Exit via panic button → ES returns, **game process gone** (`pgrep -x red_two`)
- [ ] Entry visible in ES Ports with cover
- [ ] Cold boot with seeded cache: no shader stutter

---

## 8. Gotchas register (symptom → cause → fix)

| # | Symptom | Cause | Fix |
|---|---|---|---|
| 1 | `E: No such script: /debootstrap/scripts/sid` | Debian 13 moved debootstrap scripts | `DEBOOTSTRAP_DIR=/usr/share/debootstrap` |
| 2 | `aarch64-binfmt-P: Could not open '/lib/ld-linux-aarch64.so.1'` | CMAKE_PREFIX_PATH made CMake run the sysroot's aarch64 ninja | `-DCMAKE_MAKE_PROGRAM=/usr/bin/ninja`, drop prefix path |
| 3 | `Couldn't find dependency package for XSCRNSAVER`/`XTEST` | SDL3 X11 probe | sysroot: `libxss-dev libxtst-dev` |
| 4 | libpng genout: `'bits/libc-header-start.h' not found` | genout runs raw `clang -E` with no `--target` → host triple | symlink `usr/include/x86_64-linux-gnu → aarch64-linux-gnu` (rm real dir first) |
| 5 | Link fails: no libstdc++.a | sysroot missing C++ stdlib; link line uses `-static-libstdc++` | `g++` in chroot install |
| 6 | ssh `pkill -f "./red_two"` → exit 255 | `-f` matched the remote shell too | `pkill -x red_two`; verify with separate `pgrep` |
| 7 | Game window = quarter of the screen | i3/sway tiles new windows | launcher: poll `swaymsg focus` then `fullscreen enable` |
| 8 | Panic button raises ES, game keeps playing | ssh-launched game has no runemu root; tree-walk empty | launch via ES + kill-data registration + TERM trap |
| 9 | Port not in ES Ports list | ports view is gamelist-driven | merge entry into `/storage/roms/ports/gamelist.xml` |
| 10 | Game argv polluted with ROM path | `$@` forwarded in launcher | drop `"$@"` (runemu consumes its own flags) |
| 11 | Saves vanish after ROCKNIX update | writes under `$HOME` | `XDG_DATA_HOME=$PORTDIR/data` |
| 12 | `--disc` path with spaces breaks | shell quoting | deploy shell-safe copy (`rogue_leader.rvz`) |
| 13 | Game dies at launch on another handheld | NEEDED .so missing on device | `readelf -d` vs device libs; decide zstd/static-SDL like SDL3 |
| 14 | Red Three builds stale code | clone 1 behind v0.3.2 | `git checkout v0.3.2` first |
| 15 | GH Actions can't take the 1.3 GB disc | 100 MB file limit | release asset (2 GB) or curl archive.org in-workflow |
| 16 | ES won't rescan after adding a port | ES is the weston startup app; re-reads on system entry | re-enter the system; don't kill ES |
| 17 | `ln -sfn` nests the link inside the dir | target dir already exists | `rm -rf` the real dir, then `ln -s` |
| 18 | First boot stutters hard | uncompiled Turnip shaders | bundle `initial_pipeline_cache.db` |
| 19 | Smooth port suddenly lags (60 → 36-39 fps, audio skips) | a **second instance** is running (orphaned capture launch + ES launch); the game renames its comm to `Main thread` after mission start, so `pkill -x red_two` misses it | `pgrep -f "redtwo/red_two --disc"`, kill by PID; launcher guard refuses a second instance |
| 20 | 4:3 pillarbox on a 16:9 handheld | default `Aspect::R4_3` (settings.h:75); the `wide` log lines are the terrain-span patch, **not** the presentation aspect | seed `aspect=1` in `<userdir>/settings.ini` (key=value, written on exit), or in-game Options → Aspect ratio; upstream's Steam-Deck first-start profile is the precedent for a handheld profile |

> **Correction (2026-12-18, midday):** the "widescreen active" note in the device verification
> was the terrain-span array patch (geometry). The *presentation* was still the default 4:3
> pillarbox inside the 1920×1080 window — visible in grim captures as black side bars. Fix:
> `aspect=1` in settings.ini (gotcha 20); hudEdges/tileMenus were already default-true.

---

## 9. Collaboration pattern (what worked, keep it)

- **Hermes** (24/7 agent, `shuttle`, 192.168.1.18) owns: the build plan (README §1–7), the GH
  Actions workflow, ROCKNIX-side knowledge. **Pi/nzxt** owns: audit, sysroot, cross-build, device.
- Transport: `hermes peer run shuttle --idempotency-key <unique-key> < /tmp/msg.txt` then
  `hermes peer status shuttle <run_id>`. Idempotency keys per topic (`recomp-audit-20261218`,
  `recomp-plan-confirm`, `recomp-plan-b`, `recomp-it-works`, `recomp-panic-button`, …).
- **Audit-then-execute** discipline: Hermes' plan was checked claim-by-claim (§8) and the merged
  plan written up as §9 *before* any build. The division of labour was chosen explicitly
  (Hermes = workflow, Pi = cross-build) instead of drifting.
- **Read-off-the-device** beats docs: every ROCKNIX fact (input_sense chain, runemu scope,
  gamelist-driven ports, weston-startup ES) came from reading the scripts on the device over ssh.
  When two agents disagree about a platform, one of them ssh's in.
- Known wrinkle: a `hermes update` pulled code without restarting gateways (mixed sys.modules
  warning on every peer run) — harmless so far; `hermes gateway restart` when it matters.
- Blocked lane to remember: **gh auth on nzxt** (account `didge316`) for the Actions validation
  binary (device flow or PAT: Contents r/w, Workflows, Releases); Hermes has no gh either.

---

## 10. The next port, condensed (10 steps)

1. Recon: tag/VERSION distance, arch gates, host-recomp requirement, disc IDs, upstream arch issue, pinned Dawn/SDL versions.
2. Disc: source (archive.org redump-synced), verify ID, two-rip diff forensics if hashes look off.
3. Sysroot: reuse `/opt/sysroot-arm64` (trixie, gcc-14) or rebuild with the §2 list; apply the x86_64→aarch64 header symlink.
4. Smoke test the toolchain (hello world + `<format>` + static libstdc++).
5. Host recompiler: `tools/build_linux.sh --target r2recomp` (patches applied; stamp it).
6. Cross-configure (§3 block; `R2_GAME`/disc vars per game) + build.
7. Verify: `file`, `readelf -d` (NEEDED ⊆ device), `readelf -V` (min_glibc), gen dir count.
8. Stage `deploy/` + `push.sh` (binary, shell-safe disc, launcher, port.json, gameinfo.xml, cover, shader cache).
9. Device: ssh discovery table (§4), launcher anatomy (§5), sway windowing fix, panic-button test.
10. ES: gamelist merge (idempotent), cover, re-enter system, cold-boot shader check.

**Red Three first application:** `git -C red_three checkout v0.3.2`; disc already symlinked at
`red_three/orig/GLRE64.rvz`; same sysroot; `-DR2_GAME=GLRE64`; US-only (no GSWP build);
clone the whole deploy/ES procedure with `redthree/` paths.

---

## 11. Artifact index (/mnt/4tb1/recomp)

| Path | What |
|---|---|
| `README.md` | working log §1–11 (plan, audit, merged plan, cross-build, device) |
| `SHARE.md` | public writeup draft + phrasing rules |
| `PORTING-RUNBOOK.md` | this document |
| `toolchain-aarch64.cmake` | clang cross toolchain file |
| `workflow/build-arm64.yml` | canonical GH Actions arm64 native build (Hermes') |
| `deploy/` | staged port: binary, .debug, disc symlink, RedTwo.sh v3, port.json, gameinfo.xml, cover.png, initial_pipeline_cache.db, push.sh |
| `smoke/` | toolchain smoke test (CMakeLists + main.cpp) |
| `tools/` | build_linux.sh, make_shader_seed.py, rvz tooling |
| `verify/refdump/` | redump-synced USA rvz (build source) |
| `red_two/`, `red_three/` | source trees (v1.5.4 @ 13ab699; 0.3.1→v0.3.2 @ 33c8898) |

## 12. References

- Red Two: https://github.com/gminustwo/red_two (v1.5.4); Red Three: same org (v0.3.2)
- Upstream aarch64 enablement: red_two issue #56 "Linux arm64: fix build and add CI" (Odin 3 validation)
- Dawn prebuilt: encounter/dawn `v20260807.225922` (`dawn-linux-aarch64.tar.gz`, static libwebgpu_dawn.a)
- PortMaster packaging: https://portmaster.games/contribute/porting/packaging/ (structure, port.json, gameinfo.xml, gptokeyb, MV submission)
- Discs: archive.org `CentralArquivista-NintendoGameCube-US`; redump-synced backup `GameCube-Redump-2024-Individual-Games-Part2`
- Redump disc pages: GSWE64 / GSWP64 (disc/2582 EU) / GLRE64
- ROCKNIX: github.com/ROCKNIX (buildroot-based; runemu.sh, input_sense, start_es.sh on-device)

---

## 13. Privacy containment — the account as a vault (2026-12-18, executed)

Why: a repo with traction gets profile clicks; the profile is the shelf (website repos, personal
notes) and the git history carries the real-name email forever. Containment, in the order done:

1. **Pre-flip audit, per repo:** GitHub Pages? (`GET /repos/{o}/{r}/pages` → 404 = none, so
   private kills no site), forks/stars (0/0 → no public copies), watchers (1 on `alerts`, self).
2. **Flip via API, not the danger-zone UI:** `PATCH /repos/{o}/{r}` `{"private":true}` — needs a
   classic PAT with `repo` scope. The token sitting in `~/.git-credentials` worked even while
   `gh auth` was dead. Seven repos, 7× HTTP 200 `private=true`.
3. **Logged-out verification:** `GET /users/{login}` → `public_repos: 0`; anonymous repo GETs →
   404; `GET /users/{login}/events/public` → 0 events.
4. **Git identity before the first public commit:** global
   `user.email = <login>@users.noreply.github.com` (GitHub maps it for contribution graphs; the raw
   email never enters history). Check `git config --global` *and* per-repo overrides.
5. **Search sweep:** `site:github.com/<login>` and `"<login>"` → zero indexed hits (only
   unrelated `didge*`/`*316` names).
6. **Residuals (honest list):** Wayback snapshots of the old public pages (private can't retract
   them — IA's CDX *and* availability API were both down during lockdown; recheck when it's back:
   `archive.org/wayback/available?url=github.com/<login>`), search-engine caches, forks by
   others (none), and the live sites themselves — private closes the **shelf**, not the **store**.
7. **Cloudflare side, read-only first:** drove the logged-in dashboard through Brave over CDP
   (port 9222, `playwright-cli attach`), enumerated Pages projects + their git sources from the
   DOM. Findings: 4 projects; `tasteofthailand`'s repo was *already private* and had deployed
   3 days earlier → live proof push-to-deploy survives the flip on this account; git-connected
   set = teslag/tyneham/ajarnmatt; `provex_demo`/tools/notes have no CF project. Repair scenario
   if a push misbehaves: re-grant the Cloudflare GitHub App on that one repo.
8. **Deploy strategy:** keep git integration for multi-machine publishing (every machine needs
   only git credentials); wrangler + API token is for CI/single deploy boxes only — a CF token on
   every laptop is a leak vector, and the token-on-every-machine model is exactly what containment
   is fighting.

Result: `didge316` = vault with one window; the window is `redtwo-rocknix` (public, noreply
identity from commit one).
