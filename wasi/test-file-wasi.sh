#!/usr/bin/env bash
# Smoke test for the WASI file component under the wasmtime CLI.
#
# Runs typical command lines on files in a temporary directory and compares
# the output and the exit status. Then it examines the files of the upstream
# test suite and compares each answer with the expected one.
#
# Environment:
#   FILE_WASM    component to test (default: build-wasip2/src/file)
#   WASMTIME     wasmtime CLI (default: wasmtime on PATH)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FILE_WASM="$(realpath "${FILE_WASM:-$ROOT/build-wasip2/src/file}")"
WASMTIME="${WASMTIME:-wasmtime}"

command -v "$WASMTIME" >/dev/null || { echo "Missing $WASMTIME"; exit 1; }
[[ -f "$FILE_WASM" ]] || { echo "Missing $FILE_WASM; run ./build-file-wasi.sh"; exit 1; }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir "$T/work"
cd "$T/work"

failures=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; failures=$((failures + 1)); }

# The time limit turns a hang into a failed check.
run() { timeout 60 "$WASMTIME" run --dir . "$@"; }
file_wasm() { run "$FILE_WASM" "$@"; }

# same NAME ACTUAL EXPECTED
same() {
  if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1: got '$2', want '$3'"; fi
}

# check NAME STATUS OUTPUT ARGUMENT... : run file and compare status and stdout.
check() {
  local name="$1" want="status $2: $3" status=0 out
  shift 3
  out="$(file_wasm "$@")" || status=$?
  same "$name" "status $status: $out" "$want"
}

