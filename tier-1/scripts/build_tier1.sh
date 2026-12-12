#!/usr/bin/env bash
set -euo pipefail

BUILDER_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK_DIR="${WORK_DIR:-$HOME/kernel-work}"
KROOT="$WORK_DIR/kernel"
OUT="$WORK_DIR/out"
DIST="$BUILDER_ROOT/dist"

VIBRANIUM_REPO="${VIBRANIUM_REPO:-https://github.com/khargosxh18/kernel_xiaomi_sm8635.git}"
VIBRANIUM_BRANCH="${VIBRANIUM_BRANCH:-lineage-24}"
KSUN_REPO="https://github.com/KernelSU-Next/KernelSU-Next"
KSUN_TAG="${KSUN_TAG:-v3.4.2}"
SUSFS_REPO="https://gitlab.com/simonpunk/susfs4ksu.git"
SUSFS_BRANCH="${SUSFS_BRANCH:-gki-android14-6.1}"
SUSFS_FALLBACK_PIN="4fc9c1898ea66f51847cdbc0d1473ea4ef525a70"
LTO_MODE="${LTO_MODE:-full}"

CLANG_DIR="${CLANG_DIR:?CLANG_DIR must point to Clang root}"
export PATH="$CLANG_DIR/bin:$PATH"
export ARCH=arm64
export SUBARCH=arm64
export LLVM=1
export LLVM_IAS=1
export KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-peridot-t1}"
export KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-vibranium-ci}"

JOBS="${JOBS:-$(nproc --all)}"
WARN_FLAGS="-Wno-error -Wno-gnu-zero-variadic-macro-arguments -Wno-unused-variable -Wno-unused-function -Wno-unused-but-set-variable -Wno-misleading-indentation -Wno-format ${KCFLAGS:-}"

log() {
  printf '\033[1;34m[%s]\033[0m %s\n' "$(date -u +\%H:\%M:\%S)" "$*"
}

rm -rf "$WORK_DIR" "$DIST"
mkdir -p "$WORK_DIR" "$OUT" "$DIST"

log "Cloning Vibranium kernel ($VIBRANIUM_REPO @ $VIBRANIUM_BRANCH)..."
git clone --depth=1 --branch "$VIBRANIUM_BRANCH" "$VIBRANIUM_REPO" "$KROOT"
cd "$KROOT"
KVER=$(awk -F= '/^VERSION|^PATCHLEVEL|^SUBLEVEL/ {gsub(/ /,"",$2); printf "%s.", $2}' Makefile | sed 's/\.$//')
log "Kernel base version: $KVER"

# Fix OpenSSL 3.0 undeclared 'key_pass' on Ubuntu 24.04+
if [[ -f "$KROOT/certs/extract-cert.c" ]]; then
  sed -i '/static.*key_pass/d' "$KROOT/certs/extract-cert.c"
  sed -i '1i __attribute__((unused)) static const char *key_pass;' "$KROOT/certs/extract-cert.c"
fi

# Fix glibc 2.43 C23 const-preserving strchr() in libbpf.c (Ubuntu 26.04 host)
if [[ -f "$KROOT/tools/lib/bpf/libbpf.c" ]]; then
  sed -i 's/next_path = strchr(s, '\'':'\'');/next_path = (char *)strchr(s, '\'':'\'');/g' "$KROOT/tools/lib/bpf/libbpf.c"
fi

# Integrate KernelSU-Next + SUSFS
KSUN_DIR="$KROOT/KernelSU-Next"
S4K_DIR="$KROOT/susfs4ksu"

log "Cloning KernelSU-Next ($KSUN_TAG)..."
git clone --depth=1 --branch "$KSUN_TAG" "$KSUN_REPO" "$KSUN_DIR" || {
  log "Tag $KSUN_TAG failed; falling back to v3.3.0..."
  git clone --depth=1 --branch "v3.3.0" "$KSUN_REPO" "$KSUN_DIR"
}
rm -rf "$KROOT/drivers/kernelsu"
ln -sfn "$KSUN_DIR/kernel" "$KROOT/drivers/kernelsu"
grep -q "kernelsu" "$KROOT/drivers/Makefile" || printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$KROOT/drivers/Makefile"
grep -q "drivers/kernelsu/Kconfig" "$KROOT/drivers/Kconfig" || sed -i '/^endmenu/i source "drivers/kernelsu/Kconfig"' "$KROOT/drivers/Kconfig"

