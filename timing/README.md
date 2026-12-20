# Sapuan frekuensi clock: CORDIC vs ResNet utuh

Dibuat otomatis oleh `sapuan_frekuensi.py` (jangan edit manual). Data mentah: `hasil/sapuan.csv`.

## Ringkasan

| | CORDIC + UART | ResNet utuh (bagian 1-11) |
|---|---|---|
| Frekuensi tertinggi yang LULUS (hasil sapuan) | **196 MHz** | **61 MHz** |
| Frekuensi GAGAL pertama | **197 MHz** | **62 MHz** |
| Fmax laporan Quartus pada 50 MHz | 143.64 MHz | 58.53 MHz |
| Logic element | 1,439 | 17,900 |
| Jalur kritis di titik GAGAL pertama | `cordic_hyp:u_cordic\|y[15][14]` → `cordic_hyp:u_cordic\|x[16][19]` | `head_top:head_u\|argmax_unit:am_u\|j_cnt[0]` → `head_top:head_u\|argmax_unit:am_u\|maxv[18]` |
| Jalur kritis di 50 MHz | `uart_rx:u_rx\|data[1]` → `clamped` | `resnet_backbone:backbone_u\|pix_base[0]` → `resnet_backbone:backbone_u\|fmap_reg:fm_u\|q[3]` |

CORDIC bisa dijalankan sekitar **3.2×** lebih cepat daripada sistem ResNet utuh. Pada clock board 50 MHz keduanya lulus.

## Tabel per frekuensi

Setup/hold = slack slow model 85 C (ns). Negatif = gagal. Tanda `-` = tidak diuji di frekuensi itu.

| MHz | Periode (ns) | CORDIC setup | CORDIC hold | CORDIC | ResNet setup | ResNet hold | ResNet |
|---:|---:|---:|---:|:--:|---:|---:|:--:|
| 50 | 20.000 | +13.038 | +0.445 | LULUS | +2.915 | +0.445 | LULUS |
| 52 | 19.231 | - | - | - | +1.946 | +0.445 | LULUS |
| 54 | 18.519 | - | - | - | +1.555 | +0.445 | LULUS |
| 56 | 17.857 | - | - | - | +1.269 | +0.445 | LULUS |
| 58 | 17.241 | - | - | - | +0.991 | +0.445 | LULUS |
| 60 | 16.667 | - | - | - | +0.822 | +0.445 | LULUS |
| 61 | 16.393 | - | - | - | +0.311 | +0.445 | LULUS |
| 62 | 16.129 | - | - | - | -0.180 | +0.445 | GAGAL |
| 63 | 15.873 | - | - | - | -0.336 | +0.445 | GAGAL |
| 64 | 15.625 | - | - | - | -0.374 | +0.445 | GAGAL |
| 65 | 15.385 | - | - | - | -0.639 | +0.445 | GAGAL |
| 70 | 14.286 | - | - | - | -1.761 | +0.445 | GAGAL |
| 80 | 12.500 | - | - | - | -3.489 | +0.445 | GAGAL |
| 100 | 10.000 | +3.042 | +0.445 | LULUS | -6.280 | +0.445 | GAGAL |
| 150 | 6.667 | +1.085 | +0.445 | LULUS | - | - | - |
| 180 | 5.556 | +0.288 | +0.445 | LULUS | - | - | - |
| 190 | 5.263 | +0.167 | +0.445 | LULUS | - | - | - |
| 196 | 5.102 | +0.006 | +0.445 | LULUS | - | - | - |
| 197 | 5.076 | -0.020 | +0.445 | GAGAL | - | - | - |
| 200 | 5.000 | -0.096 | +0.445 | GAGAL | - | - | - |

## Jalur kritis tiap titik (sistem ResNet)

| MHz | Dari | Ke |
|---:|---|---|
| 50 | `resnet_backbone:backbone_u\|pix_base[0]` | `resnet_backbone:backbone_u\|fmap_reg:fm_u\|q[3]` |
| 52 | `resnet_backbone:backbone_u\|pix_base[0]` | `resnet_backbone:backbone_u\|fmap_reg:fm_u\|q[4]` |
| 54 | `resnet_backbone:backbone_u\|pix_base[0]` | `resnet_backbone:backbone_u\|fmap_reg:fm_u\|q[3]` |
| 56 | `head_top:head_u\|argmax_unit:am_u\|j_cnt[0]` | `head_top:head_u\|argmax_unit:am_u\|maxv[21]` |
| 58 | `resnet_backbone:backbone_u\|ch_base[0]` | `resnet_backbone:backbone_u\|fmap_reg:fm_u\|q[6]` |
| 60 | `head_top:head_u\|argmax_unit:am_u\|j_cnt[0]` | `head_top:head_u\|argmax_unit:am_u\|maxv[18]` |
| 61 | `head_top:head_u\|argmax_unit:am_u\|j_cnt[0]` | `head_top:head_u\|argmax_unit:am_u\|maxv[16]` |
| 62 | `head_top:head_u\|argmax_unit:am_u\|j_cnt[0]` | `head_top:head_u\|argmax_unit:am_u\|maxv[18]` |
| 63 | `resnet_backbone:backbone_u\|pix_base[0]` | `resnet_backbone:backbone_u\|fmap_reg:fm_u\|q[2]` |
| 64 | `resnet_backbone:backbone_u\|pix_base[0]` | `resnet_backbone:backbone_u\|fmap_reg:fm_u\|q[6]` |
| 65 | `head_top:head_u\|argmax_unit:am_u\|j_cnt[1]` | `head_top:head_u\|argmax_unit:am_u\|maxv[18]` |
| 70 | `head_top:head_u\|argmax_unit:am_u\|j_cnt[0]` | `head_top:head_u\|argmax_unit:am_u\|maxv[18]` |
| 80 | `head_top:head_u\|argmax_unit:am_u\|j_cnt[1]` | `head_top:head_u\|argmax_unit:am_u\|maxv[18]` |
| 100 | `head_top:head_u\|argmax_unit:am_u\|j_cnt[0]` | `head_top:head_u\|argmax_unit:am_u\|maxv[18]` |

## Cara membaca dan batasan

- Metode sama dengan revisi `cu_<MHz>` lama di `quartus/`: pin tidak di-assign (ditempatkan otomatis), constraint hanya `create_clock`, I/O tidak dikonstrain. Yang diukur hanya jalur register ke register.
- LULUS = setup dan hold slack slow model >= 0. Fitter memakai constraint sebagai target, jadi makin ketat targetnya makin keras ia berusaha. Karena itu batas LULUS lebih tinggi daripada Fmax yang dilaporkan di 50 MHz.
- File proyek tiap titik ada di `proyek/<desain>_<MHz>/` (`.qpf`, `.qsf`, `.sdc`). Buka `.qpf`-nya di Quartus atau kompilasi dengan `quartus_sh --flow compile <desain>_<MHz>` dari folder itu. Hasil build tidak disimpan.
- Laporan asli Quartus tiap titik ada di `laporan/<desain>_<MHz>/`: `.sta.summary` (ringkasan slack), `.sta.rpt` (jalur terburuk, Fmax, dll.), `.fit.summary` (resource: LE, register, memori).
- Hasil Fitter bisa sedikit berbeda bila desain berubah. Jalankan ulang skrip setelah mengubah VHDL.
- Frekuensi lulus di sini adalah batas analisis timing, bukan jaminan board bekerja pada frekuensi itu (clock DE1 tetap 50 MHz; frekuensi lebih tinggi butuh PLL).