# An entry of a ZIP archive without data.
zip_entry() { printf 'PK\3\4\24\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\'"$(printf %03o ${#1})"'\0\0\0%s' "$1"; }

printf 'plain text\n' >plain.txt
printf 'Gr\303\274\303\237e \346\227\245\346\234\254\n' >utf8.txt
printf '\357\273\277with a mark\n' >bom.txt
printf '\377\376h\0i\0\n\0' >utf16.txt
printf 'Gr\374\337e\n' >latin1.txt
printf 'one\r\ntwo\r\n' >crlf.txt
printf '%05000d\n' 1 >long.txt
printf '#!/usr/bin/env python3\nprint(1)\n' >script.py
printf '{"a": [1, 2]}\n' >data.json
printf 'a,b\n1,2\n3,4\n' >data.csv
printf '<?xml version="1.0"?>\n<a/>\n' >doc.xml
printf '<!DOCTYPE html>\n<html></html>\n' >page.html
printf '\211PNG\r\n\032\n\0\0\0\rIHDR\0\0\0\020\0\0\0\010\010\6\0\0\0\0\0\0\0' >image.png
printf 'GIF89a\020\0\010\0\0\0\0;' >image.gif
printf '%%PDF-1.7\n' >doc.pdf
printf 'SQLite format 3\0%084d' 0 >data.sqlite
printf '\0asm\1\0\0\0' >mod.wasm
{ zip_entry '[Content_Types].xml'; zip_entry _rels/.rels; zip_entry word/document.xml; } >letter.docx
# An ELF header and two section headers. The second one is a symbol table.
{
  printf '\177ELF\2\1\1\0\0\0\0\0\0\0\0\0\2\0>\0\1\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0'
  printf '\100\0\0\0\0\0\0\0\0\0\0\0\100\0\070\0\0\0\100\0\2\0\0\0'
  head -c 68 /dev/zero
  printf '\2\0\0\0'
  head -c 56 /dev/zero
} >program
: >empty
mkdir folder
ln -s plain.txt link
ln -s nowhere broken
printf 'content\n' | gzip -n >a.gz
cp plain.txt 'Grüße 日本.txt'

check "text" 0 "plain.txt: ASCII text" plain.txt
check "text encodings" 0 "Unicode text, UTF-8 text
Unicode text, UTF-8 (with BOM) text
Unicode text, UTF-16, little-endian text
ISO-8859 text
ASCII text, with CRLF line terminators
ASCII text, with very long lines (5000)" -b utf8.txt bom.txt utf16.txt latin1.txt crlf.txt long.txt
check "MIME encodings" 0 $'utf-8\nutf-16le\niso-8859-1' -b --mime-encoding utf8.txt utf16.txt latin1.txt
check "text formats" 0 "Python script, ASCII text executable
JSON text data
CSV ASCII text
XML 1.0 document, ASCII text
HTML document, ASCII text" -b script.py data.json data.csv doc.xml page.html
check "binary formats" 0 "PNG image data, 16 x 8, 8-bit/color RGBA, non-interlaced
GIF image data, version 89a, 16 x 8
PDF document, version 1.7
WebAssembly (wasm) binary version 0x1 (MVP module)
Microsoft Word 2007+" -b image.png image.gif doc.pdf mod.wasm letter.docx
check "MIME types" 0 "image/png
application/pdf
application/vnd.sqlite3
application/vnd.openxmlformats-officedocument.wordprocessingml.document" -b --mime-type image.png doc.pdf data.sqlite letter.docx
check "MIME type and encoding" 0 "data.json: application/json; charset=us-ascii" -i data.json
check "empty file and directory" 0 $'empty:  empty\nfolder: directory' empty folder
check "links" 0 $'link:   symbolic link to plain.txt\nbroken: broken symbolic link to nowhere' link broken
check "follow a link" 0 "link: ASCII text" -L link
check "UTF-8 file name" 0 $'Grüße 日本.txt: ASCII text\nempty:          empty' 'Grüße 日本.txt' empty

# Large files. WASI returns only a part of a large file for one request.
{ printf '['; seq -s, 400000; printf ']'; } >large.json
check "3 MB of JSON" 0 application/json -b --mime-type large.json
head -c 3000000 /dev/zero | gzip -n1 >large.gz
size="$(file_wasm -b large.gz)"
same "end of a file" "${size##* }" 3000000

# Standard input and lists of names.
same "standard input" "$(file_wasm -b - <image.gif)" "GIF image data, version 89a, 16 x 8"
elf="ELF 64-bit LSB executable, x86-64, version 1 (SYSV), no program header, not stripped"
check "ELF program" 0 "$elf" -b program
same "ELF program from a pipe" "$(cat program | file_wasm -b -)" "$elf"
same "names from a pipe" "$(printf 'empty\nplain.txt\n' | file_wasm -f -)" $'empty:     empty\nplain.txt: ASCII text'
mkdir many
for i in {1..200}; do echo "$i text" >"many/$i.txt"; done
same "200 files" "$(file_wasm -b many/* | sort | uniq -c | tr -s ' ')" " 200 ASCII text"

# An own database.
printf '0\tstring\tMINE\tMy format\n' >mine
printf 'MINE\n' >own.dat
check "own rules" 0 "own.dat: My format" -m mine own.dat
check "compile own rules" 0 "" -C -m mine
check "own database" 0 "own.dat: My format" -m mine.mgc own.dat
printf '0\tname\tnext\n>0\tstring\tA\tA\n>>&0\tuse\tnext\n0\tstring\tA\tfirst\n>1\tuse\tnext\n' >nested
printf '%0400d' 0 | tr 0 A >deep.dat
nested="$(file_wasm -b -m nested deep.dat 2>&1)" || true
same "rules that start other rules" "${nested##*A }" "name use count (150) exceeded"

# Errors and options that cannot work.
message="cannot open \`missing' (No such file or directory)"
check "missing file" 0 "missing: $message" missing
check "missing file with -E" 1 "missing: ERROR: cannot stat \`missing' (No such file or directory)" -E missing
gzip="cannot start a child process in this sandbox: gzip -cd"
check "compressed file" 0 application/gzip -b --mime-type a.gz
check "look into a compressed file" 1 $'plain.txt: ASCII text\na.gz:      ERROR: '"$gzip" -z plain.txt a.gz
check "show only the content" 1 "ERROR: $gzip" -bZ a.gz
status=0
error="$(run --env MAGIC=missing.mgc "$FILE_WASM" plain.txt 2>&1)" || status=$?
same "missing database" "status $status: $error" "status 1: file: could not find any valid magic files! (No such file or directory)"
same "version and default database" "$(file_wasm --version)" $'file-5.48\nmagic file from /usr/share/misc/magic'

# The files of the upstream test suite, except those with their own rules or
# options.
names=() want=""
for path in "$ROOT"/tests/*.testfile; do
  base="${path%.testfile}"
  if [[ -f "$base.flags" ]] || compgen -G "$base*.magic" >/dev/null; then continue; fi
  names+=("$(basename "$path")")
  want+="$(basename "$path"): $(cat "$base.result")"$'\n'
done
cd "$ROOT/tests"
file_wasm -N "${names[@]}" >"$T/actual" || fail "status of the upstream test files"
if diff <(printf %s "$want") "$T/actual"; then
  pass "${#names[@]} upstream test files"
else
  fail "upstream test files"
fi

if [[ $failures -ne 0 ]]; then
  echo "$failures check(s) failed"
  exit 1
fi
echo "All checks passed"