log "Fetching susfs4ksu ($SUSFS_BRANCH)..."
git clone --depth=1 --branch "$SUSFS_BRANCH" "$SUSFS_REPO" "$S4K_DIR" || {
  mkdir -p "$S4K_DIR"
  git -C "$S4K_DIR" init -q
  git -C "$S4K_DIR" remote add origin "$SUSFS_REPO"
  git -C "$S4K_DIR" fetch --depth=1 origin "$SUSFS_FALLBACK_PIN"
  git -C "$S4K_DIR" checkout -q FETCH_HEAD
}

chmod +x "$BUILDER_ROOT/tier-1/scripts/susfs_integrate.sh"
if ! "$BUILDER_ROOT/tier-1/scripts/susfs_integrate.sh" "$KSUN_DIR" "$S4K_DIR" "$KROOT"; then
  log "Latest SuSFS conflicted; falling back to tested pin ($SUSFS_FALLBACK_PIN)..."
  git -C "$KSUN_DIR" checkout -- . || true
  rm -rf "$S4K_DIR"
  mkdir -p "$S4K_DIR"
  git -C "$S4K_DIR" init -q
  git -C "$S4K_DIR" remote add origin "$SUSFS_REPO"
  git -C "$S4K_DIR" fetch --depth=1 origin "$SUSFS_FALLBACK_PIN"
  git -C "$S4K_DIR" checkout -q FETCH_HEAD
  "$BUILDER_ROOT/tier-1/scripts/susfs_integrate.sh" "$KSUN_DIR" "$S4K_DIR" "$KROOT"
fi

if [[ -f "$KSUN_DIR/kernel/selinux/selinux.c" ]]; then
  sed -i 's/^int ksu_handle_/__weak int ksu_handle_/g; s/^void ksu_handle_/__weak void ksu_handle_/g; s/^bool ksu_handle_/__weak bool ksu_handle_/g' "$KSUN_DIR/kernel/selinux/selinux.c" || true
fi

# Generate matching __weak stubs if fs/exec.c references missing ksu_* symbols
python3 - "$KROOT" "$KSUN_DIR" << 'PYEOF'
import os, re, sys
root_dir, ksun_dir = sys.argv[1], sys.argv[2]
ksun_defined = set()
for dp, _, fns in os.walk(os.path.join(ksun_dir, "kernel")):
    for fn in fns:
        if fn.endswith((".c", ".h")):
            txt = open(os.path.join(dp, fn), "r", encoding="utf-8", errors="ignore").read()
            for m in re.finditer(r'\b(ksu_[a-zA-Z0-9_]+)\s*\(', txt):
                ksun_defined.add(m.group(1))
exec_c = os.path.join(root_dir, "fs", "exec.c")
if os.path.isfile(exec_c):
    content = open(exec_c, "r", encoding="utf-8", errors="ignore").read()
    stubs = []
    seen = set()
    for m in re.finditer(r'extern\s+([a-zA-Z0-9_\s\*]+?)\s+(ksu_[a-zA-Z0-9_]+)\s*\(([^;)]*)\)\s*;', content):
        ret_type, fn_name, raw_args = m.group(1).strip(), m.group(2).strip(), m.group(3).strip()
        if fn_name in ksun_defined or fn_name in seen:
            continue
        seen.add(fn_name)
        ret_stmt = "" if ret_type == "void" else "return 0;"
        stubs.append(f"__weak {ret_type} {fn_name}({raw_args}) {{ {ret_stmt} }}\n")
    if stubs:
        print(f"[+] Added __weak stubs for: {sorted(seen)}")
        content = content.rstrip() + "\n\n/* Fallback stubs for KernelSU-Next v3.4+ / SUSFS */\n" + "".join(stubs)
        open(exec_c, "w", encoding="utf-8").write(content)
