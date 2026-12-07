#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
out="$root/dist"
mkdir -p "$out"
stage=$(mktemp -d "${TMPDIR:-/tmp}/chess-release.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Chess Analyser.app"
bin="$app/Contents/MacOS"
resources="$app/Contents/Resources"
mkdir -p "$bin" "$resources/Stockfish"
source_archive="$out/Stockfish-sf_19.tar.gz"
if [[ ! -f "$source_archive" ]]; then
    curl --fail --location --retry 2 --output "$stage/source.tar.gz" https://codeload.github.com/official-stockfish/Stockfish/tar.gz/refs/tags/sf_19
    mv "$stage/source.tar.gz" "$source_archive"
fi
printf '%s  %s\n' 519b653d0d1ffb96531d982ccbe5c6a19425e8388e0e3c2f70f34b424ab32d76 "$source_archive" | shasum -a 256 -c - >&2
engine=$(brew --prefix stockfish)/bin/stockfish
version=$("$engine" compiler)
[[ "$version" == "Stockfish 19 by "* ]] || { echo "Install Stockfish 19 to match the included source." >&2; exit 1; }
lipo "$engine" -verify_arch arm64

opts=(--package-path native --configuration release --arch arm64 --disable-sandbox -Xswiftc -file-prefix-map -Xswiftc "$root=." -Xswiftc -debug-prefix-map -Xswiftc "$root=.")
swift build "${opts[@]}" --product ChessAnalyser
build_dir=$(swift build "${opts[@]}" --show-bin-path)
cp "$build_dir/ChessAnalyser" "$bin/ChessAnalyser"
strip -x "$bin/ChessAnalyser"
cp "$engine" "$bin/stockfish"
cp "$source_archive" "$resources/Stockfish/"
cp "$(brew --prefix stockfish)/Copying.txt" "$(brew --prefix stockfish)/AUTHORS" native/Stockfish-source.md "$resources/Stockfish/"
cp native/Vendor/ChessKit/LICENSE "$resources/ChessKit-LICENSE"
cp LICENSE "$resources/ChessAnalyser-LICENSE"
cp native/Info.plist "$app/Contents/"
codesign --force --sign - --timestamp=none "$bin/stockfish"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --deep "$app"
archive="$out/Chess-Analyser-macOS-arm64.zip"
ditto -c -k --norsrc --keepParent "$app" "$stage/app.zip"
mv "$stage/app.zip" "$archive"
echo "$archive"
