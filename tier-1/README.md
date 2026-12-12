# Tier 1 — Vibranium KABI-Safe (`Image`-Only)

## Apa Itu Tier 1?
**Tier 1** adalah build custom kernel berbasis source resmi **Vibranium (`khargosxh18/kernel_xiaomi_sm8635`, Linux `6.1.182`)** yang **hanya menambahkan fitur-fitur yang aman terhadap KMI/KABI**.

Artinya, struktur data inti kernel (`task_struct`, `module_layout`, dll.) **tidak digeser**, sehingga:
- **Hanya perlu mem-flash `boot`** (`Image`).
- Seluruh modul `/vendor_dlkm` bawaan ROM (GPU `msm_kgsl`, display, touch, Wi-Fi `qca6750`, audio, kamera, UFS) tetap bisa dimuat normal.
- Tabel **GPU OC `1100 MHz`** bawaan ROM tetap utuh.
- Dilindungi **CRC Gate otomatis di GitHub Actions**: jika `Module.symvers` berubah dari baseline HP (`module_layout = 0xea759d7f`), build otomatis dibatalkan agar tidak menghasilkan ZIP yang bootloop.

## Daftar Fitur Tier 1
1. **Basis Terbaru:** Linux `6.1.182` (`lineage-24`, sudah membawa `sched/walt` `sched-penalty`, BBR default, fix `arm-smmu` & `qrtr`).
2. **Compiler & Optimasi:** **ThinLTO (`CONFIG_LTO_CLANG_THIN=y`)** + Neutron Clang + optimasi instruksi ARMv9 / LSE Atomics (menggantikan `LTO_NONE` di Vibranium-V18+).
3. **Storage & Shader Cache (UFS):** **ADIOS I/O Scheduler** + tuning **F2FS** (menekan stall saat membaca shader cache & aset game besar).
4. **Manajemen RAM Emulator:** **DAMON Proactive Reclaim** + **DAMON LRU-Sort** + **ZRAM Writeback** (mengurangi stutter saat penggunaan RAM mendekati batas 11 GiB).
5. **Anti-Jitter Background:** **RCU Lazy Flush (`10s → 30s`)** + **Boeffla Wakelock Blocker** (opt-in) + **CAKE Qdisc**.
6. **Root & Stealth:** **KernelSU-Next `v3.4.2`** + **SUSFS `v2.3.0`**.

## Tujuan Tier 1
Menghasilkan kernel harian & gaming yang **terbukti boot, aman, dan langsung meningkatkan kestabilan emulator** tanpa risiko merusak driver vendor ROM.
