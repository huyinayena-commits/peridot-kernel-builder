#!/usr/bin/env python3
"""Strict KMI CRC gate for POCO F6 (peridot / SM8635) Vibranium vendor_dlkm."""
import sys

REQUIRED_CRCS = {
    "module_layout": "0xea759d7f",
    "__put_task_struct": "0x950c847f",
    "wake_up_process": "0x00757063",
    "_printk": "0x92997ed8",
    "__kmalloc": "0xeb233a45",
}


def main() -> int:
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <path/to/Module.symvers>")
        return 2

    symvers_path = sys.argv[1]
    found = {}
    with open(symvers_path, "r", encoding="utf-8", errors="ignore") as f:
        for line in f:
            parts = line.strip().split()
            if len(parts) >= 2 and parts[1] in REQUIRED_CRCS:
                found[parts[1]] = parts[0].lower()

    failed = False
    print("=== KMI CRC Gate (POCO F6 Vibranium vendor_dlkm) ===")
    for sym, expected in REQUIRED_CRCS.items():
        actual = found.get(sym, "MISSING")
        ok = actual == expected
        status = "OK" if ok else "MISMATCH"
        print(f"  {sym:20s} expected={expected}  actual={actual:10s}  [{status}]")
        if not ok:
            failed = True

    if failed:
        print("\n::error::KMI CRC MISMATCH! Refusing to package bootloop-prone kernel ZIP.")
        return 1

    print("\n[+] All critical Vibranium KMI CRCs match 100%! Safe to package.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
