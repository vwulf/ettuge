#!/usr/bin/env bash
# Render the literate pages (Verso) with libtorch available, and print the
# output directory, like `lake query :literateHtml`.
#
# Verso's `verso-literate` re-elaborates each page to record its output, and the
# pages call libtorch while they elaborate. `lean` gets the precompiled
# torchproof and ProofFormer libraries from Lake's module setup, but
# `verso-literate` reads only the setup's imports, so on its first pass every
# libtorch call fails with "Could not find native implementation". This script
# lets Lake render once, then reruns `verso-literate` on each page with those
# libraries preloaded, overwriting its JSON, and renders again. Linux only
# (LD_PRELOAD). Run `../torchproof/scripts/build-shim.sh` first.
set -euo pipefail
cd "$(dirname "$0")/.."

lake build ProofFormerTorchPages >&2
lake query :literateHtml >/dev/null

exe=.lake/packages/verso/.lake/build/bin/verso-literate
eval "$(lake env env | grep -E '^(LEAN_PATH|LD_LIBRARY_PATH|LEAN_SYSROOT)=' | sed 's/^/export /')"
for setup in $(find .lake/build/literate-setup -name '*.json'); do
  rel=${setup#.lake/build/literate-setup/}
  read -r mod preload < <(python3 - "$setup" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
libs = [p["path"] for p in s.get("plugins", []) if "libLake_shared" not in p["path"]] + s.get("dynlibs", [])
print(s["name"], ":".join(libs))
PY
)
  [ -n "$preload" ] || continue
  echo "re-recording $mod with libtorch" >&2
  LD_PRELOAD="$preload" "$exe" "$mod" ".lake/build/literate/$rel" --setup "$setup" >&2
done

lake query :literateHtml | tail -n 1
