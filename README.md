# Custom Kernel Project — POCO F6 (`peridot` / SM8635)

Dokumentasi rencana build custom kernel berbasis **Vibranium (`khargosxh18/kernel_xiaomi_sm8635`, Linux `6.1.182`)** untuk ROM **LineageOS-Ext 24.0 (Android 17)**, difokuskan pada kestabilan performa emulator berat (**Peanuts Native** / Switch / PC emulator).

## Baseline Perangkat & KMI (Wajib Cocok)
- **Perangkat:** POCO F6 (`24069PC21G` / `peridot`, Snapdragon 8s Gen 3 / `SM8635`)
- **ROM:** `LineageOS-Ext 24.0` (`24.0-Ext-BETA-Community-peridot-Vanilla-20260831-1239`)
- **Kernel Stok ROM:** `6.1.174-Vibranium-V18+` (GPU OC hingga `1100 MHz`)
- **Slot Aktif:** `_b` (`boot_b`, `dtbo_b`, `vendor_boot_b`)
- **CRC Simbol Kritis `vendor_dlkm`:**
  - `module_layout` = `0xea759d7f`
  - `__put_task_struct` = `0x950c847f`
  - `wake_up_process` = `0x00757063`

---

## Perbedaan Tier 1 vs Tier 2

| Aspek | **Tier 1 (`tier-1/`)** | **Tier 2 (`tier-2/`)** |
| :--- | :--- | :--- |
| **Konsep Utama** | **KABI-Safe / Image-Only** (menjaga CRC simbol kernel tetap cocok dengan `vendor_dlkm` bawaan ROM) | **Full Build / Agresif** (mengubah scheduler & timer inti, sehingga wajib membangun ulang `vendor_dlkm` sekaligus) |
| **Partisi yang Di-flash** | Hanya **`boot`** (`Image`) | **`boot`** + **`vendor_dlkm`** *(dan opsional `dtbo`)* |
| **Risiko Bootloop** | **Sangat rendah** (dilindungi pengecekan otomatis CRC `Module.symvers` sebelum ZIP dirilis) | **Sedang–Tinggi** (harus memastikan seluruh driver display, touch, Wi-Fi, GPU, audio, kamera cocok dengan userspace Android 17) |
| **GPU OC `1100 MHz`** | Tetap aktif otomatis dari `dtbo` & `vendor_dlkm` bawaan ROM | Bisa dikustomisasi lebih lanjut (kurva thermal/tegangan/BCL di `dtbo`) |
| **Fokus Fitur** | ThinLTO, ADIOS I/O, DAMON Reclaim + LRU-Sort, ZRAM Writeback, RCU Lazy Flush, CAKE, Boeffla Wakelock Blocker, KSUN `v3.4.2` + SUSFS `v2.3.0` | Semua fitur Tier 1 **+** BORE Scheduler, `CONFIG_HZ=300`, dan tuning `dtbo` (GPU UV/thermal/BCL) |
| **Rekomendasi** | **Tahap 1 (Mulai dari sini)** — bangun dulu versi yang 100% terbukti boot dan stabil | **Tahap 2 (Lanjutan)** — hanya jika hasil Tier 1 masih dirasa kurang untuk kestabilan emulator |

Detail lengkap masing-masing tahap ada di `tier-1/README.md` dan `tier-2/README.md`.
