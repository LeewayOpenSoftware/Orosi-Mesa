#!/bin/bash
# Orosi-Mesa 2B - S0 toolchain, runs INSIDE the orosi-mesa-2b build container (/w = ~/orosi-mesa-2b).
#   s0.sh all | levbe | wrappers | headers | crt | winpthreads | runtimes | llvm | meson | report
# Every stage is idempotent (marker /w/out/.done-<stage>[-<triple>]); logs in /w/logs/.
# Pins: LLVM llvmorg-23.1.7 (LevBE), mingw-w64 v14.0.0 (UCRT), meson 1.12.1. Targets: x86_64-w64-mingw32, i686-w64-mingw32.
set -euo pipefail
W=/w
OUT=$W/out
LEVBE=$OUT/levbe
SYSROOT=$OUT/sysroot
BIN=$OUT/bin
TRIPLES="x86_64-w64-mingw32 i686-w64-mingw32"
J=${J:-6}
NICE="nice -n 10"
mkdir -p "$OUT" "$W/logs" "$W/build"
log() { echo "[$(date -u +%FT%TZ)] $*"; }
done_f() { echo "$OUT/.done-$1"; }
PATH=$BIN:$LEVBE/bin:$PATH; export PATH

stage_levbe() {
  [ -f "$(done_f levbe)" ] && return 0
  log "levbe: extracting LevBE LLVM 23.1.7 host toolchain"
  if [ ! -d "$OUT/levbe-extract/llvm-23.1.7/bin" ]; then
    rm -rf "$OUT/levbe-extract"; mkdir -p "$OUT/levbe-extract"
    tar --zstd -xf "$W/dl/levbe-llvm-23.1.7-linux-x86_64.tar.zst" -C "$OUT/levbe-extract"
  fi
  local c; c=$(find "$OUT/levbe-extract" -maxdepth 3 \( -type f -o -type l \) -path '*/bin/clang' | head -1)
  [ -n "$c" ] || { log "levbe: no bin/clang in tarball"; exit 1; }
  ln -sfn "$(dirname "$(dirname "$c")")" "$LEVBE"
  "$LEVBE/bin/clang" --version | head -1
  ls "$("$LEVBE/bin/clang" -print-resource-dir)/lib/windows/" | head -5
  touch "$(done_f levbe)"
}

stage_wrappers() {
  mkdir -p "$BIN"
  for T in $TRIPLES; do
    cat > "$BIN/$T-clang" <<EOF
#!/bin/bash
exec "$LEVBE/bin/clang" --target=$T --sysroot=$SYSROOT -rtlib=compiler-rt -unwindlib=libunwind -fuse-ld=lld -L$SYSROOT/$T/lib -Qunused-arguments "\$@"
EOF
    cat > "$BIN/$T-clang++" <<EOF
#!/bin/bash
exec "$LEVBE/bin/clang++" --target=$T --sysroot=$SYSROOT -rtlib=compiler-rt -unwindlib=libunwind -stdlib=libc++ -nostdinc++ -isystem $SYSROOT/$T/include/c++/v1 -fuse-ld=lld -L$SYSROOT/$T/lib -Qunused-arguments "\$@"
EOF
    for t in ar ranlib nm strip objcopy readobj dlltool; do
      printf '#!/bin/bash\nexec "%s/bin/llvm-%s" "$@"\n' "$LEVBE" "$t" > "$BIN/$T-$t"
    done
    cat > "$BIN/$T-windres" <<EOF
#!/bin/bash
exec "$LEVBE/bin/llvm-windres" --target=$T -I$SYSROOT/$T/include "\$@"
EOF
    cat > "$BIN/$T-ld" <<EOF
#!/bin/bash
exec "$LEVBE/bin/ld.lld" -m $([ "$T" = x86_64-w64-mingw32 ] && echo i386pep || echo i386pe) "\$@"
EOF
    chmod +x "$BIN/$T-"*
  done
  log "wrappers: $(ls "$BIN" | wc -l) wrappers in $BIN"
}

