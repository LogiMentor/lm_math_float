#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Logimentor

"""Run local FPGA builds and collect timing/utilization summaries."""

from __future__ import annotations

import argparse
import csv
import os
import platform
import re
import shutil
import sys
from dataclasses import dataclass, field
from pathlib import Path

sys.dont_write_bytecode = True  # keep scripts/ free of __pycache__
sys.path.insert(0, str(Path(__file__).resolve().parent))
from tool_process import exit_on_termination, log_tail, run_tool, timeout_seconds  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]

# ---------------------------------------------------------------------------
# Local environment configuration
# ---------------------------------------------------------------------------
# Edit this block for the workstation that runs the local vendor builds.
# Values can also be overridden through the matching LM_SYNTH_* environment
# variables or command-line options.

HOST_PLATFORM = "auto"  # auto, windows, linux
CLOCK_PERIOD_NS = 10.0
OUTPUT_ROOT = Path("build") / "synth"
DEFAULT_TOOLS = ("vivado", "quartus", "diamond", "libero")
# Limit in seconds for one tool run (one module on one tool); 0 for no limit.
TOOL_TIMEOUT_S = os.environ.get("LM_SYNTH_TIMEOUT", "3600")

TOOL_INSTALL_DIRS = {
    "vivado": os.environ.get("LM_SYNTH_VIVADO_DIR", ""),
    "quartus": os.environ.get("LM_SYNTH_QUARTUS_DIR", ""),
    "diamond": os.environ.get("LM_SYNTH_DIAMOND_DIR", ""),
    "libero": os.environ.get("LM_SYNTH_LIBERO_DIR", ""),
}

# An empty name selects the default for the host (see TOOL_BASENAMES).
TOOL_EXECUTABLES = {
    "vivado": os.environ.get("LM_SYNTH_VIVADO_EXE", "vivado"),
    "quartus": os.environ.get("LM_SYNTH_QUARTUS_SH", "quartus_sh"),
    "diamond": os.environ.get("LM_SYNTH_DIAMONDC", ""),
    "libero": os.environ.get("LM_SYNTH_LIBERO_EXE", "libero"),
}

VIVADO_PART = os.environ.get("LM_SYNTH_VIVADO_PART", "xc7a35tcsg324-1")

QUARTUS_FAMILY = os.environ.get("LM_SYNTH_QUARTUS_FAMILY", "Cyclone V")
QUARTUS_DEVICE = os.environ.get("LM_SYNTH_QUARTUS_DEVICE", "5CSEMA5F31C6")

DIAMOND_DEVICE = os.environ.get("LM_SYNTH_DIAMOND_DEVICE", "LFE5U-25F-6BG381C")
DIAMOND_SYNTH = os.environ.get("LM_SYNTH_DIAMOND_SYNTH", "synplify")

LIBERO_FAMILY = os.environ.get("LM_SYNTH_LIBERO_FAMILY", "PolarFire")
LIBERO_DIE = os.environ.get("LM_SYNTH_LIBERO_DIE", "MPF100T")
LIBERO_PACKAGE = os.environ.get("LM_SYNTH_LIBERO_PACKAGE", "FCG484")
LIBERO_SPEED = os.environ.get("LM_SYNTH_LIBERO_SPEED", "-1")

# ---------------------------------------------------------------------------

LIB_NAME = "lm_math_float_lib"

SRC_FILES = [
    "src/lm_math_float_internal_pkg.vhd",
    "src/lm_math_float_pkg.vhd",
    "src/lm_math_fi_mult.vhd",
    "src/lm_math_int_div.vhd",
    "src/lm_math_fpu_rounding.vhd",
    "src/lm_math_fpu_sum.vhd",
    "src/lm_math_fpu_prod.vhd",
    "src/lm_math_fpu_div.vhd",
    "src/lm_math_fpu_div2.vhd",
    "src/lm_math_fpu_sqrt.vhd",
    "src/lm_math_fix_to_fpu.vhd",
    "src/lm_math_fpu_to_fix.vhd",
    "src/lm_math_fpu_to_fpu.vhd",
    "src/lm_math_fpu_mult_cmplx.vhd",
]

SYNTH_TOPS = [
    "lm_math_fi_mult",
    "lm_math_int_div",
    "lm_math_fpu_rounding",
    "lm_math_fpu_sum",
    "lm_math_fpu_prod",
    "lm_math_fpu_div",
    "lm_math_fpu_div2",
    "lm_math_fpu_sqrt",
    "lm_math_fix_to_fpu",
    "lm_math_fpu_to_fix",
    "lm_math_fpu_to_fpu",
    "lm_math_fpu_mult_cmplx",
]

# Generics the script supplies for a module when --generic does not: a
# generic without a default (g_round_mode has none since 2.0.0) needs a
# value for the module to elaborate as a top level. VHDL integer literals,
# checked against each entity before any tool starts; test_tool_scripts.py
# checks the values against the constants of lm_math_float_pkg. --generic
# replaces an entry for the selected modules. 108 is C_LM_FLOAT_ROUND_AWAY,
# which gives the 1.x results, so campaigns stay comparable with 1.1.0;
# each core switches its entry to C_LM_FLOAT_ROUND_EVEN (101) in the change
# that makes it support that mode.
SYNTH_DEFAULT_GENERICS: dict[str, dict[str, str]] = {
    "lm_math_fpu_rounding": {"g_round_mode": "108"},
    "lm_math_fpu_sum": {"g_round_mode": "108"},
    "lm_math_fpu_prod": {"g_round_mode": "108"},
    "lm_math_fpu_div": {"g_round_mode": "108"},
    "lm_math_fpu_div2": {"g_round_mode": "108"},
    "lm_math_fpu_mult_cmplx": {"g_round_mode": "108"},
}

