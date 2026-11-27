#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Batch test: build the official ESP-IDF ULP example applications with this
build system.

For every ``examples/system/ulp/{ulp_riscv,lp_core}/<name>`` example of an
ESP-IDF checkout, the ULP application sources (``main/ulp/*.c``) are built with
this project's CMake+Ninja build system, for a set of chips, against the
matching trimmed SDK tree in ``sdk/``.

Usage:
    python tools/test_examples.py
    python tools/test_examples.py --versions v6.1.1 --chips esp32s3
    python tools/test_examples.py --filter gpio --keep --jobs 4
"""

import argparse
import concurrent.futures
import os
import re
import shutil
import subprocess
import sys

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# directory that contains the esp-idf-v* checkouts; no path of any particular
# machine is assumed, use --idf-root or the IDF_GITHUB_CODE environment variable
IDF_ROOT = os.environ.get("IDF_GITHUB_CODE", "")
BUILD_ROOT = os.path.join(PROJECT_ROOT, "build_tests")

# ULP application API family -> chips to test with.
FAMILIES = {
    "ulp_riscv": ["esp32s3"],
    "lp_core": ["esp32p4", "esp32c6"],
}

# Examples that are not plain ULP applications.
SKIP_EXAMPLES = {"build_system", "debugging"}

# Where the reset vector is expected to land.  For LP core the vector table
# sits at RTC_DRAM + 0x80 (plus the RTC reserved area), so only the region is
# checked there.
RESET_VECTOR_BASE = {
    "ulp_riscv": "0x50000000",
}
RTC_DRAM_REGION = (0x50000000, 0x50110000)

# Examples that only support a subset of the family's chips, taken from the
# SoC capabilities (examples/system/ulp/.build-test-rules.yml and README):
#   lp_adc   -> SOC_LP_ADC_SUPPORTED
#   lp_spi   -> SOC_LP_SPI_SUPPORTED
#   lp_touch -> SOC_TOUCH_SENSOR_SUPPORTED
# Only ESP32-P4 has those peripherals; ESP32-C6 does not.
EXAMPLE_CHIPS = {
    "lp_adc": ["esp32p4"],
    "lp_spi": ["esp32p4"],
    "lp_touch": ["esp32p4"],
}

# Some examples need more ULP RAM than their own sdkconfig.defaults reserves.
# When the link fails with a region overflow the case is retried once with this
# value, so "image too big" is reported separately from a build failure.
RETRY_RESERVE_MEM = 8192

CASE_TIMEOUT = 300


def idf_version(idf_dir):
    header = os.path.join(idf_dir, "components", "esp_common", "include",
                          "esp_idf_version.h")
    if os.path.isfile(header):
        values = {}
        with open(header, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                if line.lstrip().startswith("#define"):
                    parts = line.split()
                    if len(parts) >= 3 and parts[1].startswith("ESP_IDF_VERSION_"):
                        values[parts[1]] = parts[2]
        try:
            return "v%s.%s.%s" % (values["ESP_IDF_VERSION_MAJOR"],
                                  values["ESP_IDF_VERSION_MINOR"],
                                  values["ESP_IDF_VERSION_PATCH"])
        except KeyError:
            pass
    match = re.search(r"v(\d+\.\d+\.\d+)$", os.path.basename(idf_dir.rstrip("\\/")))
    return "v" + match.group(1) if match else ""


def discover_cases(versions, families, chips, name_filter, idf_root=IDF_ROOT):
    cases = []
    for version in versions:
        idf_dir = os.path.join(idf_root, "esp-idf-" + version)
        if not os.path.isdir(idf_dir):
            print("warning: %s not found, skipped" % idf_dir)
            continue
        major = "V" + version.lstrip("v").split(".")[0]
        if not os.path.isdir(os.path.join(PROJECT_ROOT, "sdk", version)):
            print("warning: sdk/%s not found, skipped" % version)
            continue
        for family in families:
            family_dir = os.path.join(idf_dir, "examples", "system", "ulp", family)
            if not os.path.isdir(family_dir):
                continue
            for example in sorted(os.listdir(family_dir)):
                if example in SKIP_EXAMPLES:
                    continue
                if name_filter and not re.search(name_filter, example):
                    continue
                example_dir = os.path.join(family_dir, example)
                # ULP app sources live in main/ulp, LP core examples use
                # either main/ulp or main/lp_core
                app_dir = ""
                for candidate in ("ulp", "lp_core"):
                    path = os.path.join(example_dir, "main", candidate)
                    if os.path.isdir(path) and any(
                            f.endswith((".c", ".S", ".s")) for f in os.listdir(path)):
                        app_dir = path
                        break
                if not app_dir:
                    continue
                sdkconfig = os.path.join(example_dir, "sdkconfig.defaults")
                for chip in sorted(set(chips or FAMILIES[family])):
                    allowed = EXAMPLE_CHIPS.get(example)
                    cases.append({
                        "version": version,
                        "sdk_param": major,
                        "family": family,
                        "example": example,
                        "chip": chip,
                        "app_dir": app_dir,
                        "example_dir": example_dir,
                        "name": "%s-%s-%s-%s" % (version, family, example, chip),
                        "sdkconfig": sdkconfig if os.path.isfile(sdkconfig) else "",
                        "skip": ("chip %s not supported (needs a different SoC peripheral)"
                                 % chip) if allowed and chip not in allowed else "",
                    })
    return cases


def kconfig_projbuild_defaults(example_dir):
    """Extract literal defaults from an example's ``main/Kconfig.projbuild``.

    The real ESP-IDF build generates these CONFIG_EXAMPLE_* symbols through
    Kconfig; this build system does not evaluate Kconfig, so the plain literal
    defaults are passed through the sdkconfig instead.
    """
    path = os.path.join(example_dir, "main", "Kconfig.projbuild")
    if not os.path.isfile(path):
        return {}
    values = {}
    current = None
    kind = None
    help_indent = None
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for raw in f:
            line = raw.split("#", 1)[0].rstrip()
            if not line.strip():
                continue
            indent = len(line) - len(line.lstrip())
            if help_indent is not None:
                if indent > help_indent:
                    continue
                help_indent = None
            stripped = line.strip()
            if stripped in ("help", "---help---"):
                help_indent = indent
                continue
            match = re.match(r"config\s+([A-Za-z0-9_]+)$", stripped)
            if match:
                current = match.group(1)
                kind = None
                continue
            if current is None:
                continue
            match = re.match(r"(bool|int|hex|string)\b", stripped)
            if match:
                kind = match.group(1)
                continue
            match = re.match(r"default\s+(.+)$", stripped)
            if not match or current in values:
                continue
            value = match.group(1).strip()
            if kind == "string":
                if value.startswith('"') and value.endswith('"'):
                    values[current] = value
            elif kind in ("int", "hex"):
                if re.match(r"^(0x[0-9a-fA-F]+|[0-9]+)$", value):
                    values[current] = value
            elif kind == "bool":
                if value in ("y", "n"):
                    values[current] = value
    return values


def write_case_sdkconfig(case, out_dir, reserve=None):
    """Merge the example's sdkconfig.defaults with its Kconfig defaults."""
    lines = []
    if case["sdkconfig"]:
        with open(case["sdkconfig"], "r", encoding="utf-8", errors="replace") as f:
            lines.append(f.read().rstrip())
    defaults = kconfig_projbuild_defaults(case["example_dir"])
    if defaults:
        lines.append("# generated from main/Kconfig.projbuild")
        for key in sorted(defaults):
            lines.append("CONFIG_%s=%s" % (key, defaults[key]))
    if reserve:
        lines = [l for l in lines if not l.startswith("CONFIG_ULP_COPROC_RESERVE_MEM=")]
        lines.append("CONFIG_ULP_COPROC_RESERVE_MEM=%d" % reserve)
    if not lines:
        return ""
    os.makedirs(out_dir, exist_ok=True)
    suffix = "" if not reserve else "-reserve-%d" % reserve
    path = os.path.join(out_dir, case["name"] + suffix + ".sdkconfig")
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    return path


def run_case_once(case, keep, build_root, reserve=None):
    name = case["name"]
    build_dir = os.path.join(build_root, name)
    if os.path.isdir(build_dir):
        shutil.rmtree(build_dir, ignore_errors=True)

    sdkconfig = write_case_sdkconfig(case, os.path.join(build_root, "_sdkconfig"), reserve)

    configure = [
        "cmake", "-S", PROJECT_ROOT, "-B", build_dir, "-G", "Ninja",
        "-DULP_CHIP=%s" % case["chip"],
        "-DULP_SDK_VERSION=%s" % case["sdk_param"],
        "-DULP_APP_SOURCE_DIR=%s" % case["app_dir"],
        "-DULP_COPY_COMPILE_COMMANDS=OFF",
        "-DCMAKE_EXPORT_COMPILE_COMMANDS=OFF",
    ]
    if sdkconfig:
        configure.append("-DULP_SDKCONFIG_FILE=%s" % sdkconfig)

    result = {"case": case, "name": name, "status": "FAIL", "detail": "",
              "bin": "", "log": ""}

    try:
        proc = subprocess.run(configure, capture_output=True, text=True,
                              timeout=CASE_TIMEOUT)
        if proc.returncode != 0:
            result["log"] = proc.stdout + proc.stderr
            result["detail"] = last_error(result["log"])
            return result
        proc = subprocess.run(["cmake", "--build", build_dir], capture_output=True,
                              text=True, timeout=CASE_TIMEOUT)
        if proc.returncode != 0:
            result["log"] = proc.stdout + proc.stderr
            result["detail"] = last_error(result["log"])
            return result
    except subprocess.TimeoutExpired:
        result["detail"] = "timeout"
        return result

    # Verify the produced image
    export_ld = os.path.join(build_dir, "ulp-riscv.ld")
    binary = os.path.join(build_dir, "ulp-riscv.bin")
    if not os.path.isfile(binary):
        result["detail"] = "no ulp-riscv.bin produced"
        return result
    expected = RESET_VECTOR_BASE.get(case["family"])
    text = open(export_ld, "r", encoding="utf-8", errors="replace").read() if os.path.isfile(export_ld) else ""
    match = re.search(r"ulp_reset_vector = (0x[0-9a-fA-F]+)", text)
    if not match:
        result["detail"] = "reset_vector missing from exported .ld"
        return result
    address = int(match.group(1), 16)
    if expected:
        if address != int(expected, 16):
            result["detail"] = "reset_vector %s != %s" % (match.group(1), expected)
            return result
    elif not (RTC_DRAM_REGION[0] <= address < RTC_DRAM_REGION[1]):
        result["detail"] = "reset_vector %s outside RTC DRAM" % match.group(1)
        return result

    result["status"] = "PASS"
    result["bin"] = os.path.getsize(binary)
    if not keep:
        shutil.rmtree(build_dir, ignore_errors=True)
    return result


def run_case(case, keep, build_root=BUILD_ROOT):
    if case.get("skip"):
        return {"case": case, "name": case["name"], "status": "SKIP",
                "detail": case["skip"], "bin": "", "log": ""}

    result = run_case_once(case, keep, build_root)

    # The image does not fit the reserve of the example's own sdkconfig?  Retry
    # with a bigger one so a size problem is not reported as a build failure.
    if result["status"] == "FAIL" and "not within region" in result.get("log", ""):
        retry = run_case_once(case, keep, build_root, reserve=RETRY_RESERVE_MEM)
        if retry["status"] == "PASS":
            retry["detail"] = "needs %d bytes ULP RAM (example default too small)" % RETRY_RESERVE_MEM
            return retry
    return result


def last_error(text):
    lines = [l.strip() for l in text.splitlines() if l.strip()]
    # prefer the real compiler/linker diagnostic over the driver summary
    for keyword in ("fatal error", "undefined reference", "invalid origin",
                    "error:", "CMake Error"):
        for line in reversed(lines):
            if keyword in line.lower() and "collect2" not in line.lower():
                return line[:160]
    return lines[-1][:160] if lines else "unknown error"


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--versions", default="v5.5.6,v6.1.1",
                        help="comma separated IDF versions (default: v5.5.6,v6.1.1)")
    parser.add_argument("--families", default="ulp_riscv,lp_core")
    parser.add_argument("--chips", default="",
                        help="override the per-family chip list, e.g. esp32s3")
    parser.add_argument("--filter", default="", help="regex on the example name")
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--keep", action="store_true", help="keep the build dirs")
    parser.add_argument("--idf-root", default=IDF_ROOT,
                        help="directory containing the esp-idf-v* checkouts "
                             "(default: $IDF_GITHUB_CODE)")
    args = parser.parse_args()

    if not args.idf_root:
        sys.exit("--idf-root <dir containing esp-idf-v*> is required "
                 "(or set the IDF_GITHUB_CODE environment variable)")

    build_root = os.path.join(PROJECT_ROOT, "build_tests")
    os.makedirs(build_root, exist_ok=True)

    versions = [v.strip() for v in args.versions.split(",") if v.strip()]
    families = [f.strip() for f in args.families.split(",") if f.strip()]
    chips = [c.strip() for c in args.chips.split(",") if c.strip()]

    cases = discover_cases(versions, families, chips, args.filter, args.idf_root)
    if not cases:
        sys.exit("no example found")

    print("%d cases (versions: %s, families: %s)\n" % (len(cases), ",".join(versions), ",".join(families)))
    results = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, args.jobs)) as pool:
        futures = [pool.submit(run_case, case, args.keep, build_root) for case in cases]
        for future in concurrent.futures.as_completed(futures):
            results.append(future.result())

    order = {(c["version"], c["family"], c["example"], c["chip"]): i for i, c in enumerate(cases)}
    results.sort(key=lambda r: order[(r["case"]["version"], r["case"]["family"],
                                      r["case"]["example"], r["case"]["chip"])])

    print("%-8s %-10s %-26s %-10s %-6s %6s  %s" %
          ("version", "family", "example", "chip", "result", "bin", "detail"))
    print("-" * 110)
    failures = 0
    skipped = 0
    for result in results:
        case = result["case"]
        if result["status"] == "SKIP":
            skipped += 1
        elif result["status"] != "PASS":
            failures += 1
        print("%-8s %-10s %-26s %-10s %-6s %6s  %s" %
              (case["version"], case["family"], case["example"], case["chip"],
               result["status"], result["bin"] or "-", result["detail"]))

    total = len(results)
    passed = total - skipped - failures
    print("-" * 110)
    print("%d/%d passed, %d skipped, %d failed" % (passed, total, skipped, failures))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
