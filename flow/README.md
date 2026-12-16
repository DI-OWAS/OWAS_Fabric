# Fabric flow (9-column fabric)

How the tile and fabric macro views in `Fabric/macro/final_views` were built. Everything runs from the
OWAS_Fabric root with the FABulous submodule's tools.

## Setup

- Tools: `cd FABulous && nix develop "path:$PWD"` (FABulous, LibreLane 3.1.0.dev4, OpenROAD, yosys).
- PDK: ihp-sg13cmos5l from ciel, version `89d42ee6d2fd9b50b86a1aada6fee6673c3e6008`:
  `export FAB_PDK=ihp-sg13cmos5l FAB_PDK_ROOT=<ciel root holding that version>`.
- LibreLane patch (`librelane.patch`), needed for FLUT51PSDM: its flow runs `OpenROAD.RepairDesignPostGPL`, which
  the patch turns into a targeted repair (`owas_repair.tcl`: upsize or buffer only drivers over the slew limit or
  fanout 10, never clock leaves or frame nets). Without it plain `repair_design` runs and the tile changes.
  Inside the dev shell, apply it to a copy of LibreLane outside this checkout (`git apply` inside a git work tree
  skips the paths) and put the copy first on the Python path:

  ```sh
  LL=<directory outside the checkout>/llpatch
  src=$(python3 -c 'import librelane, os; print(os.path.dirname(librelane.__file__))')
  mkdir -p "$LL" && cp -rL "$src" "$LL"/ && chmod -R u+w "$LL"
  git -C "$LL" init -q && git -C "$LL" apply -p1 "$PWD/flow/librelane.patch"
  export PYTHONPATH=$LL${PYTHONPATH:+:$PYTHONPATH}
  python3 -c 'import librelane; print(librelane.__file__)'   # must point into $LL
  ```

  The patch is inert for tiles without a repair step, so the same environment serves all tiles.

## Tiles

```sh
FABulous -p . run "load_fabric; gen_tile <TILE>; gen_macro tile <TILE>"
```

AXIL_S_IO_W, AXI_M_IO_W, EXT_PMOD, NPU_ACCUM_N, NPU_ACCUM_S and NPU_CTRL_CFG keep a fixed pin order: append
`--io-pin-config Tile/<TILE>/<TILE>_io_pin_order.fixed.yaml` to `gen_macro tile`. Without it FABulous generates a
new pin order, and the tile pins differ from the committed views.

Tiles may run in parallel, but start them about 2 minutes apart: `load_fabric` rewrites shared JSON files.
Longest tiles in our build: FLUT51PSDM about 70 min, NPU_ACCUM_N/S 40 to 95 min.

## Fabric

After all tiles passed:

```sh
FABulous -p . run "load_fabric; gen_fabric; gen_macro stitch"
```

About 30 min. Results: `Fabric/macro/final_views`.

## Bitstream

The FLUT tile is `Tile/FLUT51PSDM/`: its tile csv and flow config point into the FLUT library at
`Tile/FLUT51PSDM-LIB/` for the BEL sources, and FABulous writes the generated tile RTL (tile,
switch matrix, ConfigMem) into `Tile/FLUT51PSDM/`. The frame-bit order is
`Tile/FLUT51PSDM/FLUT51PSDM_ConfigMem.csv`. `.FABulous/bitStreamSpec.*` were generated from it (`run_fab`).
Regenerate them after any change to that file.
