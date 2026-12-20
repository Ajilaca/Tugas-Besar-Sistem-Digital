# quartus/ - Project Quartus II 13.0sp1

Project sintesis, fitting, dan analisis timing untuk **EP2C20F484C7** (Cyclone II, Terasic DE1). Quartus II 13.0sp1 Web Edition dipakai karena versi terakhir yang mendukung Cyclone II. Nama part dengan akhiran `N` (`EP2C20F484C7N`) ditolak Quartus 13 ("Part name is invalid"), jadi tetap pakai `EP2C20F484C7`.

## Revisi (project)

Tiap revisi terdiri dari tiga file: `.qpf` (project), `.qsf` (setting dan pin), `.sdc` (constraint clock).

| Revisi | Top-level | Clock constraint | Output |
|---|---|---|---|
| `cordic_hyp` | `cordic_hyp` (core saja, 64 pin otomatis) | 50 MHz | `output/` |
| `cordic_uart_top` | `cordic_uart_top` (core + UART, pin DE1 sudah di-assign) | 50 MHz | `output_uart/` |
| [`residual/input_board`](residual/) | `input_board_top` (Tiny ResNet-8 utuh, bagian 1-11, switch dan 7-segment DE1) | 50 MHz | `residual/output_input/` |

Revisi `input_board` adalah sistem utama tugas besar dan ada di subfolder [residual/](residual/). Arsitektur, cara pakai, resource (18.094 LE, 96 %, tanpa M4K), dan timing-nya dijelaskan di [residual/README.md](residual/README.md). Tabel di bawah hanya untuk revisi CORDIC.

Revisi `cu_<MHz>` (clock 50 sampai 200 MHz) dulu dipakai untuk mencari frekuensi maksimum dan di-compile sebelum pin DE1 di-assign, jadi pin-nya ditempatkan otomatis oleh Fitter. File revisinya sudah dihapus agar folder rapi. Hasilnya tetap ada di tabel di bawah, dan sapuan bisa diulang dengan `timing/sapuan_frekuensi.py` (lihat `timing/README.md`). Untuk program yang dipakai di board, gunakan revisi `cordic_uart_top`.

`cordic_uart_top.qws` adalah file workspace dari Quartus GUI (tata letak jendela), bukan setting desain.

## Isi folder output

| Folder | Isi |
|---|---|
| `output/`, `output_uart/`, `out_<MHz>/` | Report (`*.fit.rpt`, `*.sta.rpt`, `*.map.rpt`, `*.flow.rpt`, `*.pin`, ringkasan `*.summary`) dan file program `.sof` |
| `db/`, `incremental_db/` | Database internal Quartus, dibuat otomatis |

Semua folder ini dihasilkan Quartus dan aman dihapus (bisa dibuat ulang dengan compile). File yang menjadi sumber kebenaran adalah `.qpf`, `.qsf`, dan `.sdc`.

File program siap pakai untuk board: `output_uart/cordic_uart_top.sof`.

## Pin assignment (`cordic_uart_top.qsf`)

| Sinyal | Pin | Fungsi di DE1 |
|---|---|---|
| `clk` | PIN_L1 | CLOCK_50 |
| `rst_n` | PIN_R22 | KEY[0] |
| `uart_rx` | PIN_A13 | GPIO_0[0], header JP1 pin 1 |
| `uart_tx` | PIN_B13 | GPIO_0[1], header JP1 pin 2 |
| `led[0]` | PIN_R20 | LEDR[0] |
| `led[1]` | PIN_R19 | LEDR[1] |

Standar I/O: 3.3-V LVTTL. Kalau memakai board lain, ganti pin-pin ini sesuai manual board.

## Perintah

Compile penuh (synthesis, fit, assemble, timing):
```bash
/data/altera_lite/launch_quartus13.sh quartus_sh --flow compile cordic_uart_top
```

