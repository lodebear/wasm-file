#!/usr/bin/env bash
# Build file as a WASI Preview 2 component for the Lodebear sandbox, and compile
# its database of magic numbers with the component.
# See WASI-BUILD.md for the toolchain, the settings and the runtime contract.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
: "${WASI_SDK_PATH:?Set WASI_SDK_PATH to wasi-sdk 35}"
SYSROOT="${WASI_SYSROOT:-$ROOT/../wasi-libc/sysroot-wasip2}"
BUILD_DIR="${FILE_BUILD_DIR:-$ROOT/build-wasip2}"
JOBS="${JOBS:-8}"
WASMTIME="${WASMTIME:-wasmtime}"
# libc functions that wasi/compat.c wraps at link time.
WRAP=(read pread write lseek fstat)
# The linker reserves only 64 KiB. That is too little for rules that start other
# rules, which file allows up to 150 levels deep.
STACK="-Wl,-z,stack-size=1048576"

if [[ ! -d "$SYSROOT" ]]; then
  echo "Sysroot not found at $SYSROOT. Build lodebear/wasi-libc first." >&2
  exit 1
fi
if ! WASMTIME="$(command -v "$WASMTIME")"; then
  echo "wasmtime not found. Set WASMTIME to the wasmtime CLI, which compiles the database." >&2
  exit 1
fi
# The makefile starts the runtime in another directory: use the full path.
WASMTIME="$(realpath "$WASMTIME")"
mkdir -p "$BUILD_DIR/wasi"
BUILD_DIR="$(cd "$BUILD_DIR" && pwd)"

# Generate configure from the checkout.
cd "$ROOT"
[[ -f configure ]] || autoreconf -fi

export CC="$WASI_SDK_PATH/bin/clang --target=wasm32-wasip2 --sysroot=$SYSROOT -ffile-prefix-map=$ROOT=/src/file -ffile-prefix-map=$SYSROOT=/sysroot"
export AR="$WASI_SDK_PATH/bin/llvm-ar" RANLIB="$WASI_SDK_PATH/bin/llvm-ranlib" NM="$WASI_SDK_PATH/bin/llvm-nm"
export CFLAGS="${CFLAGS:--O2}"
export CPPFLAGS="${CPPFLAGS:-} -I$ROOT/wasi/include -D_WASI_EMULATED_SIGNAL"
export LDFLAGS="${LDFLAGS:-} -L$BUILD_DIR/wasi ${WRAP[*]/#/-Wl,--wrap=} $STACK"
export LIBS="-lwasicompat -lwasi-emulated-signal"
export PKG_CONFIG_LIBDIR=/nonexistent PKG_CONFIG_PATH=
# Answers for the configure tests that a cross build cannot run.
export CONFIG_SITE="$ROOT/wasi/config.site"

# A configured directory keeps its compiler and sysroot. Do not mix two.
if [[ -f "$BUILD_DIR/Makefile" ]] && ! grep -Fqx "CC = $CC" "$BUILD_DIR/Makefile"; then
  echo "The compiler or the sysroot changed. Use a fresh FILE_BUILD_DIR." >&2
  exit 1
fi

# Build the compat layer first: the configure link tests use it.
cd "$BUILD_DIR"
$CC $CFLAGS $CPPFLAGS -Wall -Wextra -c "$ROOT/wasi/compat.c" -o wasi/compat.o
rm -f wasi/libwasicompat.a
"$AR" rcs wasi/libwasicompat.a wasi/compat.o

# The prefix sets the name of the default database, /usr/share/misc/magic. The
# component contains the database with this name.
if [[ ! -f Makefile ]]; then
  "$ROOT/configure" --host=wasm32-wasip2 --build="$("$ROOT/config.guess")" --prefix=/usr \
    --enable-static --disable-shared --without-pic --disable-warnings \
    --disable-zlib --disable-bzlib --disable-xzlib --disable-zstdlib --disable-lzlib --disable-lrziplib \
    --disable-libseccomp --disable-landlock
fi

# The makefile does not know libwasicompat.a: always link again. Skip the
# manual, the Python module and the tests.
rm -f src/file
make -j"$JOBS" -C src

# Compile the database with the component, so that both have the same format.
# FILE_COMPILE is the makefile setting for the program that does this.
rm -f magic/magic.mgc
make -C magic FILE_COMPILE="$WASMTIME run --dir . $BUILD_DIR/src/file"

# Link again, now with the database as a part of the component.
$CC $CFLAGS $CPPFLAGS -std=gnu23 -Wall -Wextra --embed-dir=magic -c "$ROOT/wasi/database.c" -o wasi/database.o
rm -f src/file
make -C src LIBS="$BUILD_DIR/wasi/database.o $LIBS"
echo "Built $BUILD_DIR/src/file"
