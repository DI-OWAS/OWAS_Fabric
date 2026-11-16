# Copyright 2020-2024 Efabless Corporation
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#      http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

#  Parts of this file adapted from:
#
#    * https://github.com/YosysHQ/yosys/blob/master/techlibs/common/synth.cc
#    * https://github.com/YosysHQ/yosys/blob/master/passes/opt/opt.cc
#
#  Copyright (C) 2012  Claire Xenia Wolf <claire@yosyshq.com>
#
#  Permission to use, copy, modify, and/or distribute this software for any
#  purpose with or without fee is hereby granted, provided that the above
#  copyright notice and this permission notice appear in all copies.
#
#  THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
#  WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
#  MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
#  ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
#  WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
#  ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
#  OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.

import os
import json
import shutil
from pathlib import Path

import click
import re

from ys_common import ys, yosys_version_at_least

RECIPE_DIR = Path(__file__).resolve().parent


def library_priority(path: str) -> int:
    """Select a stable merge order from Liberty library names.

    Parameters
    ----------
    path : str
        A resolved or filtered Liberty file.

    Returns
    -------
    int
        Standard cells first, then IO and the custom small-cell library.
    """
    match = re.search(r"library\s*\(\s*\"?([^\s\")]+)", Path(path).read_text())
    if match is None:
        raise ValueError(f"Missing library declaration in {path}")
    for priority, prefix in enumerate(
        (
            "sg13cmos5l_stdcell",
            "sg13cmos5l_io",
            "kip_smallcells_",
        )
    ):
        if match[1].startswith(prefix):
            return priority
    raise ValueError(f"Unsupported synthesis library {match[1]}")


# Options from FABULOUS_SYNTH_RECIPE_OPTIONS (strings); set in synthesize(), defaults keep
# the established recipe: direct_port_drive=false, tie_singleton=false (true: one tie cell per
# polarity; data: like true, but asynchronous set/reset pins keep their own tie cell), mux4_cost=210,
# mux2_cost=100, port_buffer_cells="" (see resize_port_buffers).
RECIPE_OPTIONS: dict = {}


def recipe_option(name: str, default: str) -> str:
    return str(RECIPE_OPTIONS.get(name, default))


def resize_port_buffers(d, rules: str, buffer: list) -> None:
    """Give the `insbuf` buffers that drive selected output ports another cell type.

    `rules` is "GLOB=CELL;GLOB=CELL;..." in priority order: a buffer of the SYNTH_BUFFER_CELL
    type whose output pin drives an output port matching GLOB (yosys wildcard, e.g. `*4BEG*`)
    becomes CELL (same pins). The first matching rule wins, buffers no rule matches keep the
    default cell. Used for the tile wire drivers: each BEG port drives the neighbour tile's END
    net or MID net (about 20-110 fF in the FLUT tile), which the default buf_1 drives slowly.
    """
    cell, _, out = buffer
    top = d.top_module()

    def count() -> int:
        return sum(1 for c in top.cells_.values() if c.type.str() == f"\\{cell}")

    for rule in filter(None, (r.strip() for r in rules.split(";"))):
        pattern, new = (s.strip() for s in rule.split("=", 1))
        before = count()
        d.run_pass("chtype", "-set", new, f"o:{pattern}", f"%ci1:+[{out}]", f"t:{cell}", "%i")
        ys.log(f"resize_port_buffers: {before - count()} {cell} -> {new} (ports {pattern})\n")


