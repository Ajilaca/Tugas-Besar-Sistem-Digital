# Sapuan frekuensi clock: softmax CORDIC

Dibuat otomatis oleh `sapuan_frekuensi.py` (jangan edit manual). Data mentah: `hasil/sapuan.csv`.


## Ringkasan

| | Nilai |
|---|---|
| Frekuensi tertinggi yang LULUS (hasil sapuan) | **60 MHz** |
| Frekuensi GAGAL pertama | **61 MHz** |
| Fmax laporan Quartus pada 50 MHz | 59.0 MHz |
| Logic element (50 MHz) | 914 |
| Jalur kritis di titik GAGAL pertama | `smx_datapath:u_dp\|i[2]` → `smx_datapath:u_dp\|x[19]` |

Clock board DE1 tetap 50 MHz, sehingga desain lulus dengan margin.


## Tabel per frekuensi

Setup/hold = slack slow model 85 C (ns). Negatif = gagal.

| MHz | Periode (ns) | Setup | Hold | Fmax | Status |
|---:|---:|---:|---:|---:|:--:|
| 50 | 20.000 | +3.050 | +0.445 | 59.0 | LULUS |
| 55 | 18.182 | +0.920 | +0.445 | 57.93 | LULUS |
| 60 | 16.667 | +0.087 | +0.445 | 60.31 | LULUS |
| 61 | 16.393 | -0.411 | +0.445 | 59.51 | GAGAL |
| 62 | 16.129 | -0.554 | +0.445 | 59.94 | GAGAL |
| 63 | 15.873 | -1.008 | +0.445 | 59.24 | GAGAL |
| 64 | 15.625 | -0.881 | +0.445 | 60.58 | GAGAL |
| 65 | 15.385 | -1.281 | +0.445 | 60.0 | GAGAL |
| 70 | 14.286 | -2.307 | +0.445 | 60.27 | GAGAL |
| 75 | 13.333 | -2.970 | +0.445 | 61.34 | GAGAL |
| 80 | 12.500 | -3.803 | +0.445 | 61.34 | GAGAL |
| 90 | 11.111 | -5.482 | +0.445 | 60.27 | GAGAL |
| 100 | 10.000 | -6.752 | +0.445 | 59.69 | GAGAL |
| 120 | 8.333 | -8.419 | +0.445 | 59.69 | GAGAL |


## Jalur kritis tiap titik

| MHz | Dari | Ke |
|---:|---|---|
| 50 | `smx_datapath:u_dp\|i[1]` | `smx_datapath:u_dp\|x[19]` |
| 55 | `smx_datapath:u_dp\|i[0]` | `smx_datapath:u_dp\|x[19]` |
| 60 | `smx_datapath:u_dp\|i[2]` | `smx_datapath:u_dp\|x[19]` |
| 61 | `smx_datapath:u_dp\|i[2]` | `smx_datapath:u_dp\|x[19]` |
| 62 | `smx_datapath:u_dp\|i[1]` | `smx_datapath:u_dp\|y[20]` |
| 63 | `smx_datapath:u_dp\|i[1]` | `smx_datapath:u_dp\|y[20]` |
| 64 | `smx_datapath:u_dp\|i[0]` | `smx_datapath:u_dp\|y[20]` |
| 65 | `smx_datapath:u_dp\|i[3]` | `smx_datapath:u_dp\|y[20]` |
| 70 | `smx_datapath:u_dp\|i[3]` | `smx_datapath:u_dp\|y[20]` |
| 75 | `smx_datapath:u_dp\|i[1]` | `smx_datapath:u_dp\|x[19]` |
| 80 | `smx_datapath:u_dp\|i[1]` | `smx_datapath:u_dp\|x[19]` |
| 90 | `smx_datapath:u_dp\|i[3]` | `smx_datapath:u_dp\|y[20]` |
| 100 | `smx_datapath:u_dp\|i[2]` | `smx_datapath:u_dp\|x[19]` |
| 120 | `smx_datapath:u_dp\|i[2]` | `smx_datapath:u_dp\|x[19]` |


## Cara membaca dan batasan

- Pin tidak di-assign (ditempatkan otomatis), constraint hanya `create_clock`, I/O tidak dikonstrain. Yang diukur hanya jalur register ke register.
- LULUS = setup dan hold slack slow model >= 0. Fitter memakai constraint sebagai target, jadi makin ketat targetnya makin keras ia berusaha; batas LULUS bisa lebih tinggi daripada Fmax yang dilaporkan di 50 MHz.
- File proyek tiap titik ada di `proyek/softmax_cordic_<MHz>/`. Buka `.qpf` di Quartus atau jalankan `quartus_sh --flow compile softmax_cordic_<MHz>` dari folder itu.
- Laporan asli Quartus tiap titik ada di `laporan/softmax_cordic_<MHz>/` (`.sta.summary`, `.sta.rpt`, `.fit.summary`).
- Ini batas analisis timing, bukan jaminan board bekerja pada frekuensi itu (clock DE1 50 MHz; lebih tinggi butuh PLL).
