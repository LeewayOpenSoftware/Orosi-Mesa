# Orosi-Mesa — branch orosi/26.3

Upstream Mesa `mesa-26.3.1` (`fec8830e9c94b1d67f3d8469467d5529fb2978cd`) plus this `orosi/` directory. **No Mesa source is modified** on this branch (0 patches); the Orosi WGL ICD is a configuration of upstream Mesa built with the LevBE toolchain. Orosi (the operating system) consumes the release asset `orosi-mesa-wgl-26.3.1-1-<arch>.zip` through `submodules/orosi-mesa.cmake` (option `ENABLE_OROSI_MESA`).

- `BUILD.txt` — exact pins, meson options and the registration contract (also shipped inside the payload).
- `PAYLOAD-SHA256SUMS` — hashes of the release assets.
- `build/s0.sh` — Windows-target toolchain on top of LevBE LLVM 23.1.7: mingw-w64 v14.0.0 (UCRT), winpthreads, libunwind/libc++abi/libc++, LLVM 23.1.7 libraries for x86_64/i686-w64-mingw32, meson 1.12.1.
- `build/s1.sh` + `build/cross-*.ini` — the Mesa build (llvmpipe + softpipe, static LLVM, `gallium-wgl-dll-name=orosi_mesa_wgl`).
- `tools/wglprobe.c` — the acceptance probe (3.3-core context, pixel formats, GL 2–4 entry points, GLSL 330 triangle readback).

Licences: Mesa (MIT), LLVM and libc++ (Apache-2.0 WITH LLVM-exception), mingw-w64 (see its COPYING files). The build scripts and probe are © 2026 Leeway Open Software, GPL-3.0-or-later. Lab receipt: `shared/libernt/orosi-mesa/reports/S1-WGL-ICD-amd64-2026-12-06.md` in the Leeway hive.
