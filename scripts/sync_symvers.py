#!/usr/bin/env python3
"""Resync symbol CRCs in the kernel's Module.symvers with the running kernel.

An external module built with CONFIG_MODVERSIONS=y fails to load with
"disagrees about version of symbol ..." if the CRCs in Module.symvers were
produced with a different kernel config/compiler state than the running kernel.
genksyms writes the CRC it computed for every exported symbol into the
kbuild .<object>.cmd file (#SYMVER lines). This script:
  1. reads the symbols imported by the built rtl8xxxu.ko,
  2. finds the kernel object that exports each one,
  3. recompiles those objects against the current tree config,
  4. rewrites the matching CRC column in Module.symvers from the fresh .cmd files.

Usage: sync_symvers.py <kernel-src> <module.ko> [cc] [jobs]
Rebuild the module afterwards.
"""
import os
import re
import subprocess
import sys

SYMVER_RE = re.compile(r"#SYMVER (\S+) (0x[0-9a-fA-F]+)")
DUMP_RE = re.compile(r"^(0x[0-9a-fA-F]+)\s+(\S+)\s*$")


def module_symbols(ko):
    res = subprocess.run(["modprobe", "--dump-modversions", ko],
                         check=True, capture_output=True, text=True)
    syms = set()
    for line in res.stdout.splitlines():
        m = DUMP_RE.match(line.strip())
        if m:
            syms.add(m.group(2))
    if "module_layout" not in syms:
        print("warning: module_layout not found in module's symbol list")
    return syms


def find_exporters(ksrc, wanted):
    sym2obj = {}
    for root, dirs, files in os.walk(ksrc):
        dirs[:] = [d for d in dirs if not d.startswith(".")]
        for name in files:
            if not (name.startswith(".") and name.endswith(".o.cmd")):
                continue
            path = os.path.join(root, name)
            try:
                with open(path, errors="ignore") as fh:
                    for line in fh:
                        m = SYMVER_RE.match(line)
                        if m and m.group(1) in wanted:
                            obj = os.path.relpath(os.path.join(root, name[1:-len(".cmd")]), ksrc)
                            sym2obj[m.group(1)] = obj
            except OSError:
                pass
    return sym2obj


def main():
    if len(sys.argv) < 3:
        sys.exit("usage: sync_symvers.py <kernel-src> <module.ko> [cc] [jobs]")
    ksrc = os.path.abspath(sys.argv[1])
    ko = os.path.abspath(sys.argv[2])
    cc = sys.argv[3] if len(sys.argv) > 3 else "gcc"
    jobs = sys.argv[4] if len(sys.argv) > 4 else str(os.cpu_count() or 1)

    if not os.path.isfile(ko):
        sys.exit(f"error: module not found: {ko}")

    needed = module_symbols(ko) - {"module_layout"}
    export_to_obj = find_exporters(ksrc, needed)
    missing = needed - export_to_obj.keys()
    if missing:
        print("warning: no exporter object found for: " + " ".join(sorted(missing)))

    objs = sorted(set(export_to_obj.values()))
    if "kernel/module/version.o" not in objs:
        objs.append("kernel/module/version.o")  # exports module_layout
    print(f"imported symbols: {len(needed)}, exporter objects: {len(objs)}")

    for obj in objs:
        d, b = os.path.split(os.path.join(ksrc, obj))
        for path in (os.path.join(d, b), os.path.join(d, "." + b + ".cmd")):
            try:
                os.remove(path)
            except FileNotFoundError:
                pass

    res = subprocess.run(["make", "-C", ksrc, f"CC={cc}", f"-j{jobs}", *objs],
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if res.returncode != 0:
        sys.stdout.write(res.stdout[-4000:])
        sys.exit(f"error: make of exporter objects failed (rc={res.returncode})")

    crcs = {}
    for obj in objs:
        d, b = os.path.split(os.path.join(ksrc, obj))
        cmd = os.path.join(d, "." + b + ".cmd")
        if not os.path.exists(cmd):
            continue
        with open(cmd, errors="ignore") as fh:
            for line in fh:
                m = SYMVER_RE.match(line)
                if m:
                    crcs[m.group(1)] = m.group(2)

    symvers = os.path.join(ksrc, "Module.symvers")
    with open(symvers) as fh:
        lines = fh.read().splitlines()
    out, changed, known = [], 0, 0
    for line in lines:
        parts = line.split("\t")
        if len(parts) >= 2 and parts[1] in crcs:
            known += 1
            if parts[0] != crcs[parts[1]]:
                parts[0] = crcs[parts[1]]
                changed += 1
                print(f"  CRC updated: {parts[1]} -> {parts[0]}")
            out.append("\t".join(parts))
        else:
            out.append(line)
    with open(symvers, "w") as fh:
        fh.write("\n".join(out) + "\n")
    print(f"Module.symvers: {known} symbols matched, {changed} CRCs updated")


if __name__ == "__main__":
    main()
