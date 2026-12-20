# src/ - Sumber VHDL

Semua file ditulis kompatibel dengan VHDL-93/2002 supaya bisa dipakai di Quartus II 13.0sp1 dan ModelSim 10.1d (compile dengan `vcom -2002`).

Setiap file hanya berisi satu baris komentar di paling atas; penjelasan rinci ada di tabel ini.

| File | Fungsi |
|---|---|
| `cordic_hyp_pkg.vhd` | Package pembantu: `shift_of(k)` (jadwal shift per stage: 1,2,3,4,4,5,..., dengan pengulangan di 4, 13, 40) dan `gain_of(n)` (gain hiperbolik `Kh`, sekitar 0,82816) |
| `cordic_hyp.vhd` | Core CORDIC hiperbolik, rotasi mode, pipeline penuh. Latency = `STAGES` clock |
| `uart_rx.vhd` | Penerima UART 8N1 dengan sampling di tengah bit. Mengeluarkan pulsa `valid` 1 clock dan `data` |
| `uart_tx.vhd` | Pengirim UART 8N1. Mengabaikan `start` saat `busy` |
| `cordic_uart_top.vhd` | Top-level: menyambungkan UART ke core, clamp input ke ±1,1 rad, LED status |

`cordic_hyp_pkg.vhd` dan `cordic_hyp.vhd` juga disalin ke [../quartus/residual](../quartus/residual) untuk menghitung e^x di softmax ResNet (`exp_cordic.vhd`). Isinya sama, hanya baris pertama (komentar fungsi file) yang berbeda. Kalau core di sini diubah, salin ulang ke sana.

## Urutan compile

Urutan harus dipatuhi karena ada dependensi package:

1. `cordic_hyp_pkg.vhd`
2. `cordic_hyp.vhd`
3. `uart_rx.vhd`, `uart_tx.vhd`
4. `cordic_uart_top.vhd`

## cordic_hyp (core)

Generic:

| Generic | Default | Arti |
|---|---|---|
| `W` | 20 | Lebar kata (bit) |
| `FRAC` | 17 | Jumlah bit pecahan |
| `STAGES` | 16 | Jumlah stage pipeline (termasuk iterasi yang diulang) |

Port:

| Port | Arah | Arti |
|---|---|---|
| `clk`, `rst` | in | Clock dan reset sinkron (aktif tinggi) |
| `in_valid` | in | Menandai `z_in` sah |
| `z_in` | in | Sudut signed, hanya sah untuk |z| < 1,118 rad |
| `out_valid` | out | Menandai keluaran sah, `STAGES` clock setelah `in_valid` |
| `cosh_out`, `sinh_out` | out | Hasil, format yang sama dengan input |

Persamaan tiap stage dengan `d = +1` kalau `z >= 0`, selain itu `d = -1`:

```
x(k+1) = x(k) + d * (y(k) >> s)
y(k+1) = y(k) + d * (x(k) >> s)
z(k+1) = z(k) - d * atanh(2^-s)
```

Nilai awal: `x0 = 1/Kh`, `y0 = 0`, `z0 = z_in`. Hasil akhir: `x = cosh(z)`, `y = sinh(z)`.

## cordic_uart_top (top-level)

Generic `CLK_HZ` (default 50.000.000) dan `BAUD` (default 115.200). Pembagi baud dihitung `CLK_HZ / BAUD`, jadi ubah `CLK_HZ` kalau clock berbeda. Protokol, pin, dan sambungan hardware ada di [README root](../README.md).
