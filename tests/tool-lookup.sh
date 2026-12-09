#!/bin/bash
set -euo pipefail

scratch=$(mktemp -d /tmp/cloppy-tool-lookup.XXXXXX)
scratch=$(cd "$scratch" && pwd -P)
trap 'rm -rf "$scratch"' EXIT
architecture=$(uname -m)
app="$scratch/LitDoc.app"
ditto "${1:?Usage: bash tests/tool-lookup.sh /path/to/unbundled/LitDoc.app}" "$app"
bin="$app/Contents/MacOS/LitDoc"
helpers="$app/Contents/Resources/Tools/$architecture/bin"
mkdir -p "$helpers"
# A non-executable entry and a directory must not hide a working Homebrew tool.
printf '#!/bin/sh\nexit 1\n' > "$helpers/gs"
touch "$helpers/pngquant"
mkdir "$helpers/oxipng"
chmod +x "$helpers/gs"
codesign --force -s - "$app"

config() {
    "$bin" --print-config --debug-no-drag-monitor --optimized-dir "$scratch/output" \
        --cache-dir "$scratch/cache" --log "$scratch/litdoc.log" "$@"
}

check_path() {
    local tool=$1 expected=$2 result=$3
    if ! grep -Fxq "tool.$tool: $expected" <<< "$result"; then
        printf 'Expected tool.%s: %s\n%s\n' "$tool" "$expected" "$result" >&2
        exit 1
    fi
}

automatic=$(config)
check_path gs "$helpers/gs" "$automatic"
prefixes=(/opt/homebrew/bin /usr/local/bin)
if [[ "$architecture" == x86_64 ]]; then prefixes=(/usr/local/bin /opt/homebrew/bin); fi
for tool in pngquant oxipng; do
    expected="${prefixes[0]}/$tool"
    for prefix in "${prefixes[@]}"; do
        if [[ -f "$prefix/$tool" && -x "$prefix/$tool" ]]; then
            expected="$prefix/$tool"
            break
        fi
    done
    check_path "$tool" "$expected" "$automatic"
done

overridden=$(config --tools-dir "$scratch/override")
for tool in pngquant oxipng gs; do
    check_path "$tool" "$scratch/override/$tool" "$overridden"
done
echo "PASS: bundled tools, Homebrew fallback, and explicit override"