autoreconf_once() { # dir
  ( cd "$1" && [ -x configure ] || { log "autoreconf $1"; autoreconf -fi >/dev/null 2>&1; } )
}

stage_headers() {
  for T in $TRIPLES; do
    [ -f "$(done_f headers-$T)" ] && continue
    log "headers $T (UCRT, mingw-w64 v14.0.0)"
    autoreconf_once "$W/src/mingw-w64/mingw-w64-headers"
    local B=$W/build/headers-$T; rm -rf "$B"; mkdir -p "$B"
    ( cd "$B" && "$W/src/mingw-w64/mingw-w64-headers/configure" --host=$T --prefix=$SYSROOT/$T \
        --with-default-msvcrt=ucrt --with-default-win32-winnt=0x0A00 --enable-sdk=all --disable-idl \
        && make install >/dev/null ) > "$W/logs/headers-$T.log" 2>&1
    [ -f "$SYSROOT/$T/include/windows.h" ] || { log "headers $T: windows.h missing"; exit 1; }
    touch "$(done_f headers-$T)"
  done
}

stage_builtins() {
  # The LevBE stage-2 archives carry chkstk.S.obj as an ELF object (the ASM step ran without --target):
  # any link that needs __chkstk fails with "ld.lld: unknown file type: chkstk.S.obj". Rebuild the builtins
  # with the target wrappers and replace the archive in OUR extracted copy of the prefix (LevBE's artifact
  # itself is untouched; defect reported to Oscar/Ryan mw6).
  local RD; RD=$("$LEVBE/bin/clang" -print-resource-dir)
  for T in $TRIPLES; do
    [ -f "$(done_f builtins-$T)" ] && continue
    local arch; arch=$([ "$T" = x86_64-w64-mingw32 ] && echo x86_64 || echo i386)
    log "builtins $T (compiler-rt builtins rebuilt with --target; replaces $RD/lib/windows/libclang_rt.builtins-$arch.a)"
    local B=$W/build/builtins-$T; rm -rf "$B"
    ( cmake -S "$W/src/llvm-project/compiler-rt" -B "$B" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$B/install" \
        -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=$([ "$T" = x86_64-w64-mingw32 ] && echo x86_64 || echo i686) \
        -DCMAKE_C_COMPILER=$BIN/$T-clang -DCMAKE_CXX_COMPILER=$BIN/$T-clang++ -DCMAKE_ASM_COMPILER=$BIN/$T-clang \
        -DCMAKE_C_COMPILER_TARGET=$T -DCMAKE_CXX_COMPILER_TARGET=$T -DCMAKE_ASM_COMPILER_TARGET=$T \
        -DCMAKE_AR=$LEVBE/bin/llvm-ar -DCMAKE_RANLIB=$LEVBE/bin/llvm-ranlib \
        -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY -DCMAKE_C_COMPILER_WORKS=ON -DCMAKE_CXX_COMPILER_WORKS=ON \
        -DCOMPILER_RT_DEFAULT_TARGET_ONLY=ON -DCOMPILER_RT_BUILD_BUILTINS=ON -DCOMPILER_RT_BUILD_SANITIZERS=OFF \
        -DCOMPILER_RT_BUILD_XRAY=OFF -DCOMPILER_RT_BUILD_LIBFUZZER=OFF -DCOMPILER_RT_BUILD_MEMPROF=OFF \
        -DCOMPILER_RT_BUILD_PROFILE=OFF -DCOMPILER_RT_BUILD_ORC=OFF -DCOMPILER_RT_BUILD_CTX_PROFILE=OFF \
        -DCOMPILER_RT_BUILD_GWP_ASAN=OFF -DCOMPILER_RT_BUILTINS_ENABLE_PIC=OFF -DLLVM_ENABLE_PER_TARGET_RUNTIME_DIR=OFF \
        && $NICE ninja -j$J -C "$B" && ninja -C "$B" install >/dev/null ) > "$W/logs/builtins-$T.log" 2>&1 || true
    local a; a=$(find "$B/install" -name "libclang_rt.builtins*.a" | head -1)
    [ -n "$a" ] || { log "builtins $T FAILED"; tail -20 "$W/logs/builtins-$T.log"; exit 1; }
    cp "$RD/lib/windows/libclang_rt.builtins-$arch.a" "$W/logs/levbe-original-libclang_rt.builtins-$arch.a" 2>/dev/null || true
    cp "$a" "$RD/lib/windows/libclang_rt.builtins-$arch.a"
    ( cd /tmp && rm -f chkstk.S.obj && "$LEVBE/bin/llvm-ar" x "$RD/lib/windows/libclang_rt.builtins-$arch.a" chkstk.S.obj && file chkstk.S.obj | grep -q COFF ) || { log "builtins $T: chkstk still not COFF"; exit 1; }
    log "builtins $T: $(basename "$a") installed ($("$LEVBE/bin/llvm-ar" t "$a" | wc -l) members, chkstk COFF)"
    touch "$(done_f builtins-$T)"
  done
}

stage_crt() {
  for T in $TRIPLES; do
    [ -f "$(done_f crt-$T)" ] && continue
    log "crt $T (UCRT)"
    autoreconf_once "$W/src/mingw-w64/mingw-w64-crt"
    local B=$W/build/crt-$T; rm -rf "$B"; mkdir -p "$B"
    local libsel; if [ "$T" = x86_64-w64-mingw32 ]; then libsel="--enable-lib64 --disable-lib32"; else libsel="--enable-lib32 --disable-lib64"; fi
    ( cd "$B" && CC=$T-clang AR=$T-ar RANLIB=$T-ranlib DLLTOOL=$T-dlltool AS=$T-clang \
        "$W/src/mingw-w64/mingw-w64-crt/configure" --host=$T --prefix=$SYSROOT/$T \
        --with-default-msvcrt=ucrt $libsel --disable-dependency-tracking \
        && $NICE make -j$J >/dev/null && make install >/dev/null ) > "$W/logs/crt-$T.log" 2>&1 || true
    [ -f "$SYSROOT/$T/lib/libucrt.a" ] || { log "crt $T: libucrt.a missing"; tail -20 "$W/logs/crt-$T.log"; exit 1; }
    touch "$(done_f crt-$T)"
  done
}

stage_winpthreads() {
  for T in $TRIPLES; do
    [ -f "$(done_f winpthreads-$T)" ] && continue
    log "winpthreads $T (static)"
    autoreconf_once "$W/src/mingw-w64/mingw-w64-libraries/winpthreads"
    local B=$W/build/winpthreads-$T; rm -rf "$B"; mkdir -p "$B"
    ( cd "$B" && CC=$T-clang CXX=$T-clang++ AR=$T-ar RANLIB=$T-ranlib DLLTOOL=$T-dlltool \
        "$W/src/mingw-w64/mingw-w64-libraries/winpthreads/configure" --host=$T --prefix=$SYSROOT/$T \
        --enable-static --disable-shared --disable-dependency-tracking \
        && $NICE make -j$J >/dev/null && make install >/dev/null ) > "$W/logs/winpthreads-$T.log" 2>&1 || true
    [ -f "$SYSROOT/$T/lib/libwinpthread.a" ] || { log "winpthreads $T: libwinpthread.a missing"; tail -20 "$W/logs/winpthreads-$T.log"; exit 1; }
    touch "$(done_f winpthreads-$T)"
  done
}

stage_runtimes() {
  for T in $TRIPLES; do
    [ -f "$(done_f runtimes-$T)" ] && continue
    log "runtimes $T (libunwind, libc++abi, libc++; static)"
    local B=$W/build/runtimes-$T; rm -rf "$B"
    ( cmake -S "$W/src/llvm-project/runtimes" -B "$B" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$SYSROOT/$T" \
        -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=$([ "$T" = x86_64-w64-mingw32 ] && echo x86_64 || echo i686) \
        -DCMAKE_C_COMPILER=$BIN/$T-clang -DCMAKE_CXX_COMPILER=$BIN/$T-clang++ \
        -DCMAKE_AR=$LEVBE/bin/llvm-ar -DCMAKE_RANLIB=$LEVBE/bin/llvm-ranlib \
        -DCMAKE_C_COMPILER_WORKS=ON -DCMAKE_CXX_COMPILER_WORKS=ON -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
        -DLLVM_ENABLE_RUNTIMES="libunwind;libcxxabi;libcxx" -DLLVM_DEFAULT_TARGET_TRIPLE=$T \
        -DLIBUNWIND_USE_COMPILER_RT=ON -DLIBUNWIND_ENABLE_SHARED=OFF -DLIBUNWIND_INCLUDE_TESTS=OFF \
        -DLIBCXXABI_USE_COMPILER_RT=ON -DLIBCXXABI_USE_LLVM_UNWINDER=ON -DLIBCXXABI_ENABLE_SHARED=OFF \
        -DLIBCXXABI_ENABLE_STATIC_UNWINDER=ON -DLIBCXXABI_INCLUDE_TESTS=OFF \
        -DLIBCXX_USE_COMPILER_RT=ON -DLIBCXX_ENABLE_SHARED=OFF -DLIBCXX_ENABLE_STATIC_ABI_LIBRARY=ON \
        -DLIBCXX_CXX_ABI=libcxxabi -DLIBCXX_HAS_WIN32_THREAD_API=ON -DLIBCXX_ENABLE_ABI_LINKER_SCRIPT=OFF \
        -DLIBCXX_INCLUDE_TESTS=OFF -DLIBCXX_INCLUDE_BENCHMARKS=OFF -DLIBCXX_INSTALL_MODULES=OFF \
        -DLIBCXX_HARDENING_MODE=none \
        && $NICE ninja -j$J -C "$B" && ninja -C "$B" install >/dev/null ) > "$W/logs/runtimes-$T.log" 2>&1 \
      || { log "runtimes $T FAILED"; tail -30 "$W/logs/runtimes-$T.log"; exit 1; }
    [ -f "$SYSROOT/$T/lib/libc++.a" ] || { log "runtimes $T: libc++.a missing"; exit 1; }
    touch "$(done_f runtimes-$T)"
  done
}

stage_llvm() {
  for T in $TRIPLES; do
    [ -f "$(done_f llvm-$T)" ] && continue
    log "llvm $T (LLVM 23.1.7 libraries for the Windows target, X86 only, static, no tools)"
    local B=$W/build/llvm-$T; rm -rf "$B"
    ( cmake -S "$W/src/llvm-project/llvm" -B "$B" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$OUT/llvm-$T" \
        -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=$([ "$T" = x86_64-w64-mingw32 ] && echo x86_64 || echo i686) \
        -DCMAKE_C_COMPILER=$BIN/$T-clang -DCMAKE_CXX_COMPILER=$BIN/$T-clang++ -DCMAKE_RC_COMPILER=$BIN/$T-windres \
        -DCMAKE_AR=$LEVBE/bin/llvm-ar -DCMAKE_RANLIB=$LEVBE/bin/llvm-ranlib \
        -DCMAKE_C_COMPILER_WORKS=ON -DCMAKE_CXX_COMPILER_WORKS=ON \
        -DLLVM_HOST_TRIPLE=$T -DLLVM_DEFAULT_TARGET_TRIPLE=$T -DLLVM_TARGETS_TO_BUILD=X86 \
        -DLLVM_NATIVE_TOOL_DIR=$LEVBE/bin \
        -DCROSS_TOOLCHAIN_FLAGS_NATIVE="-DCMAKE_C_COMPILER=$LEVBE/bin/clang;-DCMAKE_CXX_COMPILER=$LEVBE/bin/clang++" \
        -DLLVM_ENABLE_PROJECTS="" -DLLVM_BUILD_TOOLS=OFF -DLLVM_BUILD_UTILS=OFF -DLLVM_INSTALL_UTILS=OFF \
        -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_DOCS=OFF \
        -DLLVM_ENABLE_ASSERTIONS=OFF -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF \
        -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_BINDINGS=OFF -DLLVM_ENABLE_THREADS=ON -DLLVM_ENABLE_RTTI=OFF \
        -DLLVM_BUILD_LLVM_DYLIB=OFF -DLLVM_LINK_LLVM_DYLIB=OFF -DLLVM_ENABLE_PIC=OFF -DLLVM_INCLUDE_UTILS=OFF \
        -DLLVM_ENABLE_LIBCXX=ON \
        && $NICE ninja -j$J -C "$B" && ninja -C "$B" install >/dev/null ) > "$W/logs/llvm-$T.log" 2>&1 \
      || { log "llvm $T FAILED"; tail -30 "$W/logs/llvm-$T.log"; exit 1; }
    [ -f "$OUT/llvm-$T/lib/libLLVMCore.a" ] || { log "llvm $T: libLLVMCore.a missing"; exit 1; }
    touch "$(done_f llvm-$T)"
  done
}

stage_meson() {
  [ -f "$(done_f meson)" ] && return 0
  log "meson 1.12.1 (from release tarball, run in place)"
  rm -rf "$OUT/meson-1.12.1"; tar -xzf "$W/dl/meson-1.12.1.tar.gz" -C "$OUT"
  python3 "$OUT/meson-1.12.1/meson.py" --version
  touch "$(done_f meson)"
}

stage_report() {
  log "S0 REPORT"
  "$LEVBE/bin/clang" --version | head -1
  for T in $TRIPLES; do
    echo "== $T"
    ls "$SYSROOT/$T/lib" 2>/dev/null | grep -E '^(libucrt|libmingw32|libwinpthread|libc\+\+|libc\+\+abi|libunwind|libkernel32|libgdi32|libuser32)\.a$' | tr '\n' ' '; echo
    ls "$OUT/llvm-$T/lib" 2>/dev/null | grep -c '^libLLVM.*\.a$' | sed 's/^/libLLVM*.a: /'
    printf '#include <stdio.h>\n#include <windows.h>\nint main(void){printf("hi %%lu\\n",(unsigned long)GetTickCount());return 0;}\n' > /tmp/t.c
    $T-clang /tmp/t.c -o /tmp/t-$T.exe && file /tmp/t-$T.exe | cut -c1-120
    printf '#include <iostream>\n#include <vector>\n#include <thread>\nint main(){std::vector<int> v{1,2};std::thread t([&]{v.push_back(3);});t.join();std::cout<<v.size()<<std::endl;}\n' > /tmp/t.cpp
    $T-clang++ /tmp/t.cpp -o /tmp/tpp-$T.exe && file /tmp/tpp-$T.exe | cut -c1-120
  done
  python3 "$OUT/meson-1.12.1/meson.py" --version
  du -sh "$OUT"/* 2>/dev/null
}

case "${1:-all}" in
  all) stage_levbe; stage_wrappers; stage_headers; stage_builtins; stage_crt; stage_winpthreads; stage_runtimes; stage_llvm; stage_meson; stage_report; log "S0 DONE" ;;
  levbe) stage_levbe ;; wrappers) stage_wrappers ;; headers) stage_headers ;; builtins) stage_builtins ;; crt) stage_crt ;;
  winpthreads) stage_winpthreads ;; runtimes) stage_runtimes ;; llvm) stage_llvm ;; meson) stage_meson ;; report) stage_report ;;
  *) echo "unknown stage $1"; exit 2 ;;
esac
