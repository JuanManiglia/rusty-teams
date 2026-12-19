#!/usr/bin/env bash
# Build the release exe on Windows (Git Bash) and install it for the current user:
# %LOCALAPPDATA%\Programs\rusty-teams\teams.exe plus a Start Menu shortcut.
# Same steps as .github/actions/setup-windows, without a CI runner.
# Usage: scripts/install-local.sh
set -euo pipefail
repoRoot="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repoRoot"

host="$(rustc -vV | sed -n 's/^host: //p')"
manifestPath="$(cargo metadata --format-version 1 --filter-platform "$host" |
  python -c 'import json,sys; print(next(p["manifest_path"] for p in json.load(sys.stdin)["packages"] if p["name"]=="gpui-pre-windows"))')"
sourceDir="$(dirname "$(cygpath -u "$manifestPath")")"
[ -f "$sourceDir/Cargo.toml" ] || { echo "not the gpui-pre-windows crate dir: $sourceDir" >&2; exit 1; }

# A fresh copy gets new mtimes, and Cargo then rebuilds gpui and everything above it.
patchedDir="$repoRoot/target/patched/gpui-pre-windows"
stagingDir="$(mktemp -d)/gpui-pre-windows"
cp -r "$sourceDir" "$stagingDir"
chmod -R u+w "$stagingDir"
for patchFile in scripts/gpui-windows-patches/*.patch; do
  git -C "$stagingDir" apply -p1 "$(cygpath -m "$repoRoot/$patchFile")"
done
if ! diff -rq "$stagingDir" "$patchedDir" >/dev/null 2>&1; then
  rm -rf "$patchedDir"; mkdir -p "$(dirname "$patchedDir")"; cp -rp "$stagingDir" "$patchedDir"
fi
rm -rf "$(dirname "$stagingDir")"

# Background effects ship as an embedded DLL, see tools/onnxruntime-dll.
(cd tools/onnxruntime-dll && RUSTFLAGS="-C target-feature=-crt-static" cargo build --release)
export CALLING_ONNXRUNTIME_DLL="$(cygpath -m "$repoRoot")/tools/onnxruntime-dll/target/release/onnxruntime.dll"

cargo build -p app --release --config "patch.crates-io.gpui-pre-windows.path=\"$(cygpath -m "$patchedDir")\""

installDir="$(cygpath -u "$LOCALAPPDATA")/Programs/rusty-teams"
mkdir -p "$installDir"
cp target/release/teams.exe "$installDir/teams.exe" ||
  { echo "could not replace $installDir/teams.exe: close Rusty Teams and run again" >&2; exit 1; }

powershell.exe -NoProfile -Command '
  $exe = Join-Path $env:LOCALAPPDATA "Programs\rusty-teams\teams.exe"
  $link = Join-Path ([Environment]::GetFolderPath("Programs")) "Rusty Teams.lnk"
  $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($link)
  $shortcut.TargetPath = $exe
  $shortcut.WorkingDirectory = Split-Path $exe
  $shortcut.Save()
'
echo "installed $(cygpath -w "$installDir/teams.exe")"
# The path patch drops the registry source of gpui-pre-windows from the lock file.
git checkout -q -- Cargo.lock
