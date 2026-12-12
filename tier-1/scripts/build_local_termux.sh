#!/data/data/com.termux/files/usr/bin/bash
# Local native aarch64 Tier-1 kernel builder (runs inside Termux proot-distro Ubuntu)
set -euo pipefail

VIBRANIUM_BRANCH="${1:-17}"
LTO_MODE="${2:-thin}"
KSUN_TAG="${3:-v3.4.2}"
JOBS="${JOBS:-6}"

BUILDER_DIR="/data/data/com.termux/files/home/peridot-kernel-builder"
OUT_STORAGE="/storage/emulated/0/#CUSTOM-KERNEL/tier-1"

echo "[*] Starting local native aarch64 Tier-1 kernel build..."
echo "    Branch : $VIBRANIUM_BRANCH | LTO: $LTO_MODE | KSUN: $KSUN_TAG | Jobs: $JOBS"

proot-distro login ubuntu \
  --bind "$BUILDER_DIR:/builder" \
  --bind "$OUT_STORAGE:/out_storage" \
  -- env PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
     CLANG_DIR=/usr \
     WORK_DIR=/root/kernel-work \
     VIBRANIUM_BRANCH="$VIBRANIUM_BRANCH" \
     KSUN_TAG="$KSUN_TAG" \
     LTO_MODE="$LTO_MODE" \
     JOBS="$JOBS" \
     bash -c '
       set -euo pipefail
       ccache -M 6G
       chmod +x /builder/tier-1/scripts/build_tier1.sh /builder/tier-1/scripts/susfs_integrate.sh /builder/tier-1/scripts/check_kmi_crc.py
       /builder/tier-1/scripts/build_tier1.sh
       cp -f /builder/dist/*.zip /out_storage/
       echo "[+] Flashable ZIP copied to /storage/emulated/0/#CUSTOM-KERNEL/tier-1/"
     '
