#!/usr/bin/env python3
"""Full KMI CRC gate: verifies ALL 4,400 kernel symbols imported by all 1,176
vendor_dlkm / vendor / system_dlkm / vendor_boot_b .ko modules on POCO F6 (peridot).
Fails if ANY required symbol is missing OR has a mismatched CRC.
"""
import os
import sys


def main() -> int:
    if len(sys.argv) < 2:
        print(f"Usage: {sys.argv[0]} <path/to/Module.symvers> [path/to/kmi-required-symbols.txt]")
        return 2

    symvers_path = sys.argv[1]
    default_manifest = os.path.normpath(
        os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "kmi-required-symbols.txt")
    )
    manifest_path = sys.argv[2] if len(sys.argv) >= 3 else default_manifest

    required = {}
    with open(manifest_path, "r", encoding="utf-8") as f:
        for line in f:
            parts = line.strip().split()
            if len(parts) >= 2:
                required[parts[1]] = parts[0].lower()

    if not required:
        print(f"::error::Empty or invalid KMI manifest: {manifest_path}")
        return 2

    kernel_syms = {}
    with open(symvers_path, "r", encoding="utf-8", errors="ignore") as f:
        for line in f:
            parts = line.strip().split()
            if len(parts) >= 2:
                kernel_syms[parts[1]] = parts[0].lower()

    missing = []
    mismatched = []
    for sym, exp_crc in sorted(required.items()):
        act_crc = kernel_syms.get(sym)
        if act_crc is None:
            missing.append((sym, exp_crc))
        elif act_crc != exp_crc:
            mismatched.append((sym, exp_crc, act_crc))

    print(f"=== Full KMI CRC Gate ({len(required)} required symbols from 1,176 device modules) ===")
    print(f"  Exported in Module.symvers : {len(kernel_syms)}")
    print(f"  Matched                    : {len(required) - len(missing) - len(mismatched)} / {len(required)}")
    print(f"  Missing                    : {len(missing)}")
    print(f"  Mismatched                 : {len(mismatched)}")

    if missing:
        print("\n[!] MISSING SYMBOLS (first 30):")
        for sym, exp_crc in missing[:30]:
            print(f"    {sym} (expected {exp_crc})")

    if mismatched:
        print("\n[!] MISMATCHED SYMBOLS (first 30):")
        for sym, exp_crc, act_crc in mismatched[:30]:
            print(f"    {sym}: expected={exp_crc} actual={act_crc}")

    if missing or mismatched:
        print(
            f"\n::error::Full KMI CRC Gate FAILED! missing={len(missing)} mismatched={len(mismatched)}. "
            "Refusing to package bootloop-prone kernel ZIP."
        )
        return 1

    print(f"\n[+] ALL {len(required)}/{len(required)} required device module symbols match 100%! Safe to package.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