# Utilization per vendor: the report to read (globs relative to the tool's
# work directory; the first file found is the only one used, so a row never
# mixes two stages) and the patterns per summary column, whose numbers are
# added up. Report stage: Vivado post-synthesis (report_utilization right
# after synth_design), Quartus post-fit (<top>.fit.summary), Diamond post-map
# (MAP report), Libero post-compile (the netlist mapped to the device, before
# placement; the layout log does not list Math and RAM blocks).
UTIL_REPORTS: dict[str, tuple[tuple[str, ...], dict[str, tuple[str, ...]]]] = {
    "vivado": (
        ("utilization.rpt",),
        {
            "lut": (r"^\|\s*Slice LUTs\*?\s*\|\s*([0-9][0-9,]*)",),
            "reg": (r"^\|\s*Slice Registers\s*\|\s*([0-9][0-9,]*)",),
            "dsp": (r"^\|\s*DSPs\s*\|\s*([0-9][0-9,]*)",),
            "ram": (r"^\|\s*Block RAM Tile\s*\|\s*([0-9][0-9.,]*)",),
        },
    ),
    "quartus": (
        ("*.fit.summary", "output_files/*.fit.summary"),
        {
            "lut": (r"^\s*Logic utilization \(in ALMs\)\s*:\s*([0-9][0-9,]*)",),
            "reg": (r"^\s*Total registers\s*:\s*([0-9][0-9,]*)",),
            "dsp": (r"^\s*Total DSP Blocks\s*:\s*([0-9][0-9,]*)",),
            "ram": (r"^\s*Total block memory bits\s*:\s*([0-9][0-9,]*)",),
        },
    ),
    "diamond": (
        ("**/*.mrp",),
        {
            "lut": (r"^\s*Number of LUT4s\s*:\s*([0-9][0-9,]*)",),
            "reg": (r"^\s*Number of registers\s*:\s*([0-9][0-9,]*)",),
            "dsp": (r"^\s*MULT18X18D\s+([0-9][0-9,]*)",),
            "ram": (r"^\s*Number of block RAMs\s*:\s*([0-9][0-9,]*)",),
        },
    ),
    "libero": (
        ("**/*_compile_netlist_resources.rpt",),
        {
            "lut": (r"^\|\s*4LUT\s*\|\s*([0-9][0-9,]*)",),
            "reg": (r"^\|\s*DFF\s*\|\s*([0-9][0-9,]*)",),
            "dsp": (r"^\|\s*Math\s*\|\s*([0-9][0-9,]*)",),
            "ram": (
                r"^\|\s*LSRAM\s*\|\s*([0-9][0-9,]*)",
                r"^\|\s*uSRAM\s*\|\s*([0-9][0-9,]*)",
            ),
        },
    ),
}

# Timing per vendor: the one report that Fmax and WNS are read from, by the
# function in TIMING_PARSERS. Globs relative to the tool's work directory;
# {top} is the module. Logs and other reports are never searched.
TIMING_REPORTS = {
    "vivado": ("timing.rpt",),
    "quartus": ("{top}.sta.rpt",),
    "diamond": ("**/*.twr",),
    "libero": ("**/*_max_timing_multi_corner.xml",),
}

# Log that the tool itself writes in its work directory. The other tools
# report everything on stdout. The captured stdout goes to <tool>_stdout.log,
# a name no tool uses: sharing a file with the tool corrupts both.
TOOL_LOGS = {
    "vivado": "vivado.log",
}

# Unit of the lut column per vendor.
LUT_UNITS = {
    "vivado": "LUT6",
    "quartus": "ALM",
    "diamond": "LUT4",
    "libero": "4LUT",
}

WINDOWS_LAUNCHER_SUFFIXES = (".bat", ".exe", ".cmd")

TOOL_SUBDIRS = {
    "vivado": ("", "bin"),
    "quartus": ("", "bin", "bin64", "quartus/bin", "quartus/bin64"),
    "diamond": ("", "bin", "bin/nt", "bin/nt64", "bin/lin64", "ispfpga/bin/nt", "ispfpga/bin/nt64"),
    "libero": ("", "bin", "Designer/bin", "Libero/bin"),
}

TOOL_BASENAMES = {
    "vivado": "vivado",
    "quartus": "quartus_sh",
    "diamond": "diamondc",
    "libero": "libero",
}

# Names that differ on Windows: Diamond's Tcl console is pnmainc.exe there
# (bin/nt64/pnmainc.exe) and the diamondc script on Linux.
WINDOWS_TOOL_BASENAMES = {
    "diamond": "pnmainc",
}

# Lines of a failed run's log printed at the end of the script.
LOG_TAIL_LINES = 20


@dataclass
class SynthResult:
    tool: str
    top: str
    status: str
    report_dir: Path
    log_file: Path  # log to read when the row failed
    fmax_mhz: float | None = None
    wns_ns: float | None = None
    utilization: dict[str, str] = field(default_factory=dict)
    generics: str = ""


@dataclass(frozen=True)
class Generic:
    """A --generic override: name, canonical VHDL literal and its kind."""

    name: str
    literal: str
    kind: str  # "integer", "std_logic" or "boolean"


class ToolPathError(Exception):
    """A tool path that cannot be started on this host."""


def host_is_windows() -> bool:
    if HOST_PLATFORM.lower() == "windows":
        return True
    if HOST_PLATFORM.lower() == "linux":
        return False
    return platform.system().lower().startswith("win")


def abs_path(path: Path | str) -> Path:
    path = Path(path)
    if not path.is_absolute():
        path = ROOT / path
    return path.resolve()


def tool_work_dir(output_root: Path, tool: str, top: str) -> Path:
    return output_root / tool / top


def path_is_relative_to(path: Path, parent: Path) -> bool:
    try:
        path.relative_to(parent)
    except ValueError:
        return False
    return True


def tool_basename(tool: str) -> str:
    if host_is_windows():
        return WINDOWS_TOOL_BASENAMES.get(tool, TOOL_BASENAMES[tool])
    return TOOL_BASENAMES[tool]


def executable_names(tool: str, executable: str) -> list[str]:
    roots: list[str] = []
    if executable:
        roots.append(Path(executable).name)
    roots.append(tool_basename(tool))

    names: list[str] = []
    for root in roots:
        candidates = [root]
        if host_is_windows() and not root.lower().endswith(WINDOWS_LAUNCHER_SUFFIXES):
            # Windows cannot start an extensionless launcher (for example
            # Vivado's bin/vivado shell script): only try .bat, .exe, .cmd.
            candidates = [root + suffix for suffix in WINDOWS_LAUNCHER_SUFFIXES]
        for name in candidates:
            if name not in names:
                names.append(name)
    return names