PYEOF

# Generate Vibranium base defconfig + merge vendor fragments
log "Generating Vibranium base defconfig..."
make O="$OUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 gki_defconfig

for frag in \
  "$KROOT/arch/arm64/configs/vendor/pineapple_GKI.config" \
  "$KROOT/arch/arm64/configs/vendor/peridot_GKI.config" \
  "$KROOT/arch/arm64/configs/peridot_GKI.config"; do
  if [[ -f "$frag" ]]; then
    log "Merging fragment: $frag"
    ARCH=arm64 "$KROOT/scripts/kconfig/merge_config.sh" -m -O "$OUT" "$OUT/.config" "$frag"
  fi
done

log "Applying Vibranium KMI-safe Tier 1 config (LTO=$LTO_MODE)..."
./scripts/config --file "$OUT/.config" \
  --set-str LOCALVERSION "-Vibranium-T1-KSUN" \
  -d LOCALVERSION_AUTO \
  -d WERROR \
  -e KPROBES \
  -e HAVE_KPROBES \
  -e KPROBE_EVENTS \
  -e KSU \
  -e KSU_SUSFS \
  -e KSU_SUSFS_SUS_PATH \
  -e KSU_SUSFS_SUS_MOUNT \
  -e KSU_SUSFS_AUTO_ADD_SUS_KSU_DEFAULT_MOUNT \
  -e KSU_SUSFS_AUTO_ADD_SUS_BIND_MOUNT \
  -e KSU_SUSFS_SUS_KSTAT \
  -e KSU_SUSFS_TRY_UMOUNT \
  -e KSU_SUSFS_AUTO_ADD_TRY_UMOUNT_FOR_BIND_MOUNT \
  -e KSU_SUSFS_SPOOF_UNAME \
  -e KSU_SUSFS_ENABLE_LOG \
  -e KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS \
  -e KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG \
  -e KSU_SUSFS_OPEN_REDIRECT \
  -d KSU_SUSFS_SUS_SU \
  --set-val UCLAMP_BUCKETS_COUNT 20 \
  -d TASK_DELAY_ACCT \
  -d CFS_BANDWIDTH \
  -d RT_GROUP_SCHED \
  -d CGROUP_PIDS \
  -d CGROUP_DEVICE \
  -d CGROUP_PERF \
  -d CGROUP_MISC \
  -d USER_NS \
  -d RSEQ \
  -d SCHED_CLUSTER \
  -e SCHED_MC \
  -e SCHED_HRTICK \
  -e RT_SOFTIRQ_AWARE_SCHED \
  -e RCU_BOOST \
  -e RCU_LAZY \
  -e RCU_LAZY_DEFAULT_OFF \
  -e BOEFFLA_WL_BLOCKER \
  -e DAMON \
  -e DAMON_VADDR \
  -e DAMON_PADDR \
  -e DAMON_SYSFS \
  -e DAMON_RECLAIM \
  -e DAMON_LRU_SORT \
  -e ZRAM_WRITEBACK \
  -e NET_SCH_CAKE \
  -e TCP_CONG_ADVANCED \
  -e TCP_CONG_BBR \
  -e DEFAULT_BBR \
  --set-str DEFAULT_TCP_CONG "bbr" \
  -e UNWIND_TABLES \
  -e UNWIND_PATCH_PAC_INTO_SCS \
  -e DYNAMIC_SCS \
  -d HZ_100 \
  -e HZ_250 \
  -d HZ_300 \
  -d HZ_1000 \
  --set-val HZ 250 \
  -e CFI_CLANG \
  -d MODULE_SIG_ALL \
  -e MODULE_SIG_SHA256 \
  -d MODULE_SIG_SHA512 \
  --set-str MODULE_SIG_HASH "sha256" \
  -m MI_HARDWARE_ID \
  -m RFKILL \
  -m CFG80211 \
  -e NL80211_TESTMODE \
  -e CFG80211_REQUIRE_SIGNED_REGDB \
  -e CFG80211_USE_KERNEL_REGDB_KEYS \
  -e CFG80211_DEFAULT_PS \
  -d CFG80211_CRDA_SUPPORT \
  -d CFG80211_WEXT \
  -m MAC80211

