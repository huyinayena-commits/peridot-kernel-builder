# Tier 2 — Vibranium Full Custom (`Image` + `vendor_dlkm` + `dtbo`)

## Apa Itu Tier 2?
**Tier 2** adalah tahap lanjutan yang menambahkan modifikasi mendalam pada **scheduler inti, timer kernel, dan device tree (`dtbo`)**.

Karena perubahan seperti **BORE Scheduler** dan **`CONFIG_HZ=300`** dapat menggeser struktur kernel dan CRC simbol (`module_layout`, `__put_task_struct`, `wake_up_process`), kernel Tier 2 **tidak bisa** dipasang sebagai `Image`-only di atas `vendor_dlkm` lama. Seluruh modul vendor harus ikut di-build ulang dari **`khargosxh18/kernel_xiaomi_sm8635-modules`** agar 100% serasi dengan kernel barunya.

## Daftar Fitur Tambahan Tier 2 (di atas Tier 1)
1. **BORE Scheduler (Burst-Oriented Response Enhancer):**
   - Menjaga *frame pacing* lebih rata saat emulator mengalami lonjakan beban CPU mendadak (kompilasi shader, thread render, audio).
2. **`CONFIG_HZ=300`:**
   - Meningkatkan resolusi tick scheduler dari `250 Hz` menjadi `300 Hz` untuk responsivitas lebih cepat tanpa overhead daya berlebih.
3. **Full Rebuild `vendor_dlkm` (`khargosxh18/kernel_xiaomi_sm8635-modules`):**
   - Membangun ulang seluruh modul kernel vendor (`msm_kgsl`, `qca_cld3_qca6750`, audio, display, touch, SMMU, UFS) agar cocok dengan KMI baru.
4. **Tuning `dtbo` (`khargosxh18/kernel_xiaomi_sm8635-devicetrees` — Opsional):**
   - Penyesuaian batas thermal GPU/BCL dan kurva tegangan (*undervolt*) untuk clock GPU `1100 MHz` agar lebih tahan lama sebelum menyentuh batas panas.

## Catatan Risiko & Syarat Wajib
- Wajib punya **backup penuh** (`boot_b.img`, `vendor_boot_b.img`, `dtbo_b.img`, `vendor_dlkm`) serta akses recovery/fastboot sebelum mencoba Tier 2.
- Disarankan dikerjakan **setelah Tier 1 selesai diuji** dan terbukti stabil.