def startable(path: Path | str) -> bool:
    return not host_is_windows() or str(path).lower().endswith(WINDOWS_LAUNCHER_SUFFIXES)


def resolve_tool(tool: str, executable: str, install_dir: str) -> str | None:
    exe_path = Path(executable)
    if executable and (exe_path.is_absolute() or exe_path.parent != Path(".")):
        candidate = abs_path(exe_path)
        if candidate.exists() and startable(candidate):
            return str(candidate)
        if host_is_windows():
            suffixes = (".exe", ".bat", ".cmd")
            for suffix in suffixes:
                sibling = candidate.with_name(candidate.name + suffix)
                if sibling.exists():
                    return str(sibling)
            raise ToolPathError(
                f"{tool}: {candidate} does not exist or cannot be started on Windows, and "
                f"there is no launcher next to it with {', '.join(suffixes)} added to the name"
            )

    if install_dir:
        root = abs_path(install_dir)
        for subdir in TOOL_SUBDIRS[tool]:
            search_dir = root / subdir if subdir else root
            for name in executable_names(tool, executable):
                candidate = search_dir / name
                if candidate.exists():
                    return str(candidate)
        return None

    if executable:
        found = shutil.which(executable)
        if found and startable(found):
            return found
    for name in executable_names(tool, ""):
        found = shutil.which(name)
        if found and startable(found):
            return found
    return None


def resolve_tool_or_none(tool: str, executable: str, install_dir: str) -> str | None:
    """resolve_tool for --list-tools: reports a ToolPathError instead of raising."""
    try:
        return resolve_tool(tool, executable, install_dir)
    except ToolPathError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return None


# ---------------------------------------------------------------------------
# --generic: VHDL literals, checked against the entity, translated per vendor
# ---------------------------------------------------------------------------

INTEGER_TYPES = ("integer", "natural", "positive")


def strip_vhdl_comments(text: str) -> str:
    return re.sub(r"--[^\n]*", "", text)


def entity_generics(top: str) -> dict[str, str]:
    """Generic names (lower case) and declared types of entity `top` in src/<top>.vhd."""
    return {name: gtype for name, (gtype, _) in entity_generic_declarations(top).items()}


def generics_without_default(top: str) -> list[str]:
    """Generic names (lower case) of entity `top` that have no default value."""
    return [name for name, (_, has_default) in entity_generic_declarations(top).items() if not has_default]


def entity_generic_declarations(top: str) -> dict[str, tuple[str, bool]]:
    """Generic names (lower case) of entity `top`: declared type and whether it has a default."""
    source = strip_vhdl_comments((ROOT / "src" / f"{top}.vhd").read_text(encoding="utf-8"))
    match = re.search(rf"\bentity\s+{re.escape(top)}\s+is\b(.*?)\bend\b", source, re.IGNORECASE | re.DOTALL)
    if not match:
        raise ValueError(f"entity {top} not found in src/{top}.vhd")
    header = match.group(1)
    clause = re.search(r"\bgeneric\s*\(", header, re.IGNORECASE)
    if not clause:
        return {}
    depth, index = 1, clause.end()
    while depth and index < len(header):
        depth += {"(": 1, ")": -1}.get(header[index], 0)
        index += 1
    body = header[clause.end() : index - 1]
    generics: dict[str, tuple[str, bool]] = {}
    for item in body.split(";"):
        if ":" not in item:
            continue
        names, declaration = item.split(":", 1)
        gtype = declaration.split(":=", 1)[0].strip().lower()
        has_default = ":=" in declaration
        for name in names.split(","):
            if name.strip():
                generics[name.strip().lower()] = (" ".join(gtype.split()), has_default)
    return generics


def parse_generic_literal(name: str, literal: str) -> Generic:
    text = literal.strip()
    if re.fullmatch(r"[+-]?[0-9]+", text):
        return Generic(name, str(int(text)), "integer")
    if re.fullmatch(r"'[01]'", text):
        return Generic(name, text, "std_logic")
    if text.lower() in ("true", "false"):
        return Generic(name, text.lower(), "boolean")
    raise ValueError(
        f"--generic {name}={literal}: unsupported literal; use an integer (8), "
        "a std_logic character ('0' or '1') or a boolean (true or false)"
    )


def check_generic_type(top: str, generic: Generic, gtype: str) -> None:
    base = gtype.split()[0] if gtype else ""
    where = f"--generic {generic.name}={generic.literal}: {top}.{generic.name} is {gtype}"
    if base in INTEGER_TYPES:
        if generic.kind != "integer":
            raise ValueError(f"{where}; give an integer literal")
        value = int(generic.literal)
        if base == "natural" and value < 0 or base == "positive" and value < 1:
            raise ValueError(f"{where}; {value} is out of range")
        bounds = re.search(r"\brange\s+([+-]?[0-9]+)\s+to\s+([+-]?[0-9]+)", gtype)
        if bounds and not int(bounds.group(1)) <= value <= int(bounds.group(2)):
            raise ValueError(f"{where}; {value} is out of range")
    elif base == "std_logic":
        if generic.kind != "std_logic":
            raise ValueError(f"{where}; give '0' or '1'")
    elif base == "boolean":
        if generic.kind != "boolean":
            raise ValueError(f"{where}; give true or false")
    else:
        raise ValueError(f"{where}; --generic supports integer, natural, positive, std_logic and boolean only")


def parse_generics(values: list[str], modules: list[str]) -> list[Generic]:
    """Parse --generic NAME=VALUE options and check them against every selected module."""
    generics: list[Generic] = []
    seen: set[str] = set()
    for value in values:
        if "=" not in value:
            raise ValueError(f"--generic {value}: expected NAME=VALUE")
        name, literal = value.split("=", 1)
        name = name.strip().lower()
        if not re.fullmatch(r"[a-z][a-z0-9_]*", name):
            raise ValueError(f"--generic {value}: invalid generic name")
        if name in seen:
            raise ValueError(f"--generic {name} is given more than once")
        seen.add(name)
        generics.append(parse_generic_literal(name, literal))
    for top in modules:
        declared = entity_generics(top)
        for generic in generics:
            if generic.name not in declared:
                raise ValueError(f"--generic {generic.name}: {top} has no generic named {generic.name}")
            check_generic_type(top, generic, declared[generic.name])
    return generics


