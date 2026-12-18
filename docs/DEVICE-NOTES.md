# DEVICE-NOTES — ROCKNIX integration on a Retroid Pocket Flip 2

Companion: [PORTING-RUNBOOK.md](PORTING-RUNBOOK.md) (method, gotchas, checklist). Facts verified on-device 2026-12-18 (SM8250, kernel 7.2.0, Mesa 26.2.4/Turnip).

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
