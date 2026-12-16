#!/usr/bin/env bash
# check_configmem.sh [REV] -- the tracked ConfigMem csvs, ConfigMem.v files and bitstream spec agree.
# Regenerates every tile's ConfigMem.v (gen_all_tile) and the bitstream spec from the tracked csvs with the pinned FABulous
# submodule and requires them byte-identical to the tracked files. Checks the staged index by default, REV when
# given (pre-push). Local tile builds (Tile/<T>/macro/final_views/configmem/remap.json) must record the hashes of
# the checked csv and ConfigMem.v, and a tile with FABULOUS_CONFIGMEM_REMAP on must have that record. Tiles without
# local views are skipped: remote builds are checked at the fabric stitch (FABulous gen_macro stitch).
# Needs nix (the FABulous devshell) and the initialized submodules.
set -euo pipefail

root=$(git rev-parse --show-toplevel)
rev=${1:-}
# on disk under the git dir: the checked tree holds the whole fabric, too large for a RAM /tmp
tmp=$(mktemp -d "$(git rev-parse --absolute-git-dir)/check_configmem.XXXXXX")
trap '[ -n "${KEEP_TMP:-}" ] || rm -rf "$tmp"' EXIT
tree=$tmp/fabric
mkdir -p "$tree"

# tracked file at the checked state: the index or REV
tracked() {
  if [ -z "$rev" ]; then git -C "$root" show ":$1"; else git -C "$root" show "$rev:$1"; fi
}

if [ -z "$rev" ]; then
  git -C "$root" checkout-index -a --prefix="$tree/"
  gitlinks=$(git -C "$root" ls-files -s | awk '$1 == "160000" {print $2, $4}')
else
  git -C "$root" archive "$rev" | tar x -C "$tree"
  gitlinks=$(git -C "$root" ls-tree -r "$rev" | awk '$2 == "commit" {print $3, $4}')
fi

# submodule contents come from the pinned commits, never from a moved or dirty working tree
fabulous=""
while read -r sha path; do
  [ -n "$sha" ] || continue
  git -C "$root/$path" cat-file -e "$sha^{commit}" 2>/dev/null \
    || { echo "submodule $path: pinned commit $sha missing, run git submodule update --init" >&2; exit 1; }
  mkdir -p "$tree/$path"
  git -C "$root/$path" archive "$sha" | tar x -C "$tree/$path"
  if [ "$path" = FABulous ]; then fabulous=$sha; fi
done <<< "$gitlinks"
[ -n "$fabulous" ] || { echo "no FABulous submodule in the checked tree" >&2; exit 1; }
[ "$(git -C "$root/FABulous" rev-parse HEAD)" = "$fabulous" ] && [ -z "$(git -C "$root/FABulous" status --porcelain)" ] \
  || { echo "FABulous submodule is not clean at the pinned $fabulous: its devshell would run other code" >&2; exit 1; }

# every tracked ConfigMem.v is removed first: one FABulous does not write again is a stale leftover
if [ -z "$rev" ]; then
  mapfile -t mems < <(git -C "$root" ls-files 'Tile/*_ConfigMem.v')
else
  mapfile -t mems < <(git -C "$root" ls-tree -r --name-only "$rev" -- Tile | grep '_ConfigMem\.v$')
fi
[ ${#mems[@]} -gt 0 ] || { echo "no tracked ConfigMem files" >&2; exit 1; }
for f in "${mems[@]}"; do rm "$tree/$f"; done

log=$tmp/fabulous.log
(cd "$root/FABulous" && nix --extra-experimental-features "nix-command flakes" develop "$root/FABulous" --command \
  bash -c 'cd "$1" && FABulous -p "$1" run "load_fabric; gen_all_tile; gen_bitStream_spec"' _ "$tree") \
  > "$log" 2>&1 || { tail -20 "$log" >&2; echo "FABulous regeneration failed" >&2; exit 1; }

fail=0
for f in "${mems[@]}" .FABulous/bitStreamSpec.csv .FABulous/bitStreamSpec.bin; do
  if [ ! -f "$tree/$f" ]; then
    echo "FAIL $f is tracked but FABulous does not generate it (stale leftover)"
    fail=1
  elif tracked "$f" | cmp -s - "$tree/$f"; then
    echo "PASS $f regenerates byte-identical"
  elif [ "${f##*.}" != bin ] && tracked "$f" | sed 's/\r$//' | cmp -s - "$tree/$f"; then
    # several tiles' generated files were committed with CRLF line ends; FABulous writes LF
    echo "PASS $f regenerates identical up to CRLF line ends"
  else
    echo "FAIL $f differs from its regeneration (stale or edited by hand: regenerate with load_fabric; gen_all_tile; gen_bitStream_spec)"
    fail=1
  fi
done

# "on" or "off": FABULOUS_CONFIGMEM_REMAP of the checked tile config (Tile/include, then Tile/<T>), at the top level
# or in a pdk::/scl:: section
remap_setting() {
  local inc=$tmp/remap_include.yaml own=$tmp/remap_tile.yaml
  tracked Tile/include/gds_config.yaml > "$inc" 2>/dev/null || : > "$inc"
  tracked "Tile/$1/gds_config.yaml" > "$own" 2>/dev/null || : > "$own"
  (cd "$root/FABulous" && nix --extra-experimental-features "nix-command flakes" develop "$root/FABulous" --command \
    python3 -c '
import sys, yaml
on = False
for path in sys.argv[1:]:
    config = yaml.safe_load(open(path)) or {}
    scopes = [config] + [v for k, v in config.items() if k.startswith(("pdk::", "scl::")) and isinstance(v, dict)]
    for scope in scopes:
        if "FABULOUS_CONFIGMEM_REMAP" in scope:
            on = bool(scope["FABULOUS_CONFIGMEM_REMAP"])
print("on" if on else "off")' "$inc" "$own") 2>> "$log"
}

# local tile builds: their ConfigMem view must hold the checked files
for views in "$root"/Tile/*/macro/final_views; do
  [ -d "$views" ] || continue
  t=$(basename "$(dirname "$(dirname "$views")")")
  record=$views/configmem/remap.json
  if [ ! -f "$record" ]; then
    setting=$(remap_setting "$t") || { tail -5 "$log" >&2; echo "reading the FABULOUS_CONFIGMEM_REMAP setting of Tile/$t failed" >&2; exit 1; }
    if [ "$setting" = on ]; then
      echo "FAIL Tile/$t has local macro views without a ConfigMem record, but FABULOUS_CONFIGMEM_REMAP is on (rebuild the tile)"
      fail=1
    fi
    continue
  fi
  for name in "${t}_ConfigMem.csv" "${t}_ConfigMem.v"; do
    want=$(tracked "Tile/$t/$name" | sha256sum | cut -d' ' -f1)
    got=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["sha256"][sys.argv[2]])' "$record" "$name")
    if [ "$want" = "$got" ]; then
      echo "PASS Tile/$t macro view built from the checked $name"
    else
      echo "FAIL Tile/$t macro view was built from another $name (rebuild the tile or restore the file)"
      fail=1
    fi
  done
done
exit $fail