def module_generics(overrides: list[Generic], modules: list[str]) -> dict[str, list[Generic]]:
    """The generics each module is built with: its SYNTH_DEFAULT_GENERICS entries, replaced
    by --generic where both name a generic, plus the other --generic options.

    Raises ValueError when a table entry does not fit the entity or when a generic without a
    default gets no value, so that the run stops before any tool starts.
    """
    result: dict[str, list[Generic]] = {}
    for top in modules:
        declared = entity_generics(top)
        chosen: dict[str, Generic] = {}
        for name, literal in SYNTH_DEFAULT_GENERICS.get(top, {}).items():
            if name not in declared:
                raise ValueError(f"SYNTH_DEFAULT_GENERICS: {top} has no generic named {name}")
            generic = parse_generic_literal(name, literal)
            check_generic_type(top, generic, declared[name])
            chosen[name] = generic
        for generic in overrides:
            chosen[generic.name] = generic
        missing = [name for name in generics_without_default(top) if name not in chosen]
        if missing:
            raise ValueError(
                f"{top}: generic {', '.join(missing)} has no default and no value; give it with "
                f"--generic {missing[0]}=VALUE or add it to SYNTH_DEFAULT_GENERICS"
            )
        result[top] = list(chosen.values())
    return result


def generics_text(generics: list[Generic]) -> str:
    return ";".join(f"{generic.name}={generic.literal}" for generic in generics)


def vivado_generic_value(generic: Generic) -> str:
    # Vivado takes Verilog-style literals: 1'b0 / 1'b1 for std_logic and boolean.
    if generic.kind == "std_logic":
        return "1'b" + generic.literal[1]
    if generic.kind == "boolean":
        return "1'b1" if generic.literal == "true" else "1'b0"
    return generic.literal


def quartus_generic_value(generic: Generic) -> str:
    # Quartus takes VHDL literals: '0' / '1' for std_logic, true / false for boolean.
    return generic.literal


def synplify_generic_value(generic: Generic) -> str:
    # Synplify (in Diamond and in Libero) takes VHDL literals for a VHDL
    # generic: '0' / '1' for std_logic, true / false for boolean.
    return generic.literal


def diamond_hdl_param(generics: list[Generic]) -> str:
    """Value of Diamond's HDL_PARAM implementation option: a Tcl list of name=value.

    Diamond's Synplify flow turns each element into
    set_option -hdl_param -set <name> {<value>}. Its LSE flow is not used with
    generics (see main).
    """
    return tcl_quote(" ".join(f"{generic.name}={synplify_generic_value(generic)}" for generic in generics))


def synplify_hdl_params(generics: list[Generic]) -> str:
    """Synplify Tcl options that set each generic of the top-level entity."""
    return "".join(
        f"set_option -hdl_param -set {generic.name} {tcl_quote(synplify_generic_value(generic))}\n"
        for generic in generics
    )


def tcl_path(path: Path | str) -> str:
    return abs_path(path).as_posix()


def tcl_quote(value: str | Path) -> str:
    text = str(value).replace("\\", "/")
    return "{" + text.replace("}", "\\}") + "}"


