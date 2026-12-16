"""Place each supertile's EXTERNAL pins at the subtile that routes them.

FABulous' gen_all_io_pin_config puts all EXTERNAL pins of a supertile BEL in
one group at a single subtile, in BEL declaration order. This script splits
that group: every EXTERNAL pin moves to the subtile whose SJUMP carries its
fabric-side partner (from the supertile switch-matrix list), ordered by the
SJUMP index (BASE_TO_TOP first, then TOP_TO_BASE). Pins without a fabric
partner (FAB_USER_CLK) stay where the generator put them; a fabric pin routed
through several subtiles (NPU_SLICE ACT_RDATA) goes to the first subtile in
name order.

The generator hash key is kept, so FABulous treats the result as a user edit:
it is kept while the fabric is unchanged, and a fabric change raises
StaleIOPinConfigError. Then move the files aside, rerun gen_all_io_pin_config
and this script.

Run from anywhere after gen_all_io_pin_config: python3 Tile/gen_io_pin_ext_order.py
"""

import re
from pathlib import Path

import yaml

TILE_DIR = Path(__file__).resolve().parent
FABRIC_CSV = TILE_DIR.parent / "fabric.csv"
HASH_KEY = "fabulous_generated_sha256"

# EXTERNAL pin name -> fabric-side pin name, first matching rule wins.
PAIR_RULES = [
    (re.compile(r"^(AXI_M_|AXIL_S_)SOC_"), r"\1FAB_"),
    (re.compile(r"^PMOD_IO_OE_O"), "FAB_PMOD_OE"),
    (re.compile(r"^PMOD_IO_"), "FAB_PMOD_"),
    (re.compile(r"^NPU_"), "FAB_"),
]
UNPAIRED = {"FAB_USER_CLK"}
SJUMP_END = re.compile(r"^(?P<sub>.+)_(?P<kind>BASE_TO_TOP|TOP_TO_BASE)(?P<idx>\d+)$")


def fabric_pin(ext_pin: str) -> str:
    """Return the fabric-side partner of an EXTERNAL pin."""
    for pattern, repl in PAIR_RULES:
        if pattern.match(ext_pin):
            return pattern.sub(repl, ext_pin)
    raise ValueError(f"no pairing rule for EXTERNAL pin {ext_pin}")


def supertiles() -> list[Path]:
    """Return the supertile CSVs listed in fabric.csv."""
    paths = []
    for line in FABRIC_CSV.read_text().splitlines():
        fields = line.split(",")
        if fields[0] == "Supertile":
            paths.append((FABRIC_CSV.parent / fields[1]).resolve())
    return paths


def read_supertile(csv: Path) -> tuple[dict[str, str], Path]:
    """Return the subtile -> `X<c>Y<r>` map and the matrix list of a supertile."""
    locations, matrix, row = {}, None, None
    for line in csv.read_text().splitlines():
        fields = [f.strip() for f in line.split("#")[0].split(",")]
        if fields[0] == "SuperTILE":
            row = 0
        elif fields[0] in ("BEL", "EndSuperTILE"):
            row = None
            if fields[0] == "BEL":
                continue
        elif fields[0] == "MATRIX":
            matrix = csv.parent / fields[1]
        elif row is not None and any(fields):
            for col, name in enumerate(fields):
                if name and name != "NULL":
                    locations[name] = f"X{col}Y{row}"
            row += 1
    if matrix is None:
        raise ValueError(f"{csv}: no MATRIX entry")
    return locations, matrix


def read_routes(matrix: Path) -> dict[str, list[tuple[str, int, int]]]:
    """Return fabric pin -> [(subtile, kind order, SJUMP index)] from a supertile list."""
    routes: dict[str, list[tuple[str, int, int]]] = {}
    for line in matrix.read_text().splitlines():
        line = line.split("#")[0].strip()
        if not line:
            continue
        a, b = (x.strip() for x in line.split(","))
        for end, pin in ((a, b), (b, a)):
            if m := SJUMP_END.match(end):
                kind = 0 if m["kind"] == "BASE_TO_TOP" else 1
                routes.setdefault(pin, []).append((m["sub"], kind, int(m["idx"])))
    return routes


def rewrite(csv: Path) -> int:
    """Split the EXTERNAL pin group of one supertile; return the number of pins moved."""
    locations, matrix = read_supertile(csv)
    routes = read_routes(matrix)
    yaml_path = csv.parent / "io_pin_order.yaml"
    config = yaml.safe_load(yaml_path.read_text())
    hash_value = config.pop(HASH_KEY)

    # Collect the EXTERNAL pins (the only entries without a Tile_ prefix) and
    # remove the paired ones; the generator places them all on one side.
    ext_pins, sides = [], set()
    for loc, by_side in config.items():
        for side, groups in by_side.items():
            for group in groups:
                ext = [p for p in group["pins"] if isinstance(p, str) and not p.startswith("Tile_")]
                if not ext:
                    continue
                if len(ext) != len(group["pins"]):
                    raise ValueError(f"{yaml_path}: {loc}.{side} mixes EXTERNAL and routing pins")
                sides.add(side)
                ext_pins += ext
                group["pins"] = [p for p in ext if p in UNPAIRED]
            by_side[side] = [g for g in groups if g["pins"]]
    if len(sides) != 1:
        raise ValueError(f"{yaml_path}: EXTERNAL pins on sides {sorted(sides)}, expected one")
    (side,) = sides

    placed: dict[str, list[tuple[int, int, str]]] = {}
    for pin in ext_pins:
        if pin in UNPAIRED:
            continue
        fab = fabric_pin(pin)
        if fab not in routes:
            raise ValueError(f"{yaml_path}: {pin} -> {fab} is not routed in {matrix.name}")
        sub, kind, idx = min(routes[fab])
        placed.setdefault(locations[sub], []).append((kind, idx, pin))

    for loc in sorted(placed, key=lambda name: list(locations.values()).index(name)):
        config[loc].setdefault(side, []).append(
            {
                "max_distance": None,
                "min_distance": None,
                "pins": [pin for _, _, pin in sorted(placed[loc])],
                "reverse_result": False,
                "sort_mode": "bus_major",
            }
        )

    after = [p for by_side in config.values() for gs in by_side.values() for g in gs for p in g["pins"]]
    after = [p for p in after if isinstance(p, str) and not p.startswith("Tile_")]
    assert sorted(after) == sorted(ext_pins), f"{yaml_path}: EXTERNAL pins lost or duplicated"

    yaml_path.write_text(yaml.dump({HASH_KEY: hash_value}) + yaml.dump(config))
    return len(ext_pins) - sum(p in UNPAIRED for p in ext_pins)


def main() -> None:
    """Rewrite the IO pin config of every supertile in fabric.csv."""
    for csv in supertiles():
        moved = rewrite(csv)
        print(f"{csv.parent.name}: {moved} EXTERNAL pins placed per subtile")


if __name__ == "__main__":
    main()