if [[ "$LTO_MODE" == "thin" ]]; then
  ./scripts/config --file "$OUT/.config" -d LTO_NONE -d LTO_CLANG_FULL -e LTO -e LTO_CLANG -e LTO_CLANG_THIN
else
  ./scripts/config --file "$OUT/.config" -d LTO_NONE -d LTO_CLANG_THIN -e LTO -e LTO_CLANG -e LTO_CLANG_FULL
fi

make O="$OUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 olddefconfig

log "Building Kernel Image & Modules (jobs=$JOBS)..."
if ! make -j"$JOBS" O="$OUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
  CC="ccache clang" HOSTCC="ccache clang" HOSTCXX="ccache clang++" \
  KBUILD_MODPOST_WARN=1 \
  KCFLAGS="$WARN_FLAGS" \
  Image modules 2>&1 | tee "$OUT/build.log"; then
  echo "::error::Kernel build failed!"
  grep -n -C 5 -E "(error:|fatal error:|undefined symbol|ld\.lld: error:)" "$OUT/build.log" || true
  exit 1
fi

IMG="$OUT/arch/arm64/boot/Image"
cp -f "$OUT/Module.symvers" "$DIST/Module.symvers-tier1"
cp -f "$OUT/.config" "$DIST/config-tier1"
cp -f "$OUT/build.log" "$DIST/build.log"

# STRICT KMI CRC GATE before packaging
log "Running strict KMI CRC gate..."
python3 "$BUILDER_ROOT/tier-1/scripts/check_kmi_crc.py" "$OUT/Module.symvers"

# Package AnyKernel3 flashable ZIP (Image-only onto boot)
log "Packaging AnyKernel3 flashable ZIP..."
AK3="$WORK_DIR/AnyKernel3"
git clone --depth=1 https://github.com/osm0sis/AnyKernel3.git "$AK3"
rm -rf "$AK3/.git" "$AK3/README.md" "$AK3/modules" "$AK3/patch" "$AK3/ramdisk"
cp -f "$IMG" "$AK3/Image"

cat > "$AK3/anykernel.sh" << EOF
### AnyKernel3 Ramdisk Mod Script
properties() { '
kernel.string=Vibranium-Tier1 // SM8635 ($KVER + KSUN $KSUN_TAG + SUSFS)
do.devicecheck=1
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
device.name1=peridot
device.name2=POCO F6
device.name3=Redmi Turbo 3
supported.versions=14-17
supported.patchlevels=
supported.vendorpatchlevels=
'; }

block=/dev/block/by-name/boot;
is_slot_device=1;
ramdisk_compression=auto;
patch_vbmeta_flag=auto;
no_block_display=false;

. tools/ak3-core.sh;

ui_print "================================================";
ui_print "  Vibranium Tier-1 // POCO F6 (peridot/SM8635)  ";
ui_print "  Kernel : $KVER | LTO: $LTO_MODE               ";
ui_print "  Root   : KernelSU-Next $KSUN_TAG + SUSFS      ";
ui_print "  KMI    : CRC-Verified (0xea759d7f)            ";
ui_print "================================================";

split_boot;
flash_boot;
EOF

DATE_TAG="$(date -u +%Y%m%d-%H%M)"
ZIP_NAME="Vibranium-Tier1-${KVER}-KSUN-${KSUN_TAG}-SUSFS-${DATE_TAG}.zip"
(cd "$AK3" && zip -r9 "$DIST/$ZIP_NAME" ./* >/dev/null)
log "Flashable ZIP ready: $DIST/$ZIP_NAME"
