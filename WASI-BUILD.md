# WASI build

This branch builds file 5.48 as a WebAssembly component for WASI Preview 2
(`wasm32-wasip2`), for the Lodebear sandbox. The component contains the database
of magic numbers. It is upstream file plus a small support layer in `wasi/` and
a few changes in `src/`, each inside `#ifdef __wasi__`.

## Toolchain

Set `WASI_SDK_PATH` to wasi-sdk 35. Check out `lodebear/wasi-libc` alongside
this repository and build its Preview 2 sysroot:

```sh
../wasi-libc/build-wasi-libc.sh
```

The sysroot defaults to `../wasi-libc/sysroot-wasip2`. Export an absolute
`WASI_SYSROOT` to use a different one.

The build links file twice: the first program compiles the database, and the
second one contains it. To run the first program the build needs the wasmtime
CLI: on `PATH`, or named by `WASMTIME`.

A git checkout has no `configure` script. The first build runs `autoreconf`,
which needs autoconf, automake and libtool. Delete `configure` to run this step
again.

## Build

```sh
WASI_SDK_PATH=/path/to/wasi-sdk ./build-file-wasi.sh
```

The result is `build-wasip2/src/file`. Two builds in different directories give
the same bytes. Other settings:

| Variable | Default | Meaning |
| --- | --- | --- |
| `WASI_SYSROOT` | `../wasi-libc/sysroot-wasip2` | Preview 2 sysroot |
| `WASMTIME` | `wasmtime` | wasmtime CLI that compiles the database |
| `FILE_BUILD_DIR` | `build-wasip2` | Out-of-tree build directory |
| `JOBS` | `8` | Parallel make jobs |
| `CFLAGS` | `-O2` | Compiler flags |

The configure step runs once per build directory. Delete the directory after
changing the toolchain, the compiler flags, the configure options or the list
of wrapped functions.

## What is changed

- `wasi/compat.c`: wrappers for libc functions. The build script lists them in
  `WRAP` and gives them to the linker with `--wrap`. `read()`, `pread()` and
  `write()` ask again until a request is complete. The sandbox returns at most
  4 KiB for one request, and upstream file would look only at this first piece
  of each file. `fstat()` reports standard input as a pipe, because WASI gives
  it no type.
- `src/compress.c`, `wasi/compat.c`: an ELF program from a pipe stays in memory.
  Upstream copies it to a temporary file that has no name any more, and the
  sandbox cannot open such a file.
- `src/compress.c`, `src/funcs.c`, `src/file.h`: `-z` and `-Z` report an error
  for a compressed file. Without a change they would have no effect.
- `wasi/database.c`, `src/apprentice.c`: the default database is a part of the
  component. To read it from a file at each start takes more than a second in
  the sandbox.
- `src/apprentice.c`: a fixed order for the rules that upstream leaves to
  `qsort()`. The database is the same, byte for byte, as the one of a native
  build with glibc.
- `src/funcs.c`: file does not read the end of a file again when the whole file
  is in memory already.
- `wasi/config.site`: answers for configure tests. They keep the emulated
  `mmap()` and the device numbers out of the build.

The compression libraries, seccomp and Landlock are switched off.

## Runtime contract

The component imports only standard WASI 0.2 interfaces: `wasi:cli`,
`wasi:io`, `wasi:clocks` and `wasi:filesystem`. It needs a host that supports
`wasi:cli/exit.exit-with-code`: the status is 1 for an error and for the options
that cannot work.

As upstream, file has the status 0 when it cannot open a file, and says so in
the result. Use `-E` to get status 1.

The component has 11 MB, or 0.6 MB when it is compressed with gzip, and starts
in a few milliseconds. `-m FILE` and the variable `MAGIC` select another
database.

file examines up to 7 MiB at the start and at the end of each file, which takes
about 0.9 seconds for each 7 MiB in the sandbox. Use `-P bytes=65536` for many
large files.

Names are printed as UTF-8 text. `LC_ALL=C` prints octal numbers for characters
that are not ASCII.

Not available in this build:

- a look into compressed data with `-z` and `-Z`: a guest cannot start `gzip`
  and its relatives. The result is "cannot start a child process in this
  sandbox" and status 1. Use `gzip -cd FILE | file -`. Without these options
  file describes the compressed file itself;
- facts from the end of a file for standard input. WASI does not tell a file
  from a pipe, so `file - < a.gz` does not print the original size;
- setuid, setgid and sticky bits, and the numbers of devices: the guest cannot
  see them;
- file names that are not valid UTF-8, because WASI passes paths as Unicode
  strings.

## Test

`wasi/test-file-wasi.sh` runs the component under the wasmtime CLI in a
temporary directory. It checks text encodings, common text and binary formats,
MIME types, links, names, large files, standard input, 200 files in one run, own
rules, messages and exit statuses. Then it examines the files of the upstream
test suite in `tests/` and compares each answer with the expected one.

```sh
WASMTIME=/path/to/wasmtime ./wasi/test-file-wasi.sh
```

The wasmtime CLI returns more bytes for one request than the sandbox. After a
change of `wasi/compat.c`, check a file with its first umlaut after 4 KiB, a
large JSON file and an ELF program from a pipe in the sandbox as well.