def drive_output_ports_directly(d):
    """Let cells drive output port bits directly instead of through `assign port = wire`.

    After flattening, a cell inside a former submodule keeps driving that submodule's
    output wire and the tile port is only an alias of it; `opt_clean` keeps the
    hierarchical name as the net name and `insbuf` then buffers the alias. Here the
    cell output and every reader of the old wire are moved onto the port bit and the
    alias is dropped, so only real port-to-port connections remain for `insbuf`.
    """
    top = d.top_module()
    cells = list(top.cells_.values())

    def key(bit):
        return (bit.wire.name.str(), bit.offset) if bit.wire is not None else None

    drivers = {}
    for cell in cells:
        for pname, sig in cell.connections().items():
            if cell.output(pname):
                for k, bit in enumerate(sig.to_sigbit_vector()):
                    if bit.wire is not None:
                        drivers[key(bit)] = (cell, pname, k)

    moved = {}
    kept = []
    for lhs, rhs in top.connections():
        for lb, rb in zip(lhs.to_sigbit_vector(), rhs.to_sigbit_vector()):
            k = key(rb)
            if (
                lb.wire is not None
                and lb.wire.port_output
                and k in drivers
                and k not in moved
                and not rb.wire.port_input
                and not rb.wire.port_output
            ):
                cell, pname, idx = drivers[k]
                bits = cell.getPort(pname).to_sigbit_vector()
                bits[idx] = lb
                cell.setPort(pname, ys.SigSpec(bits))
                moved[k] = lb
            else:
                kept.append((lb, rb))

    def remap(bits):
        return [moved.get(key(b), b) for b in bits]

    for cell in cells:
        for pname, sig in cell.connections().items():
            if cell.output(pname):
                continue
            bits = sig.to_sigbit_vector()
            new = remap(bits)
            if any(key(a) != key(b) for a, b in zip(bits, new)):
                cell.setPort(pname, ys.SigSpec(new))
    new_conns = []
    for lb, rb in kept:
        if key(lb) in moved:  # alias of a moved wire: readers are remapped already
            continue
        new_conns.append((ys.SigSpec([lb]), ys.SigSpec(remap([rb]))))
    top.new_connections(new_conns)
    ys.log(f"drive_output_ports_directly: {len(moved)} output port bits now driven by their cell\n")
    return len(moved)


def own_ties_for_async_pins(d, hicell: list, locell: list) -> int:
    """Give every constant asynchronous set/reset pin (RESET_B, SET_B) its own tie cell.

    Runs before `hilomap -singleton`, which then shares one tie cell per polarity among the
    remaining constant inputs (switch-matrix mux inputs). A shared, long and weakly driven tie
    net on an asynchronous reset could pick up crosstalk glitches that clear the flip-flops;
    with one tie cell per pin the reset nets stay short, as in the default (non-singleton) map.
    """
    top = d.top_module()
    n = 0
    for cell in list(top.cells_.values()):
        for pname, sig in list(cell.connections().items()):
            if pname.str() not in ("\\RESET_B", "\\SET_B") or cell.output(pname):
                continue
            if sig.size() != 1 or not sig.is_fully_const():
                continue
            tcell, tport = hicell if sig.as_bool() else locell
            wire = top.addWire(ys.IdString(f"\\tie_async_{n}_net"), 1)  # wires and cells share the name space
            tie = top.addCell(ys.IdString(f"\\tie_async_{n}"), ys.IdString(f"\\{tcell}"))
            tie.setPort(ys.IdString(f"\\{tport}"), ys.SigSpec(wire))
            cell.setPort(pname, ys.SigSpec(wire))
            n += 1
    ys.log(f"own_ties_for_async_pins: {n} asynchronous set/reset pins tied by their own tie cell\n")
    return n


def librelane_proc(d: ys.Design, report_dir: str):
    d.run_pass("proc_clean")  # Clean up unused procedures
    d.run_pass("proc_rmdead")  # Remove dead procedures
    d.run_pass("proc_prune")  # Prune unused parts of procedures
    d.run_pass("proc_init")  # Initialize procedures
    d.run_pass("proc_arst")  # Analyze reset signals in procedures
    d.run_pass("proc_rom")  # Map ROMs within procedures
    d.run_pass("proc_mux")  # Optimize multiplexers within procedures
    d.tee(
        "proc_dlatch", o=os.path.join(report_dir, "latch.rpt")
    )  # Report latches after procedure processing
    d.run_pass("proc_dff")  # Analyze flip-flops within procedures
    d.run_pass("proc_memwr")  # Analyze memory writes within procedures
    d.run_pass("proc_clean")  # Clean up after procedure processing
    d.tee("check", o=os.path.join(report_dir, "pre_synth_chk.rpt"))
    d.run_pass("opt_expr")  # Optimize expressions


