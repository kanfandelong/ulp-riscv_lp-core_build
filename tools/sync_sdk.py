#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Copy the minimal ESP-IDF component set required by the ULP build into sdk/.

The ULP build (see CMakeLists.txt) needs:

  * ``components/ulp`` itself (ULP core sources, linker script templates,
    ``cmake/IDFULPProject.cmake``, ``esp32ulp_mapgen.py``),
  * the components that provide the headers included by the ULP core sources
    (``soc``, ``hal``, ``esp_rom``, ``esp_common``, ``esp_hw_support``,
    ``riscv``, ``heap``, ``log``, the ``esp_hal_*`` / ``esp_driver_*`` split
    components of IDF 6.x, ...).

Only the components are copied - never the whole ESP-IDF tree - and test
applications / documentation inside them are dropped.  The resulting tree is
what ``sdk/<version>/`` contains and what the component scanner
(``cmake/scan_components.cmake``) reads.

Usage:
    python tools/sync_sdk.py --idf <dir>/esp-idf-v6.1.1
    python tools/sync_sdk.py --idf ... --version v6.1.1 --components ulp,soc,... --dry-run
"""

import argparse
import json
import os
import shutil
import sys

# Directory names inside a component that are never needed to build firmware.
EXCLUDED_DIRS = {
    ".git", ".github", "test", "tests", "test_apps", "host_test", "host_tests",
    "test_multi_heap_host", "test_eh_frame_parser", "docs", "doc", "example",
    "examples", "test_apps_linux",
}

# File types that are documentation only.
EXCLUDED_EXTENSIONS = {
    ".md", ".rst", ".png", ".jpg", ".jpeg", ".gif", ".svg", ".pdf", ".webp",
}

# Components required by the ULP build, per IDF major version.
# Kept in sync with cmake/scan_components.cmake (which simply consumes whatever
# components it finds) and with the sources listed in
# components/ulp/cmake/IDFULPProject.cmake.
#
# IDF 4.4 is intentionally absent: its ULP-RISC-V support predates
# IDFULPProject.cmake, uses a different API (ulp_riscv_shutdown(), no
# ulp_riscv_gpio_wakeup_clear()) and different linker script template/config
# names, so this build system cannot target it.
COMPONENTS = {
    # IDF 5.x: monolithic 'driver' was split into esp_driver_* in 5.2.
    "5": [
        "esp_adc",
        "esp_common",
        "esp_driver_i2s",
        "esp_driver_uart",
        "esp_hw_support",
        "esp_rom",
        "esp_system",
        "hal",
        "heap",
        "log",
        "riscv",
        "soc",
        "ulp",
    ],
    # IDF 6.x: HAL and drivers are fully split per peripheral.
    # esp_hal_regi2c provides hal/regi2c_ctrl.h, included by hal/adc_ll.h.
    "6": [
        "esp_adc",
        "esp_common",
        "esp_driver_i2s",
        "esp_driver_uart",
        "esp_hal_ana_conv",
        "esp_hal_clock",
        "esp_hal_gpio",
        "esp_hal_i2c",
        "esp_hal_i2s",
        "esp_hal_pmu",
        "esp_hal_regi2c",
        "esp_hal_rtc_timer",
        "esp_hal_touch_sens",
        "esp_hal_uart",
        "esp_hw_support",
        "esp_rom",
        "esp_system",
        "hal",
        "heap",
        "log",
        "riscv",
        "soc",
        "ulp",
    ],
}


def idf_version(idf_root):
    """Return the version string of an ESP-IDF checkout ('' when unknown)."""
    version_file = os.path.join(idf_root, "version.txt")
    if os.path.isfile(version_file):
        with open(version_file, "r", encoding="utf-8") as f:
            return f.read().strip()

    # components/esp_common/include/esp_idf_version.h is the in-tree marker
    header = os.path.join(idf_root, "components", "esp_common", "include",
                          "esp_idf_version.h")
    if os.path.isfile(header):
        values = {}
        with open(header, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                if not line.lstrip().startswith("#define"):
                    continue
                parts = line.split()
                if len(parts) >= 3 and parts[1].startswith("ESP_IDF_VERSION_"):
                    values[parts[1]] = parts[2]
        try:
            return "v%s.%s.%s" % (values["ESP_IDF_VERSION_MAJOR"],
                                  values["ESP_IDF_VERSION_MINOR"],
                                  values["ESP_IDF_VERSION_PATCH"])
        except KeyError:
            pass

    # last resort: the directory name, e.g. "esp-idf-v6.1.1"
    import re
    match = re.search(r"v(\d+\.\d+\.\d+)$", os.path.basename(idf_root.rstrip("\\/")))
    if match:
        return "v" + match.group(1)
    return ""


def should_copy(rel_path):
    """Filter callback: rel_path is relative to the component directory."""
    parts = rel_path.replace("\\", "/").split("/")
    for part in parts[:-1]:
        if part in EXCLUDED_DIRS:
            return False
    name = parts[-1]
    if name in EXCLUDED_DIRS:
        return False
    extension = os.path.splitext(name)[1].lower()
    if extension in EXCLUDED_EXTENSIONS:
        return False
    return True


def copy_component(source_dir, target_dir):
    count = 0
    total = 0
    for root, dirs, files in os.walk(source_dir):
        dirs[:] = sorted(d for d in dirs if d not in EXCLUDED_DIRS)
        rel_root = os.path.relpath(root, source_dir)
        for name in sorted(files):
            rel = name if rel_root == "." else os.path.join(rel_root, name)
            if not should_copy(rel):
                continue
            src = os.path.join(root, name)
            dst = os.path.join(target_dir, rel)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(src, dst)
            count += 1
            total += os.path.getsize(src)
    return count, total


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--idf", required=True, help="ESP-IDF source tree")
    parser.add_argument("--version", default="",
                        help="target directory name below sdk/ (default: version.txt of --idf)")
    parser.add_argument("--components", default="",
                        help="comma separated component list (default: per major version)")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    idf_root = os.path.abspath(args.idf)
    components_root = os.path.join(idf_root, "components")
    if not os.path.isdir(components_root):
        sys.exit("not an ESP-IDF tree (missing components/): %s" % idf_root)

    source_version = idf_version(idf_root)
    version = args.version or source_version
    if not version:
        sys.exit("cannot determine the version, pass --version")

    project_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    target_root = os.path.join(project_root, "sdk", version)

    major = version.lstrip("v").split(".")[0]
    if args.components:
        components = [c.strip() for c in args.components.split(",") if c.strip()]
    else:
        components = COMPONENTS.get(major)
    if not components:
        sys.exit("no component list for major version %s, pass --components" % major)

    missing = [c for c in components if not os.path.isdir(os.path.join(components_root, c))]
    if missing:
        sys.exit("components missing in %s: %s" % (components_root, ", ".join(missing)))

    print("source     : %s (%s)" % (idf_root, source_version or "unknown"))
    print("target     : %s" % target_root)
    print("components : %d" % len(components))

    if args.dry_run:
        total = 0
        for name in components:
            files, size = 0, 0
            for root, dirs, names in os.walk(os.path.join(components_root, name)):
                dirs[:] = [d for d in dirs if d not in EXCLUDED_DIRS]
                for f in names:
                    rel = os.path.relpath(os.path.join(root, f), os.path.join(components_root, name))
                    if should_copy(rel):
                        files += 1
                        size += os.path.getsize(os.path.join(root, f))
            print("  %-22s %5d files %8.2f MB" % (name, files, size / 1048576.0))
            total += size
        print("total: %.2f MB" % (total / 1048576.0))
        return 0

    if os.path.isdir(target_root):
        shutil.rmtree(target_root)
    os.makedirs(target_root)

    grand_files = 0
    grand_size = 0
    for name in components:
        files, size = copy_component(os.path.join(components_root, name),
                                     os.path.join(target_root, name))
        grand_files += files
        grand_size += size
        print("  %-22s %5d files %8.2f MB" % (name, files, size / 1048576.0))

    manifest = {
        "version": version,
        "source_version": source_version,
        "source_path": idf_root,
        "components": components,
        "file_count": grand_files,
        "size_bytes": grand_size,
    }
    with open(os.path.join(target_root, "SDK-MANIFEST.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2, ensure_ascii=False)
        f.write("\n")

    print("done: %d files, %.2f MB" % (grand_files, grand_size / 1048576.0))
    return 0


if __name__ == "__main__":
    sys.exit(main())
