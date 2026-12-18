# BUILD — from bare host to aarch64 ELF

Companion: [PORTING-RUNBOOK.md](PORTING-RUNBOOK.md) (method, gotchas, checklist). Extracted from the Red Two / Flip 2 port, 2026-12-.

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