def librelane_opt(
    d,
    fast=False,
    mux_undef=False,
    mux_bool=False,
    undriven=False,
    fine=False,
    purge=False,
    noclkinv=False,
    keepdc=False,
    share_all=False,
    nodffe=False,
    nosdff=False,
    sat=False,
    opt_share=False,
    noff=False,
):
    expr_args = []
    merge_args = []
    reduce_args = []
    clean_args = []
    dff_args = []
    if purge:
        clean_args.append("-purge")
    if mux_undef:
        expr_args.append("-mux_undef")
    if mux_bool:
        expr_args.append("-mux_bool")
    if undriven:
        expr_args.append("-undriven")
    if fine:
        expr_args.append("-fine")
        reduce_args.append("-fine")
    if noclkinv:
        expr_args.append("-noclkinv")
    if keepdc:
        expr_args.append("-keepdc")
        dff_args.append("-keepdc")
        merge_args.append("-keepdc")
    if nodffe:
        dff_args.append("-nodffe")
    if nosdff:
        dff_args.append("-nosdff")
    if sat:
        dff_args.append("-sat")
    if share_all:
        merge_args.append("-share_all")
    if fast:
        while True:
            d.run_pass("opt_expr", *expr_args)
            d.run_pass("opt_merge", *merge_args)
            d.scratchpad_unset("opt.did_something")
            if not noff:
                d.run_pass("opt_dff", *dff_args)
            if not d.scratchpad_get_bool("opt.did_something"):
                break
            d.run_pass("opt_clean", *clean_args)
            ys.log_header(d, "Rerunning OPT passes (Removed registers in this run.)")
        d.run_pass("opt_clean", *clean_args)
    else:
        d.run_pass("opt_expr", *expr_args)
        d.run_pass("opt_merge", "-nomux", *merge_args)
        while True:
            d.scratchpad_unset("opt.did_something")
            d.run_pass("opt_muxtree")
            d.run_pass("opt_reduce", *reduce_args)
            d.run_pass("opt_merge", *merge_args)
            if opt_share:
                d.run_pass("opt_share")
            if not noff:
                d.run_pass("opt_dff", *dff_args)
            d.run_pass("opt_clean", *clean_args)
            d.run_pass("opt_expr", *expr_args)
            if not d.scratchpad_get_bool("opt.did_something"):
                break
            ys.log_header(d, "Rerunning OPT passes. (Maybe there is more to do…)")

    d.optimize()
    d.sort()
    d.check()