Buat revisi baru untuk frekuensi lain (contoh 175 MHz, periode 5,714 ns):
```bash
m=175; p=5.714
echo "create_clock -name clk -period $p [get_ports clk]" > cu_$m.sdc
sed -e "s/cordic_uart_top.sdc/cu_$m.sdc/" -e "s/output_uart/out_$m/" cordic_uart_top.qsf > cu_$m.qsf
echo "PROJECT_REVISION = \"cu_$m\"" > cu_$m.qpf
/data/altera_lite/launch_quartus13.sh quartus_sh --flow compile cu_$m
```

Program FPGA lewat USB-Blaster (switch RUN/PROG di DE1 ke RUN; hasil hilang saat board dimatikan):
```bash
/data/altera_lite/launch_quartus13.sh quartus_pgm -c USB-Blaster -m jtag -o "p;output_uart/cordic_uart_top.sof"
```

Buka GUI:
```bash
/data/altera_lite/launch_quartus13.sh cordic_uart_top.qpf
```

Pastikan `jtagconfig` melihat `USB-Blaster` dan `EP2C(15|20)` sebelum memprogram. Akses USB-Blaster tanpa sudo butuh udev rule `/etc/udev/rules.d/51-usbblaster.rules` (VID `09fb`, PID `6001`).

## Hasil compile

Dibaca dari report di folder ini. Slack di bawah memakai slow model kecuali disebut lain.

| Revisi | Periode (ns) | LE | Register | Pin | Setup slack (ns) | Setup fast (ns) | Hold (ns) | Fmax dilaporkan |
|---|---|---|---|---|---|---|---|---|
| `cordic_hyp` | 20,000 | 1.180 | 844 | 64 | +13,832 | +17,490 | +0,611 | 162,13 MHz |
| `cordic_uart_top` | 20,000 | 1.439 | 962 | 6 | +13,186 | +17,507 | +0,445 | 146,76 MHz |
| `cu_50` | 20,000 | 1.439 | 962 | 6 | +13,038 | +17,243 | +0,445 | 143,64 MHz |
| `cu_100` | 10,000 | 1.439 | 962 | 6 | +3,042 | +7,336 | +0,445 | 143,72 MHz |
| `cu_140` | 7,143 | 1.441 | 962 | 6 | +0,822 | +4,790 | +0,445 | 158,20 MHz |
| `cu_150` | 6,667 | 1.441 | 962 | 6 | +1,085 | +4,454 | +0,445 | 179,15 MHz |
| `cu_160` | 6,250 | 1.450 | 962 | 6 | +0,700 | +4,039 | +0,445 | 180,18 MHz |
| `cu_170` | 5,882 | 1.443 | 962 | 6 | +0,613 | +3,756 | +0,445 | 189,79 MHz |
| `cu_180` | 5,556 | 1.441 | 962 | 6 | +0,288 | +3,453 | +0,445 | 189,83 MHz |
| `cu_190` | 5,263 | 1.441 | 962 | 6 | +0,167 | +3,180 | +0,445 | 196,23 MHz |
| `cu_195` | 5,128 | 1.441 | 962 | 6 | +0,032 | +3,045 | +0,445 | 196,23 MHz |
| `cu_196` | 5,102 | 1.441 | 962 | 6 | +0,006 | +3,019 | +0,445 | 196,23 MHz |
| `cu_197` | 5,076 | 1.441 | 962 | 6 | **-0,020** | +2,993 | +0,445 | 196,23 MHz |
| `cu_200` | 5,000 | 1.441 | 962 | 6 | **-0,096** | +2,917 | +0,445 | 196,23 MHz |

Frekuensi maksimum yang lulus: 196 MHz (slack +0,006 ns). Gagal mulai 197 MHz. Margin sangat tipis di 180 MHz ke atas, jadi untuk pemakaian nyata pilih 150 sampai 160 MHz. Yang diukur hanya jalur register ke register, dan I/O timing tidak dikonstrain. Ringkasan lengkap dan catatan ada di [README root](../README.md#hasil-compile).
