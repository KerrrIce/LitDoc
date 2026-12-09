#!/bin/bash
# Test the app from a read-only copy of a release DMG without entering its UI.
set -euo pipefail

if [[ $# -eq 0 ]]; then
    echo "Usage: bash tests/release-smoke.sh LitDoc.dmg [LitDoc.dmg ...]" >&2
    exit 64
fi

scratch=$(mktemp -d /tmp/cloppy-release-smoke.XXXXXX)
mount_point="$scratch/mount"
mounted=false
cleanup() {
    if "$mounted"; then
        hdiutil detach "$mount_point" >/dev/null || return
    fi
    rm -rf "$scratch"
}
trap cleanup EXIT
mkdir "$mount_point"

python3 - "$scratch" <<'PY'
from pathlib import Path
import struct
import sys
import zlib

root = Path(sys.argv[1])
width = height = 600
row = bytes((32, 64, 96)) * 200 + bytes((245, 245, 245)) * 200 + bytes((160, 32, 32)) * 200

def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

header = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
png += chunk(b"pHYs", struct.pack(">IIB", 5669, 5669, 1))
png += chunk(b"IDAT", zlib.compress((b"\0" + row) * height, level=0)) + chunk(b"IEND", b"")
(root / "source.png").write_bytes(png)

def stream(data, fields=b""):
    return b"<< " + fields + f" /Length {len(data)} >>\nstream\n".encode() + data + b"\nendstream"

image = f"/Type /XObject /Subtype /Image /Width {width} /Height {height} /ColorSpace /DeviceRGB /BitsPerComponent 8"
objects = [
    b"<< /Type /Catalog /Pages 2 0 R >>",
    b"<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
    b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 432 432] /Resources << /XObject << /Im0 4 0 R >> >> /Contents 5 0 R >>",
    stream(row * height, image.encode()),
    stream(b"q 432 0 0 432 0 0 cm /Im0 Do Q"),
]
pdf = bytearray(b"%PDF-1.4\n")
offsets = []
for index, obj in enumerate(objects, 1):
    offsets.append(len(pdf))
    pdf += f"{index} 0 obj\n".encode() + obj + b"\nendobj\n"
xref = len(pdf)
pdf += b"xref\n0 6\n0000000000 65535 f \n"
pdf += b"".join(f"{offset:010d} 00000 n \n".encode() for offset in offsets)
pdf += f"trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
(root / "source.pdf").write_bytes(pdf)
PY

for dmg in "$@"; do
    echo "Testing ${dmg##*/} on $(uname -m)"
    hdiutil verify "$dmg" >/dev/null
    hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount_point" "$dmg" >/dev/null
    mounted=true
    app="$mount_point/LitDoc.app"
    bin="$app/Contents/MacOS/LitDoc"
    codesign --verify --deep --strict "$app"
    lipo "$bin" -verify_arch "$(uname -m)"

    run=$(mktemp -d "$scratch/run.XXXXXX")
    mkdir "$run/output"
    cp "$scratch"/source.{png,pdf} "$run/"
    args=(--debug-no-drag-monitor --cache-dir "$run/cache" --log "$run/litdoc.log"
          --optimized-dir "$run/output" --pdf-dir "$run/output" --settings-file "$run/settings.json")
    if [[ -n "${LITDOC_TEST_TOOLS_DIR:-}" ]]; then
        args+=(--tools-dir "$LITDOC_TEST_TOOLS_DIR")
    fi
    if [[ "${LITDOC_TEST_REQUIRE_BUNDLED:-0}" == 1 ]]; then
        config=$("$bin" "${args[@]}" --print-config)
        bundled="$app/Contents/Resources/Tools/$(uname -m)/bin"
        for tool in pngquant oxipng gs; do
            selected=$(sed -n "s/^tool\.$tool: //p" <<< "$config")
            if [[ ! "$selected" -ef "$bundled/$tool" || -L "$bundled/$tool" ]]; then
                printf 'Expected a bundled %s, got %s\n' "$tool" "${selected:-no reported path}" >&2
                exit 1
            fi
            printf 'Using bundled %s\n' "$tool"
        done
    fi
    XDG_CACHE_HOME="$run/cache" "$bin" "${args[@]}" --optimise-copy "$run/source.png"
    pdf_result=$(XDG_CACHE_HOME="$run/cache" "$bin" "${args[@]}" --compress-pdf "$run/source.pdf")
    echo "$pdf_result"
    [[ "$pdf_result" == "$run/output/source.pdf "* && "$pdf_result" == *" check=ok" ]]
    for ext in png pdf; do
        cmp "$scratch/source.$ext" "$run/source.$ext"
        before=$(stat -f %z "$run/source.$ext")
        after=$(stat -f %z "$run/output/source.$ext")
        [[ "$after" -gt 0 && "$after" -lt "$before" ]]
        echo "$ext: $before -> $after bytes"
    done
    python3 - "$run/output/source.png" <<'PY'
from pathlib import Path
import struct
import sys

png = Path(sys.argv[1]).read_bytes()
offset = 8
while offset < len(png):
    size, kind = struct.unpack_from(">I4s", png, offset)
    if kind == b"pHYs":
        assert struct.unpack_from(">IIB", png, offset + 8) == (5669, 5669, 1)
        print("PNG resolution preserved")
        break
    offset += size + 12
else:
    raise SystemExit("PNG resolution metadata is missing")
PY
    if grep -Fq 'drag monitor started (pasteboard=drag)' "$run/litdoc.log"; then
        echo "A test instance started a live drag monitor" >&2
        exit 1
    fi
    hdiutil detach "$mount_point" >/dev/null
    mounted=false
done