def librelane_synth(
    d,
    top,
    flatten,
    report_dir,
    *,
    booth=False,
    abc_dff=False,
    undriven=True,
    keep_hierarchy_min_cost: int | None,
    keep_hierarchy_instances: list[str],
    keep_hierarchy_modules: list[str],
):

    d.run_pass("hierarchy", "-check", "-top", top, "-nokeep_prints", "-nokeep_asserts")
    librelane_proc(d, report_dir)

    if keep_hierarchy_min_cost:
        d.run_pass("keep_hierarchy", "-min_cost", str(keep_hierarchy_min_cost))

    if keep_hierarchy_instances:
        for keep_hierarchy_instance in keep_hierarchy_instances:
            d.run_pass(
                "setattr", "-set", "keep_hierarchy", "1", keep_hierarchy_instance
            )

    if keep_hierarchy_modules:
        for keep_hierarchy_module in keep_hierarchy_modules:
            d.run_pass(
                "setattr", "-mod", "-set", "keep_hierarchy", "1", keep_hierarchy_module
            )

    if flatten:
        d.run_pass("flatten")  # Flatten the design hierarchy

    d.run_pass("opt_expr")  # Optimize expressions again

    d.run_pass("opt_clean")  # Clean up after optimization

    # Perform various logic optimization passes
    librelane_opt(d, nodffe=True, nosdff=True)
    d.run_pass("fsm")  # Identify and optimize finite state machines
    librelane_opt(d)
    d.run_pass("wreduce")  # Reduce logic using algebraic rewriting
    d.run_pass("peepopt")  # Perform local peephole optimization
    d.run_pass("opt_clean")  # Clean up after optimization
    if booth:
        d.run_pass("booth")
    d.run_pass("alumacc")  # Optimize arithmetic logic unitsb
    d.run_pass("share")  # Share logic across the design
    librelane_opt(d)

    # Memory optimization
    d.run_pass("memory", "-nomap")  # Analyze memories but don't map them yet
    d.run_pass("opt_clean")  # Clean up after memory analysis

    # Perform more aggressive optimization with faster runtime
    librelane_opt(
        d,
        fast=True,
        opt_share=True,  # affects opt_share
        mux_undef=True,  # affects opt_expr
        mux_bool=True,  # affects opt_expr
        undriven=undriven,  # affects opt_expr
        fine=True,  # affects opt_expr, opt_reduce
    )

    # Technology mapping
    d.run_pass("memory_map")  # Map memories to standard cells
    librelane_opt(
        d,
        opt_share=True,  # affects opt_share
        mux_undef=True,  # affects opt_expr
        mux_bool=True,  # affects opt_expr
        undriven=undriven,  # affects opt_expr
        fine=True,  # affects opt_expr, opt_reduce
    )
    d.run_pass("techmap")

    # Couple more fast opt iterations
    librelane_opt(d, fast=True)
    librelane_opt(d, fast=True)

    # Cover primitive trees using the measured MUX4/MUX2 area ratio.
    d.run_pass(
        "muxcover",
        f"-mux4={recipe_option('mux4_cost', '210')}",
        f"-mux2={recipe_option('mux2_cost', '100')}",
        "-nodecode",
    )
    d.run_pass("techmap", "-map", str(RECIPE_DIR / "techmap" / "mux_map.vh"))
    abc_pass = ["abc"]
    if not yosys_version_at_least(0, 68):
        abc_pass.append("-fast")
    if abc_dff:
        abc_pass.append("-dff")
    d.run_pass(*abc_pass)
    d.run_pass("opt", "-fast")  # MORE fast optimization

    # Checks and Stats
    d.run_pass("hierarchy", "-check", "-top", top, "-nokeep_prints", "-nokeep_asserts")
    d.run_pass("check")
    d.run_pass("stat")


