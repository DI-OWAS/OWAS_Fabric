# Fabric flow (9-column fabric)

How the tile and fabric macro views in `Fabric/macro/final_views` were built. Everything runs from the
OWAS_Fabric root with the FABulous submodule's tools.

## Setup

- Tools: `cd FABulous && nix develop "path:$PWD"` (FABulous, LibreLane 3.1.0.dev4, OpenROAD, yosys).
- PDK: ihp-sg13cmos5l from ciel, version `89d42ee6d2fd9b50b86a1aada6fee6673c3e6008`:
  `export FAB_PDK=ihp-sg13cmos5l FAB_PDK_ROOT=<ciel root holding that version>`.

## Tiles

```sh
FABulous -p . run "load_fabric; gen_tile <TILE>; gen_macro tile <TILE>"
```

`gen_macro tile` generates the pin order (`Tile/<TILE>/io_pin_order.yaml`) for every tile.

Tiles may run in parallel, but start them about 2 minutes apart: `load_fabric` rewrites shared JSON files.
Longest tiles in our build: NPU_ACCUM_N/S about 2 h 15 min, FLUT51PSDM about 45 min.

## Fabric

After all tiles passed:

```sh
FABulous -p . run "load_fabric; gen_fabric; gen_macro stitch"
```

About 20 min. Results: `Fabric/macro/final_views`.

## Bitstream

The FLUT tile is `Tile/FLUT51PSDM/`: its tile csv and flow config point into the FLUT library at
`Tile/FLUT51PSDM-LIB/` for the BEL sources, and FABulous writes the generated tile RTL (tile,
switch matrix, ConfigMem) into `Tile/FLUT51PSDM/`. The frame-bit order is
`Tile/FLUT51PSDM/FLUT51PSDM_ConfigMem.csv`. `.FABulous/bitStreamSpec.*` were generated from it (`run_fab`).
Regenerate them after any change to that file.
