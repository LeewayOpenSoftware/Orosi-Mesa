#!/bin/bash
# Orosi-Mesa 2B - S1: build the WGL ICD (orosi_mesa_wgl.dll) from upstream Mesa 26.3.1 for one or both
# Windows triples, INSIDE the orosi-mesa-2b container (/w = ~/orosi-mesa-2b), on top of the S0 toolchain.
#   s1.sh [x86_64-w64-mingw32|i686-w64-mingw32|all] [extra meson args...]
# Output: /w/out/mesa-<triple>/{orosi_mesa_wgl.dll,opengl32.dll(unused),imports.txt,meson-log.txt}
set -euo pipefail
W=/w; OUT=$W/out; LEVBE=$OUT/levbe; BIN=$OUT/bin; SYSROOT=$OUT/sysroot
MESON="python3 $OUT/meson-1.12.1/meson.py"
SRC=$W/src/mesa-26.3.1
J=${J:-6}
PATH=$BIN:$LEVBE/bin:$PATH; export PATH
log() { echo "[$(date -u +%FT%TZ)] $*"; }
sel="${1:-all}"; shift || true
case "$sel" in all) TRIPLES="x86_64-w64-mingw32 i686-w64-mingw32" ;; *) TRIPLES="$sel" ;; esac

for T in $TRIPLES; do
  if [ "$T" = x86_64-w64-mingw32 ]; then CPU=x86_64; FAM=x86_64; else CPU=i686; FAM=x86; fi
  CROSS=$W/build/cross-$T.ini
  # llvm-config for the Windows-target LLVM: the native LevBE llvm-config (same 23.1.7, same X86-only
  # component set) answers, with prefix paths rewritten to /w/out/llvm-<triple> and the system libs
  # replaced by the Windows set. Meson's cmake method dropped LLVMCore (LINK_ONLY generator
  # expressions it cannot parse), so the config-tool method is used instead.
  cat > "$BIN/$T-llvm-config" <<EOF
#!/usr/bin/env python3
import subprocess, sys, re
NATIVE = "$LEVBE/bin/llvm-config"
HOST = subprocess.run([NATIVE, "--prefix"], capture_output=True, text=True).stdout.strip()
TGT = "$OUT/llvm-$T"
WINLIBS = "-lpsapi -lshell32 -lole32 -luuid -ladvapi32 -lws2_32 -lntdll"
args = sys.argv[1:]
if args == ["--shared-mode"]:
    print("static"); sys.exit(0)
want_sys = "--system-libs" in args
rest = [a for a in args if a != "--system-libs"]
out = ""
if rest:
    r = subprocess.run([NATIVE] + rest, capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stderr); sys.exit(r.returncode)
    out = r.stdout.replace(HOST, TGT)
    out = re.sub(r"\s-l(z|zstd|tinfo|xml2|edit|rt|dl|m|pthread)\b", "", out)
if want_sys:
    out = out.rstrip("\n") + ("\n" if out.strip() else "") + WINLIBS + "\n"
sys.stdout.write(out)
EOF
  chmod +x "$BIN/$T-llvm-config"
  "$BIN/$T-llvm-config" --version; "$BIN/$T-llvm-config" --libdir; "$BIN/$T-llvm-config" --libs core | head -c 200; echo
  cat > "$CROSS" <<EOF
[binaries]
c = '$BIN/$T-clang'
cpp = '$BIN/$T-clang++'
ar = '$LEVBE/bin/llvm-ar'
strip = '$LEVBE/bin/llvm-strip'
windres = '$BIN/$T-windres'
llvm-config = '$BIN/$T-llvm-config'
# cmake deliberately unavailable: meson tries the cmake method for LLVM first and it drops libraries
# (LINK_ONLY generator expressions); with no cmake it falls through to the llvm-config method.
cmake = '/nonexistent/cmake'
pkg-config = 'false'
[host_machine]
system = 'windows'
cpu_family = '$FAM'
cpu = '$CPU'
endian = 'little'
[properties]
cmake_prefix_path = '$OUT/llvm-$T'
needs_exe_wrapper = true
[cmake]
CMAKE_SYSTEM_NAME = 'Windows'
CMAKE_SYSTEM_PROCESSOR = '$CPU'
CMAKE_C_COMPILER = '$BIN/$T-clang'
CMAKE_CXX_COMPILER = '$BIN/$T-clang++'
CMAKE_AR = '$LEVBE/bin/llvm-ar'
CMAKE_RANLIB = '$LEVBE/bin/llvm-ranlib'
EOF
  B=$W/build/mesa-$T
  log "S1 $T: meson setup ($B)"
  rm -rf "$B"
  $MESON setup "$B" "$SRC" --cross-file "$CROSS" \
    --buildtype=release -Db_ndebug=true -Dcpp_rtti=false -Dstrip=true \
    -Dplatforms=windows -Dgallium-drivers=llvmpipe,softpipe -Dvulkan-drivers= \
    -Dllvm=enabled -Dshared-llvm=disabled -Ddraw-use-llvm=true \
    -Dopengl=true -Dgles1=disabled -Dgles2=disabled -Degl=disabled -Dglx=disabled \
    -Dshared-glapi=enabled -Dgallium-wgl-dll-name=orosi_mesa_wgl \
    -Dzlib=disabled -Dzstd=disabled -Dshader-cache=disabled \
    -Dgallium-d3d12-video=disabled -Dmicrosoft-clc=disabled -Dvideo-codecs= \
    -Dbuild-tests=false -Dtools= -Dlibunwind=disabled -Dlmsensors=disabled -Dvalgrind=disabled \
    "$@" > "$W/logs/mesa-setup-$T.log" 2>&1 || { log "S1 $T: meson setup FAILED"; tail -40 "$W/logs/mesa-setup-$T.log"; cp "$B/meson-logs/meson-log.txt" "$W/logs/mesa-meson-log-$T.txt" 2>/dev/null || true; exit 1; }
  grep -E "LLVM|llvmpipe|softpipe|Gallium drivers|OpenGL|wgl" "$W/logs/mesa-setup-$T.log" | head -12
  log "S1 $T: ninja"
  nice -n 10 ninja -j$J -C "$B" > "$W/logs/mesa-build-$T.log" 2>&1 || { log "S1 $T: build FAILED"; grep -n -E "error:|FAILED" "$W/logs/mesa-build-$T.log" | head -30; exit 1; }
  D=$OUT/mesa-$T; rm -rf "$D"; mkdir -p "$D"
  find "$B" -name 'orosi_mesa_wgl.dll' -o -name 'opengl32.dll' | while read -r f; do cp "$f" "$D/"; done
  ls -l "$D"
  log "S1 $T: imports of orosi_mesa_wgl.dll"
  "$LEVBE/bin/llvm-readobj" --coff-imports "$D/orosi_mesa_wgl.dll" | grep -E "^\s*Name:" | sort | uniq -c | tee "$D/imports.txt"
  "$LEVBE/bin/llvm-readobj" --coff-exports "$D/orosi_mesa_wgl.dll" | grep -c "Name: Drv" | sed 's/^/Drv exports: /'
  sha256sum "$D/orosi_mesa_wgl.dll" | tee "$D/sha256.txt"
  cp "$B/meson-logs/meson-log.txt" "$D/meson-log.txt" 2>/dev/null || true
  log "S1 $T: DONE"
done