def write_file(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8", newline="\n")


def source_list_tcl() -> str:
    return " ".join(tcl_quote(tcl_path(ROOT / src)) for src in SRC_FILES)


def write_common_sdc(work_dir: Path, clock_period_ns: float) -> Path:
    sdc = work_dir / "clock.sdc"
    write_file(
        sdc,
        f"create_clock -name clk_i -period {clock_period_ns:.3f} [get_ports {{clk_i}}]\n",
    )
    return sdc


def vivado_script(top: str, work_dir: Path, clock_period_ns: float, generics: list[Generic]) -> Path:
    # -assert: Vivado evaluates VHDL assertions only with this option, so that
    # the cores' elaboration checks (rounding mode, width limits) stop the run.
    script = work_dir / "run_vivado.tcl"
    files = source_list_tcl()
    generic_options = "".join(
        f" -generic {tcl_quote(f'{generic.name}={vivado_generic_value(generic)}')}" for generic in generics
    )
    write_file(
        script,
        f"""set part {VIVADO_PART}
set clk_period {clock_period_ns:.3f}
set src_files [list {files}]
create_project -in_memory -part ${{part}}
set_property target_language VHDL [current_project]
foreach src ${{src_files}} {{
  read_vhdl -vhdl2008 -library {LIB_NAME} $src
}}
synth_design -top {top} -part ${{part}} -mode out_of_context -assert{generic_options}
if {{[llength [get_ports -quiet clk_i]] > 0}} {{
  create_clock -period ${{clk_period}} -name clk_i [get_ports clk_i]
}}
report_utilization -file {tcl_quote(tcl_path(work_dir / "utilization.rpt"))}
opt_design
place_design
route_design
report_timing_summary -delay_type max -file {tcl_quote(tcl_path(work_dir / "timing.rpt"))}
set paths [get_timing_paths -quiet -max_paths 1 -setup]
if {{[llength ${{paths}}] > 0}} {{
  set wns [get_property SLACK [lindex ${{paths}} 0]]
  puts "LM_SYNTH_METRIC WNS_NS=${{wns}}"
}}
puts "LM_SYNTH_METRIC CLOCK_PERIOD_NS=${{clk_period}}"
""",
    )
    return script


def quartus_script(top: str, work_dir: Path, clock_period_ns: float, generics: list[Generic]) -> Path:
    sdc = write_common_sdc(work_dir, clock_period_ns)
    script = work_dir / "run_quartus.tcl"
    assignments = "\n".join(
        f"set_global_assignment -name VHDL_FILE {tcl_quote(tcl_path(ROOT / src))} -library {LIB_NAME}"
        for src in SRC_FILES
    )
    parameters = "".join(
        f"set_parameter -name {generic.name} {tcl_quote(quartus_generic_value(generic))}\n" for generic in generics
    )
    write_file(
        script,
        f"""load_package flow
project_new {top} -overwrite
set_global_assignment -name FAMILY {tcl_quote(QUARTUS_FAMILY)}
set_global_assignment -name DEVICE {tcl_quote(QUARTUS_DEVICE)}
set_global_assignment -name TOP_LEVEL_ENTITY {top}
set_global_assignment -name VHDL_INPUT_VERSION VHDL_2008
{assignments}
set_global_assignment -name SDC_FILE {tcl_quote(tcl_path(sdc))}
{parameters}execute_flow -compile
project_close
""",
    )
    return script


def diamond_script(top: str, work_dir: Path, clock_period_ns: float, generics: list[Generic]) -> Path:
    sdc = write_common_sdc(work_dir, clock_period_ns)
    script = work_dir / "run_diamond.tcl"
    sources = "\n".join(
        f"prj_src add {tcl_quote(tcl_path(ROOT / src))} -work {LIB_NAME}" for src in SRC_FILES
    )
    hdl_param = f"prj_impl option HDL_PARAM {diamond_hdl_param(generics)}\n" if generics else ""
    write_file(
        script,
        f"""set project_name {top}
set impl_name impl1
prj_project new -name ${{project_name}} -impl ${{impl_name}} -dev {DIAMOND_DEVICE} -synthesis {DIAMOND_SYNTH}
{sources}
prj_src add {tcl_quote(tcl_path(sdc))}
prj_impl option top {LIB_NAME}.{top}
{hdl_param}prj_run Synthesis -impl ${{impl_name}}
prj_run Map -impl ${{impl_name}}
prj_run PAR -impl ${{impl_name}}
prj_project save
prj_project close
""",
    )
    return script


def libero_project_dir(work_dir: Path) -> Path:
    # new_project creates its location and stops if the directory exists.
    return work_dir / "project"


def libero_script(top: str, work_dir: Path, clock_period_ns: float, generics: list[Generic]) -> Path:
    sdc = write_common_sdc(work_dir, clock_period_ns)
    script = work_dir / "run_libero.tcl"
    project_dir = libero_project_dir(work_dir)
    imports = "\n".join(
        f"import_files -hdl_source {tcl_quote(tcl_path(ROOT / src))} -library {LIB_NAME}"
        for src in SRC_FILES
    )
    # The sources are not in library work, so the root needs its library name.
    root = f"{top}::{LIB_NAME}"
    # An imported SDC is used only by the tools it is associated with.
    constraints = "\n".join(
        f"organize_tool_files -tool {{{step}}} -file {tcl_quote(tcl_path(project_dir / 'constraint' / sdc.name))} "
        f"-module {tcl_quote(root)} -input_type {{constraint}}"
        for step in ("SYNTHESIZE", "PLACEROUTE", "VERIFYTIMING")
    )
    # The generics go to Synplify in a user Tcl file of synthesis options
    # (the SYNPLIFY_TCL_FILE parameter of the SYNTHESIZE tool).
    synthesis_options = ""
    if generics:
        options_file = work_dir / "synplify_generics.tcl"
        write_file(options_file, synplify_hdl_params(generics))
        synthesis_options = (
            f"configure_tool -name {{SYNTHESIZE}} "
            f"-params {tcl_quote('SYNPLIFY_TCL_FILE:' + tcl_path(options_file))}\n"
        )
    write_file(
        script,
        f"""new_project \\
  -location {tcl_quote(tcl_path(project_dir))} \\
  -name {top} \\
  -hdl VHDL \\
  -family {tcl_quote(LIBERO_FAMILY)} \\
  -die {tcl_quote(LIBERO_DIE)} \\
  -package {tcl_quote(LIBERO_PACKAGE)} \\
  -speed {tcl_quote(LIBERO_SPEED)}
{imports}
build_design_hierarchy
set_root -module {tcl_quote(root)}
import_files -sdc {tcl_quote(tcl_path(sdc))}
{constraints}
{synthesis_options}run_tool -name {{SYNTHESIZE}}
run_tool -name {{PLACEROUTE}}
run_tool -name {{VERIFYTIMING}}
save_project
close_project
""",
    )
    return script


SCRIPT_WRITERS = {
    "vivado": vivado_script,
    "quartus": quartus_script,
    "diamond": diamond_script,
    "libero": libero_script,
}


def command_for(tool: str, command: str, script: Path, work_dir: Path) -> list[str]:
    base = [command]
    if tool == "vivado":
        logs = ["-log", str(work_dir / TOOL_LOGS[tool]), "-journal", str(work_dir / "vivado.jou")]
        return base + ["-mode", "batch", *logs, "-source", str(script)]
    if tool == "quartus":
        return base + ["-t", str(script)]
    if tool == "diamond":
        return base + [str(script)]
    if tool == "libero":
        return base + [f"SCRIPT:{script}"]
    raise ValueError(f"unknown tool: {tool}")


def first_report(work_dir: Path, globs: tuple[str, ...]) -> str:
    """Text of the first report file that matches, or an empty string."""
    for pattern in globs:
        for path in sorted(work_dir.glob(pattern)):
            if path.is_file():
                return path.read_text(encoding="utf-8", errors="replace")
    return ""


def timing_report(tool: str, work_dir: Path) -> str:
    return first_report(work_dir, timing_globs(tool, work_dir))


def timing_globs(tool: str, work_dir: Path) -> tuple[str, ...]:
    return tuple(pattern.format(top=work_dir.name) for pattern in TIMING_REPORTS[tool])


def fmax_from_slack(period_ns: float, slack_ns: float) -> float | None:
    return 1000.0 / (period_ns - slack_ns) if period_ns > slack_ns else None


def parse_vivado_timing(work_dir: Path) -> tuple[float | None, float | None]:
    """Fmax and worst setup slack from the timing summary report.

    The slack is the WNS of the Design Timing Summary, the worst of all
    corners. Vivado reports no Fmax: it is derived from that slack and the
    clk_i period in the Clock Summary of the same report.
    """
    report = timing_report("vivado", work_dir)
    number = r"(-?[0-9]+(?:\.[0-9]+)?)"
    flags = re.MULTILINE | re.DOTALL
    wns = re.search(rf"\| Design Timing Summary\b.*?^ *WNS\(ns\)[^\n]*\n[ -]+\n *{number}\s", report, flags)
    period = re.search(rf"\| Clock Summary\b.*?^clk_i +\{{[^}}\n]*\}} +{number}\s", report, flags)
    if not wns or not period:
        return None, None
    slack = float(wns.group(1))
    return fmax_from_slack(float(period.group(1)), slack), slack


def quartus_tables(report: str, title: str) -> list[dict[str, str]]:
    """Rows, by column name, of every "<corner> Model <title>" table, for all corners."""
    rows: list[dict[str, str]] = []
    for table in re.finditer(rf"^; [^;\n]+ Model {title} +;\n((?:[+;][^\n]*\n)+)", report, re.M):
        lines = [line for line in table.group(1).splitlines() if line.startswith(";")]
        cells = [[cell.strip() for cell in line.strip(";").split(";")] for line in lines]
        rows += [dict(zip(cells[0], row)) for row in cells[1:]]
    return rows


def parse_quartus_timing(work_dir: Path) -> tuple[float | None, float | None]:
    """Lowest Fmax and worst setup slack over all operating corners in <top>.sta.rpt.

    Fmax is the Restricted Fmax, which includes the minimum period and pulse
    width limits of the device; the plain Fmax is used only if the report
    has no restricted column. Quartus gives Fmax for the slow corners only.
    Hold, recovery, removal and pulse width tables are not read.
    """
    report = timing_report("quartus", work_dir)
    try:
        slacks = [float(row["Slack"]) for row in quartus_tables(report, "Setup Summary")]
        fmax = [
            float((row.get("Restricted Fmax") or row["Fmax"]).replace("MHz", ""))
            for row in quartus_tables(report, "Fmax Summary")
        ]
    except (KeyError, ValueError):  # not the expected format: no result rather than a partial one
        return None, None
    return min(fmax, default=None), min(slacks, default=None)


def parse_diamond_timing(work_dir: Path) -> tuple[float | None, float | None]:
    """Fmax and worst setup slack from the place-and-route TRACE report."""
    setup = re.split(r"TRACE Report - Hold", timing_report("diamond", work_dir))[0]
    fmax = re.search(r"([0-9]+(?:\.[0-9]+)?)\s*MHz is the maximum frequency", setup)
    slack = re.search(r"(exceeds|meets) requirements by\s+([0-9]+(?:\.[0-9]+)?)\s*ns", setup)
    wns = None
    if slack:
        wns = float(slack.group(2)) * (-1 if slack.group(1) == "exceeds" else 1)
    return (float(fmax.group(1)) if fmax else None), wns


def parse_libero_timing(work_dir: Path) -> tuple[float | None, float | None]:
    """Fmax and worst setup slack from the clk_i row of the multi-corner max delay report."""
    number = r"\s*<cell>(-?[0-9]+(?:\.[0-9]+)?)</cell>"
    # Columns: clock, required period, required frequency, worst slack.
    row = re.search(r"<cell>clk_i</cell>" + number * 3, timing_report("libero", work_dir))
    if not row:
        return None, None
    period, slack = float(row.group(1)), float(row.group(3))
    return fmax_from_slack(period, slack), slack


TIMING_PARSERS = {
    "vivado": parse_vivado_timing,
    "quartus": parse_quartus_timing,
    "diamond": parse_diamond_timing,
    "libero": parse_libero_timing,
}


def parse_utilization(tool: str, work_dir: Path) -> dict[str, str]:
    """Read the lut/reg/dsp/ram columns from the vendor report named in UTIL_REPORTS."""
    globs, fields = UTIL_REPORTS[tool]
    text = first_report(work_dir, globs)
    values: dict[str, str] = {}
    for key, patterns in fields.items():
        matches = [re.search(pattern, text, re.MULTILINE) for pattern in patterns]
        numbers = [match.group(1).replace(",", "") for match in matches if match]
        if len(numbers) == len(patterns):
            values[key] = numbers[0] if len(numbers) == 1 else str(sum(int(number) for number in numbers))
    if "lut" in values:
        values["lut_unit"] = LUT_UNITS[tool]
    return values


def delete_old_reports(tool: str, work_dir: Path) -> None:
    """Delete every report and log of a previous run (--keep-build) that this script would read.

    A tool that exits with code 0 without writing its report must not take
    the result, or the timing, of the run before.
    """
    if tool == "libero" and libero_project_dir(work_dir).exists():
        shutil.rmtree(libero_project_dir(work_dir))  # new_project needs it gone, too
    for pattern in UTIL_REPORTS[tool][0] + timing_globs(tool, work_dir):
        for path in list(work_dir.glob(pattern)):
            path.unlink()
    if tool in TOOL_LOGS:
        (work_dir / TOOL_LOGS[tool]).unlink(missing_ok=True)


def build_one(
    tool: str,
    top: str,
    command: str,
    output_root: Path,
    clock_period_ns: float,
    emit_only: bool,
    generics: list[Generic],
    timeout_s: float,
) -> SynthResult:
    work_dir = tool_work_dir(output_root, tool, top)
    work_dir.mkdir(parents=True, exist_ok=True)
    script = SCRIPT_WRITERS[tool](top, work_dir, clock_period_ns, generics)
    stdout_file = work_dir / f"{tool}_stdout.log"

    if emit_only:
        return SynthResult(
            tool=tool,
            top=top,
            status="scripted",
            report_dir=work_dir,
            log_file=stdout_file,
            generics=generics_text(generics),
        )

    try:
        delete_old_reports(tool, work_dir)
    except OSError as exc:  # for example a file that is open on Windows
        message = f"error: the tool was not started: an old report could not be deleted: {exc}"
        print(message, flush=True)
        write_file(stdout_file, message + "\n")
        return SynthResult(
            tool=tool,
            top=top,
            status="fail(not started)",
            report_dir=work_dir,
            log_file=stdout_file,
            generics=generics_text(generics),
        )

    run = run_tool(command_for(tool, command, script, work_dir), work_dir, stdout_file, timeout_s)
    fmax_mhz, wns_ns = TIMING_PARSERS[tool](work_dir)
    utilization = parse_utilization(tool, work_dir)
    if not run.ok:
        status = f"fail({run.reason})"
    elif any(key not in utilization for key in UTIL_REPORTS[tool][1]):
        # Some tools exit with code 0 even when they could not start (for
        # example Vivado with a missing system library).
        status = "fail(no report)"
    elif fmax_mhz is None or wns_ns is None:
        status = "fail(no timing)"
    else:
        status = "pass"
    # run_tool notes a timeout or a failed start in the captured output; the
    # tool's own errors are in its log, if it got as far as writing one.
    tool_log = work_dir / TOOL_LOGS[tool] if tool in TOOL_LOGS and not run.error else None
    return SynthResult(
        tool=tool,
        top=top,
        status=status,
        report_dir=work_dir,
        log_file=tool_log if tool_log and tool_log.is_file() else stdout_file,
        fmax_mhz=fmax_mhz,
        wns_ns=wns_ns,
        utilization=utilization,
        generics=generics_text(generics),
    )


def parse_tools(value: str) -> list[str]:
    if value == "auto":
        return list(DEFAULT_TOOLS)
    requested = [item.strip().lower() for item in value.split(",") if item.strip()]
    unknown = [tool for tool in requested if tool not in DEFAULT_TOOLS]
    if unknown:
        raise argparse.ArgumentTypeError(f"unknown tool(s): {', '.join(unknown)}")
    return requested


def parse_modules(values: list[str] | None) -> list[str]:
    if not values:
        return list(SYNTH_TOPS)
    modules: list[str] = []
    for value in values:
        modules.extend(item.strip() for item in value.split(",") if item.strip())
    unknown = [module for module in modules if module not in SYNTH_TOPS]
    if unknown:
        raise argparse.ArgumentTypeError(f"unknown module(s): {', '.join(unknown)}")
    return modules


def format_float(value: float | None) -> str:
    if value is None:
        return ""
    return f"{value:.2f}"


def write_summary(
    results: list[SynthResult], output_root: Path, clock_period_ns: float, overrides: list[Generic]
) -> None:
    output_root.mkdir(parents=True, exist_ok=True)
    csv_path = output_root / "synthesis_summary.csv"
    md_path = output_root / "synthesis_summary.md"

    with csv_path.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.writer(handle)
        writer.writerow(
            [
                "tool",
                "module",
                "status",
                "fmax_mhz",
                "wns_ns",
                "lut",
                "lut_unit",
                "reg",
                "dsp",
                "ram",
                "generics",
                "report_dir",
            ]
        )
        for result in results:
            writer.writerow(
                [
                    result.tool,
                    result.top,
                    result.status,
                    format_float(result.fmax_mhz),
                    format_float(result.wns_ns),
                    result.utilization.get("lut", ""),
                    result.utilization.get("lut_unit", ""),
                    result.utilization.get("reg", ""),
                    result.utilization.get("dsp", ""),
                    result.utilization.get("ram", ""),
                    result.generics,
                    str(result.report_dir),
                ]
            )

    lines = [
        "# Local Synthesis Summary",
        "",
        f"Clock target: {clock_period_ns:.3f} ns",
        "",
        f"--generic: {generics_text(overrides) or 'none'}. The Generics column lists the generics "
        "each row was built with: --generic and the script's defaults for generics without one "
        "(SYNTH_DEFAULT_GENERICS); every other generic keeps its default.",
        "",
        "| Tool | Module | Status | Fmax MHz | WNS ns | LUT | LUT unit | Reg | DSP | RAM | Generics |",
        "|---|---|---|---:|---:|---:|---|---:|---:|---:|---|",
    ]
    for result in results:
        lines.append(
            "| "
            + " | ".join(
                [
                    result.tool,
                    f"`{result.top}`",
                    result.status,
                    format_float(result.fmax_mhz),
                    format_float(result.wns_ns),
                    result.utilization.get("lut", ""),
                    result.utilization.get("lut_unit", ""),
                    result.utilization.get("reg", ""),
                    result.utilization.get("dsp", ""),
                    result.utilization.get("ram", ""),
                    result.generics,
                ]
            )
            + " |"
        )
    lines.extend(
        [
            "",
            "Raw logs and vendor reports are stored under the per-tool module directories.",
        ]
    )
    write_file(md_path, "\n".join(lines) + "\n")


def print_failures(results: list[SynthResult]) -> None:
    """Print every failed row with the end of its log and the log path."""
    for result in results:
        if not result.status.startswith("fail"):
            continue
        print("=" * 72)
        print(f"FAILED {result.tool}: {result.top}: {result.status}")
        for line in log_tail(result.log_file, LOG_TAIL_LINES):
            print(f"  | {line}")
        print(f"  log: {result.log_file}")


def list_tools(commands: dict[str, str], install_dirs: dict[str, str]) -> None:
    for tool in DEFAULT_TOOLS:
        command = commands[tool]
        install_dir = install_dirs[tool] or "<PATH>"
        found = resolve_tool_or_none(tool, command, install_dirs[tool])
        status = found if found else "not found"
        print(f"{tool:8s} dir={install_dir} exe={command or tool_basename(tool)} -> {status}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--tools",
        default="auto",
        type=parse_tools,
        help="Comma-separated tools to run, or auto for all known tools.",
    )
    parser.add_argument(
        "--module",
        action="append",
        help="Module to build. May be repeated or comma-separated. Defaults to all modules.",
    )
    parser.add_argument(
        "--generic",
        action="append",
        default=[],
        metavar="NAME=VALUE",
        help=(
            "Generic override as a VHDL literal: an integer (8), a std_logic character "
            "('0' or '1') or a boolean (true or false). May be repeated. Applies to every "
            "selected module and is checked against each module's entity before any tool "
            "runs; it replaces the script's value for a generic without a default "
            "(SYNTH_DEFAULT_GENERICS: g_round_mode=108, C_LM_FLOAT_ROUND_AWAY). Supported on "
            "every tool; on Diamond with the Synplify flow only (the default)."
        ),
    )
    parser.add_argument(
        "--clock-period",
        type=float,
        default=CLOCK_PERIOD_NS,
        help="Clock period in ns used for generated constraints.",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=OUTPUT_ROOT,
        help="Output directory for generated scripts, logs, and summaries.",
    )
    parser.add_argument("--vivado-dir", default=TOOL_INSTALL_DIRS["vivado"], help="Vivado install or bin directory")
    parser.add_argument("--quartus-dir", default=TOOL_INSTALL_DIRS["quartus"], help="Quartus install or bin directory")
    parser.add_argument("--diamond-dir", default=TOOL_INSTALL_DIRS["diamond"], help="Diamond install or bin directory")
    parser.add_argument("--libero-dir", default=TOOL_INSTALL_DIRS["libero"], help="Libero install or bin directory")
    parser.add_argument("--vivado", default=TOOL_EXECUTABLES["vivado"], help="Vivado executable name or path")
    parser.add_argument("--quartus-sh", default=TOOL_EXECUTABLES["quartus"], help="quartus_sh executable name or path")
    parser.add_argument(
        "--diamondc",
        default=TOOL_EXECUTABLES["diamond"],
        help="Diamond console executable name or path (default: diamondc, pnmainc on Windows)",
    )
    parser.add_argument("--libero", default=TOOL_EXECUTABLES["libero"], help="Libero executable name or path")
    parser.add_argument(
        "--timeout",
        type=timeout_seconds,  # applied to the default too
        default=TOOL_TIMEOUT_S,
        metavar="SECONDS",
        help=(
            "Limit for one tool run; when it expires the tool is killed, the row is recorded as "
            "fail(timeout) and the next run starts. A finite number, 0 or more; 0 for no limit. "
            "Default: LM_SYNTH_TIMEOUT or 3600."
        ),
    )
    parser.add_argument(
        "--emit-only",
        action="store_true",
        help="Generate vendor scripts without running the tools.",
    )
    parser.add_argument(
        "--list-tools",
        action="store_true",
        help="Print tool discovery results and exit.",
    )
    parser.add_argument(
        "--keep-build",
        action="store_true",
        help=(
            "Keep the output directory instead of starting from an empty one. The old reports of "
            "each module that runs again are still deleted before its tool starts. The summaries "
            "list only the modules and tools of this run."
        ),
    )
    args = parser.parse_args()

    commands = {
        "vivado": args.vivado,
        "quartus": args.quartus_sh,
        "diamond": args.diamondc,
        "libero": args.libero,
    }
    install_dirs = {
        "vivado": args.vivado_dir,
        "quartus": args.quartus_dir,
        "diamond": args.diamond_dir,
        "libero": args.libero_dir,
    }

    if args.list_tools:
        list_tools(commands, install_dirs)
        return 0

    try:
        modules = parse_modules(args.module)
    except argparse.ArgumentTypeError as exc:
        parser.error(str(exc))
    try:
        generics = parse_generics(args.generic, modules)
        per_module = module_generics(generics, modules)
    except (OSError, ValueError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2

    # On the requested tools, before discovery: a tool that is not installed
    # must not be dropped silently here. In the tested Diamond 3.14 LSE flow,
    # several integer overrides, including 10, 23 and 52, were interpreted as
    # strings and failed elaboration. Generics, from --generic or from
    # SYNTH_DEFAULT_GENERICS, therefore require the Synplify flow.
    selected_tools = args.tools
    with_generics = [top for top in modules if per_module[top]]
    if with_generics and "diamond" in selected_tools and DIAMOND_SYNTH.lower() != "synplify":
        source = "--generic" if generics else "a generic without a default (SYNTH_DEFAULT_GENERICS)"
        print(
            f"error: {source} on Diamond needs the Synplify flow, not {DIAMOND_SYNTH} "
            f"({with_generics[0]}: {generics_text(per_module[with_generics[0]])}): in the tested "
            "Diamond 3.14 LSE flow, several integer overrides, including 10, 23 and 52, were interpreted "
            "as strings and failed elaboration; set LM_SYNTH_DIAMOND_SYNTH=synplify",
            file=sys.stderr,
        )
        return 2

    try:
        resolved_commands = {
            tool: resolve_tool(tool, commands[tool], install_dirs[tool]) for tool in selected_tools
        }
    except ToolPathError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2
    if not args.emit_only:
        selected_tools = [tool for tool in selected_tools if resolved_commands[tool] is not None]
        if not selected_tools:
            print("No requested vendor tool was found. Set *_DIR in the script or use --emit-only.", file=sys.stderr)
            return 2

    output_root = abs_path(args.output_dir)
    if output_root.exists() and not args.keep_build:
        build_root = abs_path("build")
        if not path_is_relative_to(output_root, build_root):
            print("Refusing to clean an output directory outside build/. Use --keep-build.", file=sys.stderr)
            return 2
        shutil.rmtree(output_root)
    output_root.mkdir(parents=True, exist_ok=True)

    exit_on_termination()
    results: list[SynthResult] = []
    for tool in selected_tools:
        for top in modules:
            print("=" * 72)
            print(f"{tool}: {top}")
            print("=" * 72)
            result = build_one(
                tool=tool,
                top=top,
                command=resolved_commands[tool] or commands[tool],
                output_root=output_root,
                clock_period_ns=args.clock_period,
                emit_only=args.emit_only,
                generics=per_module[top],
                timeout_s=args.timeout,
            )
            results.append(result)

    write_summary(results, output_root, args.clock_period, generics)
    print_failures(results)
    print(f"Wrote {output_root / 'synthesis_summary.md'}")
    print(f"Wrote {output_root / 'synthesis_summary.csv'}")

    return 1 if any(result.status.startswith("fail") for result in results) else 0


if __name__ == "__main__":
    raise SystemExit(main())