@click.command()
@click.option("--output", type=click.Path(exists=False, dir_okay=False), required=True)
@click.option("--config-in", type=click.Path(exists=True), required=True)
@click.option("--extra-in", type=click.Path(exists=True), required=True)
@click.argument("inputs", nargs=-1)
def synthesize(
    output,
    config_in,
    extra_in,
    inputs,
):
    config = json.load(open(config_in))
    RECIPE_OPTIONS.update(config.get("FABULOUS_SYNTH_RECIPE_OPTIONS") or {})
    extra = json.load(open(extra_in))
    if config["PDK"] != "ihp-sg13cmos5l":
        raise ValueError("This tile synthesis recipe requires ihp-sg13cmos5l")
    if config["SYNTH_STRATEGY"] != "AREA 2":
        raise ValueError("This tile synthesis recipe implements SYNTH_STRATEGY=AREA 2")

    includes = config.get("VERILOG_INCLUDE_DIRS") or []
    defines = (config.get("VERILOG_DEFINES") or []) + [
        f"PDK_{config['PDK'].replace('-', '_')}",
        f"SCL_{config['STD_CELL_LIBRARY']}",
        "__librelane__",
        "__pnr__",
    ]

    # LibreLane passes the excluded cells as patterns, apply them as -dont_use.
    lib_dont_use_args = []
    for excluded_cell in extra["excluded_cell_patterns"]:
        lib_dont_use_args.extend(("-dont_use", excluded_cell))

    blackbox_models = extra["blackbox_models"]
    libs = sorted(extra["libs_synth"], key=library_priority)

    d = ys.Design()

    step_dir = os.path.dirname(output)
    report_dir = os.path.join(step_dir, "reports")
    os.makedirs(report_dir, exist_ok=True)

    d.add_blackbox_models(blackbox_models, includes=includes, defines=defines)

    clock_period = config["CLOCK_PERIOD"] * 1000  # ns -> ps

    # ABC only supports these two:
    # https://github.com/YosysHQ/abc/blob/28d955ca97a1c4be3aed4062aec0241a734fac5d/src/map/scl/sclUtil.c#L257
    sdc_path = os.path.join(step_dir, "synthesis.abc.sdc")
    with open(sdc_path, "w") as f:
        print(f"set_driving_cell {config['SYNTH_DRIVING_CELL']}", file=f)
        print(f"set_load {config['OUTPUT_CAP_LOAD']}", file=f)

    ys.log(f"[INFO] Using SDC file '{sdc_path}' for ABC…")

    if len(inputs):
        d.read_verilog_files(
            inputs,
            top=config["DESIGN_NAME"],
            synth_parameters=[],
            includes=includes,
            defines=defines,
            use_slang=False,
            slang_arguments=[],
        )
    elif verilog_files := config.get("VERILOG_FILES"):
        d.read_verilog_files(
            verilog_files,
            top=config["DESIGN_NAME"],
            synth_parameters=config["SYNTH_PARAMETERS"] or [],
            includes=includes,
            defines=defines,
            use_slang=config["USE_SLANG"],
            slang_arguments=config["SLANG_ARGUMENTS"] or [],
        )
    elif vhdl_files := config.get("VHDL_FILES"):
        d.run_pass("plugin", "-i", "ghdl")
        ghdl_arguments = config["GHDL_ARGUMENTS"] or []
        d.run_pass("ghdl", *ghdl_arguments, *vhdl_files, "-e", config["DESIGN_NAME"])
    else:
        ys.log_error(
            "Script called inappropriately: config must include either VERILOG_FILES or VHDL_FILES.",
        )
        exit(1)

    # The models pack keeps the generic clk_buf/clk_leaf_buf models (simulation,
    # FPGA synthesis); for this ASIC synthesis the sg13cmos5l versions in
    # fabric_cells.v replace them.
    if len(inputs) or config.get("VERILOG_FILES"):
        if not len(inputs) and config["USE_SLANG"]:
            ys.log_error("The PDK fabric cells need read_verilog, not slang.")
            exit(1)
        d.run_pass(
            "read_verilog",
            "-defer",
            "-overwrite",
            "-noautowire",
            "-sv",
            *[f"-D{define}" for define in defines],
            str(RECIPE_DIR / "fabric_cells.v"),
        )

    d.run_pass(
        "hierarchy",
        "-check",
        "-top",
        config["DESIGN_NAME"],
        "-nokeep_prints",
        "-nokeep_asserts",
    )
    d.run_pass("rename", "-top", config["DESIGN_NAME"])
    d.run_pass("select", "-module", config["DESIGN_NAME"])
    if config["SYNTH_SHOW"]:
        d.run_pass(
            "show", "-format", "dot", "-prefix", os.path.join(step_dir, "hierarchy")
        )
    if config["SYNTH_NORMALIZE_SINGLE_BIT_VECTORS"]:
        d.run_pass("attrmap", "-remove", "single_bit_vector")
    d.run_pass("select", "-clear")

    lib_arguments = []
    for lib in libs:
        lib_arguments.extend(["-liberty", lib])

    if config["SYNTH_ELABORATE_ONLY"]:
        librelane_proc(d, report_dir)
        if config["SYNTH_HIERARCHY_MODE"] in ["deferred_flatten", "flatten"]:
            d.run_pass("flatten", "-noscopeinfo")
        d.run_pass("setattr", "-set", "keep", "1")
        d.run_pass("splitnets")
        d.run_pass("opt_clean", "-purge")
        d.tee("check", o=os.path.join(report_dir, "chk.rpt"))
        d.tee("stat", "-json", *lib_arguments, o=os.path.join(report_dir, "stat.json"))
        d.tee("stat", *lib_arguments, o=os.path.join(report_dir, "stat.rpt"))

        noattr_flag = []
        if config["SYNTH_WRITE_NOATTR"]:
            noattr_flag.append("-noattr")

        d.run_pass(
            "write_verilog",
            *noattr_flag,
            "-nohex",
            "-nodec",
            "-defparam",
            output,
        )
        d.run_pass("write_json", f"{output}.json")
        exit(0)

    if config["SYNTH_TRISTATE_MAP"] is not None:
        d.run_pass("tribuf")

    adder_type = config["SYNTH_ADDER_TYPE"]
    if adder_type not in ["YOSYS", "FA"]:
        if mapping := config[f"SYNTH_{adder_type}_MAP"]:
            ys.log(f"[INFO] Applying {adder_type} mapping from '{mapping}'…")
            d.run_pass("techmap", "-map", mapping)

    librelane_synth(
        d,
        config["DESIGN_NAME"],
        config["SYNTH_HIERARCHY_MODE"] == "flatten",
        report_dir,
        booth=config["SYNTH_MUL_BOOTH"],
        abc_dff=config["SYNTH_ABC_DFF"],
        undriven=config.get("SYNTH_TIE_UNDEFINED") is not None,
        keep_hierarchy_min_cost=config["SYNTH_KEEP_HIERARCHY_MIN_COST"],
        keep_hierarchy_instances=config["SYNTH_KEEP_HIERARCHY_INSTANCES"],
        keep_hierarchy_modules=config["SYNTH_KEEP_HIERARCHY_MODULES"],
    )

    d.run_pass("delete", "t:$print")
    d.run_pass("delete", "t:$assert")

    if config["SYNTH_SHOW"]:
        d.run_pass(
            "show",
            "-format",
            "dot",
            "-prefix",
            os.path.join(step_dir, "primitive_techmap"),
        )

    d.run_pass("opt")
    d.run_pass("opt_clean", "-purge")

    d.tee(
        "stat", "-json", *lib_arguments, o=os.path.join(report_dir, "pre_techmap.json")
    )
    d.tee("stat", *lib_arguments, o=os.path.join(report_dir, "pre_techmap.rpt"))

    if tristate_mapping := config["SYNTH_TRISTATE_MAP"]:
        ys.log(f"[INFO] Applying tri-state buffer mapping from '{tristate_mapping}'…")
        d.run_pass("techmap", "-map", tristate_mapping)
        d.run_pass("simplemap")
    if fa_mapping := config["SYNTH_FA_MAP"]:
        if adder_type == "FA":
            ys.log(f"[INFO] Applying full-adder mapping from '{fa_mapping}'…")
            d.run_pass("techmap", "-map", fa_mapping)
    if latch_mapping := config["SYNTH_LATCH_MAP"]:
        ys.log(f"[INFO] Applying latch mapping from '{latch_mapping}'…")
        d.run_pass("techmap", "-map", latch_mapping)
        d.run_pass("simplemap")
    if extra_mapping := config["SYNTH_EXTRA_MAPPING_FILE"]:
        ys.log(f"[INFO] Applying extra mappings from '{extra_mapping}'…")
        d.run_pass("techmap", "-map", extra_mapping)

    if config["SYNTH_CLOCKGATE_MIN_WIDTH"] is not None:  # 0 is a valid value and falsey
        cg_min_width = config["SYNTH_CLOCKGATE_MIN_WIDTH"]
        posedge = ()
        negedge = ()
        if posedge_raw := config["SYNTH_CLOCKGATE_POSEDGE_ICG"]:
            cell, ce, clk, gclk = posedge_raw.rsplit("/", maxsplit=4)
            posedge = ("-pos", cell, f"{ce}:{clk}:{gclk}")
        if negedge_raw := config["SYNTH_CLOCKGATE_NEGEDGE_ICG"]:
            cell, ce, clk, gclk = negedge_raw.rsplit("/", maxsplit=4)
            negedge = ("-neg", cell, f"{ce}:{clk}:{gclk}")
        if len(posedge) == 0 and len(negedge) == 0:
            ys.log(
                "[WARNING] A minimum width for clock gating is set; but no ICGs are configured."
            )
        d.run_pass(
            "clockgate",
            "-min_net_size",
            str(cg_min_width),
            *posedge,
            *negedge,
        )

    dfflibmap_args = []
    for lib in libs:
        dfflibmap_args.extend(["-liberty", lib])
    d.run_pass("dfflibmap", *dfflibmap_args, *lib_dont_use_args)

    d.tee("stat", "-json", *lib_arguments, o=os.path.join(report_dir, "post_dff.json"))
    d.tee("stat", *lib_arguments, o=os.path.join(report_dir, "post_dff.rpt"))

    # Optimize generic logic after sequential cells and covered muxes are mapped.
    d.run_pass(
        "abc", "-g", "cmos", "-script", str(RECIPE_DIR / "abc_aggressive.script")
    )
    d.run_pass("opt")

    def run_strategy(d):
        abc_script = str(Path(step_dir) / "AREA_2.abc")
        area_script = (RECIPE_DIR / "abc_area2.script").read_text()
        Path(abc_script).write_text(
            area_script.replace("{DELAY_PS}", f"{clock_period:g}")
        )
        ys.log(f"[INFO] Using tile AREA 2 ABC script '{abc_script}'…")
        d.run_pass(
            "abc",
            "-script",
            abc_script,
            "-D",
            f"{clock_period}",
            "-constr",
            sdc_path,
            "-showtmp",
            *lib_arguments,
            *(["-dff"] if config["SYNTH_ABC_DFF"] else []),
            *lib_dont_use_args,
        )

        if value := config.get("SYNTH_TIE_UNDEFINED"):
            flag = "-zero" if value == "low" else "-one"
            d.run_pass("setundef", flag)

        tie_mode = recipe_option("tie_singleton", "false")
        if tie_mode == "data":
            own_ties_for_async_pins(
                d, config["SYNTH_TIEHI_CELL"].split("/"), config["SYNTH_TIELO_CELL"].split("/")
            )
        d.run_pass(
            "hilomap",
            "-hicell",
            *config["SYNTH_TIEHI_CELL"].split("/"),
            "-locell",
            *config["SYNTH_TIELO_CELL"].split("/"),
            *(["-singleton"] if tie_mode in ("true", "data") else []),
        )

        if config["SYNTH_SPLITNETS"]:
            d.run_pass("splitnets")
            d.run_pass("opt_clean", "-purge")

        if recipe_option("direct_port_drive", "false") == "true":
            drive_output_ports_directly(d)
            d.run_pass("opt_clean", "-purge")
        if config["SYNTH_DIRECT_WIRE_BUFFERING"]:
            d.run_pass("insbuf", "-buf", *config["SYNTH_BUFFER_CELL"].split("/"))
            if rules := recipe_option("port_buffer_cells", ""):
                resize_port_buffers(d, rules, config["SYNTH_BUFFER_CELL"].split("/"))

        d.tee("check", o=os.path.join(report_dir, "chk.rpt"))
        d.tee("stat", "-json", *lib_arguments, o=os.path.join(report_dir, "stat.json"))
        d.tee("stat", *lib_arguments, o=os.path.join(report_dir, "stat.rpt"))

        if config["SYNTH_AUTONAME"]:
            # Generate public names for the various nets, resulting in very long
            # names that include the full hierarchy, which is preferable to the
            # internal names that are simply sequential numbers such as `_000019_`.
            # Renamed net names can be very long, such as:
            #     manual_reset_gf180mcu_fd_sc_mcu7t5v0__dffq_1_Q_D_gf180mcu_ \
            #     fd_sc_mcu7t5v0__nor3_1_ZN_A1_gf180mcu_fd_sc_mcu7t5v0__aoi21_ \
            #     1_A2_A1_gf180mcu_fd_sc_mcu7t5v0__nand3_1_ZN_A3_gf180mcu_fd_ \
            #     sc_mcu7t5v0__and3_1_A3_Z_gf180mcu_fd_sc_mcu7t5v0__buf_1_I_Z
            d.run_pass("autoname")

        noattr_flag = []
        if config["SYNTH_WRITE_NOATTR"]:
            noattr_flag.append("-noattr")

        d.run_pass(
            "write_verilog",
            *noattr_flag,
            "-noexpr",
            "-nohex",
            "-nodec",
            "-defparam",
            output,
        )
        d.run_pass("write_json", f"{output}.json")

    run_strategy(d)

    if config["SYNTH_HIERARCHY_MODE"] == "deferred_flatten":
        # Resynthesize, flattening
        d_flat = ys.Design()
        d_flat.add_blackbox_models(blackbox_models, includes=includes, defines=defines)

        shutil.copy(output, f"{output}.hierarchy.nl.v")
        d_flat.run_pass("read_verilog", "-sv", output)
        d_flat.run_pass(
            "synth",
            "-flatten",
            *(["-booth"] if config["SYNTH_MUL_BOOTH"] else []),
        )
        run_strategy(d_flat)


if __name__ == "__main__":
    synthesize()
