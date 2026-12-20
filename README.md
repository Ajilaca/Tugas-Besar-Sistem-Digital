# Tugas Besar Sistem Digital EL2002: Tiny ResNet-8 MNIST di FPGA DE1

Pengenal angka tulisan tangan (MNIST) berbasis jaringan saraf **Tiny ResNet-8**, ditulis seluruhnya dalam **VHDL** dan berjalan di board **Terasic DE1 (Cyclone II EP2C20F484C7)**. Gambar 10×10 piksel hitam-putih dimasukkan lewat 10 switch fisik, satu baris per tekan tombol. Board menampilkan digit hasil prediksi dan persen keyakinannya (2 digit) di 7-segment.

## Ringkasan sistem

```
10 switch + KEY1 ─► input_loader ─► resnet_backbone (bagian 1-8) ─► head_top (bagian 9-11) ─► 7-segment
                    gambar 100 bit   3 stage, masing-masing          FC 16→10, argmax,         digit + persen
                                     FSM + datapath, GAP             softmax dengan CORDIC
```

| Bagian | Isi |
|---|---|
| 1 | conv1 1→4 channel, 3×3, ReLU |
| 2-7 | 3 residual block (4→4, 4→8, 8→16 channel; block 2 dan 3 dengan stride 2 dan shortcut 1×1) |
| 8 | Global Average Pooling |
| 9 | Fully connected 16→10 |
| 10 | Softmax, e^x dihitung dengan CORDIC hiperbolik |
| 11 | Prediksi akhir (argmax) |

Batasan desain:

- Semua hardware ditulis dalam VHDL.
- Penjumlahan memakai full adder dan ripple carry adder buatan sendiri.
- Tidak memakai blok memori M4K dan tidak memakai embedded multiplier. Bobot berupa konstanta logika dan feature map berupa register.
- Input dari switch fisik board DE1.
- Persen keyakinan ditampilkan 2 digit.
- e^x pada softmax wajib dihitung dengan CORDIC.

## Hasil utama

| | Nilai |
|---|---|
| Logic element | 18.094 / 18.752 (96 %) |
| Memory bits (M4K) | 0 |
| Embedded multiplier | 0 |
| Setup / hold slack di 50 MHz | +2,195 ns / +0,445 ns |
| Waktu satu inferensi | sekitar 8 ms (terburuk 8,9 ms) |
| Akurasi MNIST, 10.000 gambar uji, model bit-exact | 76,73 % |
| Simulasi ModelSim | Keluaran VHDL bit-exact dengan model Python |

Akurasi dibatasi oleh model, bukan hardware: model dilatih dengan gambar abu-abu, sedangkan board memakai gambar biner. Model float dengan input biner juga hanya 77,25 %. Rinciannya ada di [training/tiny_resnet8/README.md](training/tiny_resnet8/README.md).

## Peta folder

| Folder | Isi | README |
|---|---|---|
| [quartus/residual/](quartus/residual/) | **Sistem utama**: VHDL Tiny ResNet-8 (bagian 1-11), project Quartus `input_board`, file `.sof` untuk board | [README](quartus/residual/README.md) |
| [quartus/residual/tb/](quartus/residual/tb/) | Testbench ModelSim dan test vector | [README](quartus/residual/tb/README.md) |
| [training/](training/) | Model PyTorch, training, ekspor bobot, sampel gambar | [README](training/README.md) |
| [training/tiny_resnet8/](training/tiny_resnet8/) | Model integer bit-exact, generator VHDL, pengukur akurasi MNIST | [README](training/tiny_resnet8/README.md) |
| [training/samples/](training/samples/) | 30 gambar contoh 10×10 untuk dimasukkan lewat switch | [README](training/samples/README.md) |
| [timing/](timing/) | Sapuan frekuensi clock: CORDIC vs ResNet utuh | [README](timing/README.md) |
| [src/](src/), [tb/](tb/) | Core CORDIC hiperbolik + UART dan testbench-nya | lihat [bagian CORDIC](#cordic-hiperbolik-modul-ex-untuk-softmax) |
| [quartus/](quartus/) | Project Quartus revisi CORDIC | [README](quartus/README.md) |

Setiap file VHDL di `quartus/` dan `src/` hanya berisi satu baris komentar di paling atas yang menyebut fungsinya. Penjelasan rinci ada di README folder masing-masing.

## Mulai cepat

Program board dengan file yang sudah jadi (switch RUN/PROG di posisi RUN):

```bash
cd quartus/residual
/data/altera_lite/launch_quartus13.sh quartus_pgm -c USB-Blaster -m jtag -o "p;output_input/input_board.sof"
```

Masukkan gambar dengan SW9..SW0 lalu tekan KEY1, ulangi untuk 10 baris. Hasilnya: HEX1 = digit, HEX3..HEX2 = persen. Detail kontrol ada di [quartus/residual/README.md](quartus/residual/README.md#cara-pakai-di-board).

Uji tanpa board (ModelSim menjalankan sistem yang sama dengan board):

```bash
export PATH=/data/altera_lite/modelsim_13.0sp1/modelsim_ase/bin:$PATH
cd quartus/residual/tb
python3 uji_sampel.py        # tempel gambar 10x10; hasil + waveform PNG di folder hasil/
```

Compile ulang dan buat ulang konstanta dari bobot:

```bash
cd training/tiny_resnet8 && python3 gen_head_vhdl.py && python3 gen_backbone_vhdl.py
cd ../../quartus/residual && /data/altera_lite/launch_quartus13.sh quartus_sh --flow compile input_board
```

---

## CORDIC hiperbolik (modul e^x untuk softmax)

Bagian ini mendokumentasikan core CORDIC yang dikerjakan lebih dulu sebagai modul tersendiri, lalu dipakai `exp_cordic` di softmax ResNet. Core CORDIC hiperbolik mode rotasi berbentuk pipeline. Input berupa sudut `z`, keluarannya `cosh(z)` dan `sinh(z)`. Nilai `exp(z)` didapat dari `cosh + sinh`. Core dibungkus UART (115200, 8N1) supaya bisa dipakai dari PC lewat adapter USB-TTL.

### Folder CORDIC

| Path | Isi | README |
|---|---|---|
| [src/](src/) | Sumber VHDL: core CORDIC, UART, dan top-level | [src/README.md](src/README.md) |
| [tb/](tb/) | Testbench VHDL untuk simulasi | [tb/README.md](tb/README.md) |
| [quartus/](quartus/) | Project Quartus II 13.0sp1 untuk sintesis, fitting, dan timing | [quartus/README.md](quartus/README.md) |
| [host_cordic.py](host_cordic.py) | Skrip Python di sisi PC untuk mengirim sudut dan membaca hasil | (lihat bagian "Cara pakai") |

### Spesifikasi desain

- **Algoritma:** CORDIC hiperbolik, mode rotasi, 16 stage pipeline (latency 16 clock). Iterasi ke-4 diulang agar konvergen (iterasi ke-13 dan ke-40 juga diulang kalau stage-nya sampai situ).
- **Format angka core:** 20 bit signed, 17 bit pecahan (Q3.17). Diubah lewat generic `W` dan `FRAC`.
- **Gain:** `x0 = 1/Kh` (sekitar 1,2075) dihitung otomatis dari jumlah stage, begitu juga konstanta atanh.
- **Batas input:** |z| < 1,118 rad (batas konvergensi). Top-level UART membatasi (clamp) input ke ±1,1 rad.

#### Protokol UART

| Arah | Isi |
|---|---|
| PC ke FPGA | 2 byte: `z` signed Q2.14, MSB dulu |
| FPGA ke PC | 4 byte: `cosh` (MSB, LSB), `sinh` (MSB, LSB), signed Q2.14 |

Byte yang masuk saat FPGA masih menghitung atau mengirim diabaikan, jadi host harus menunggu 4 byte balasan sebelum mengirim lagi. LEDR[0] berganti status tiap permintaan selesai, LEDR[1] menyala kalau input di-clamp.

#### Pin DE1

Sumber: DE1 User Manual (tabel pin dan Figure 4.10).

| Sinyal | Pin FPGA | Keterangan |
|---|---|---|
| `clk` | PIN_L1 | CLOCK_50 |
| `rst_n` | PIN_R22 | KEY[0], aktif rendah |
| `uart_rx` | PIN_A13 | GPIO_0[0], header JP1 pin 1, ke TXD adapter |
| `uart_tx` | PIN_B13 | GPIO_0[1], header JP1 pin 2, ke RXD adapter |
| `led[0]` | PIN_R20 | LEDR[0] |
| `led[1]` | PIN_R19 | LEDR[1] |

Sambungan adapter USB-TTL ke header JP1 (GPIO_0):

| Pin adapter | Pin header | Catatan |
|---|---|---|
| TXD | 1 | Silang: TX adapter ke RX FPGA |
| RXD | 2 | Silang: RX adapter ke TX FPGA |
| GND | 12 (atau 30) | |
| DTR, 3V3, 5V | tidak disambung | |

Pin 11 adalah 5 V dan pin 29 adalah 3,3 V di header yang sama. Hati-hati saat menancapkan kabel, dan atur jumper level logika adapter ke 3,3 V.

### Kebutuhan tool

| Tool | Versi | Lokasi |
|---|---|---|
| Quartus II Web Edition | 13.0sp1 (Cyclone II hanya didukung sampai versi ini) | `/data/altera_lite/13.0sp1/quartus` |
| ModelSim-Altera Starter Edition | 10.1d (dari paket 13.0sp1) | `/data/altera_lite/modelsim_13.0sp1/modelsim_ase` |
| Skrip peluncur | | `/data/altera_lite/launch_quartus13.sh`, `/data/altera_lite/launch_modelsim13.sh` |
| Python | 3, dengan `pyserial` | |

Quartus Prime Lite 25.1 di `~/altera_lite` tidak mendukung Cyclone II, jadi tidak dipakai untuk sintesis.

### Cara pakai

**Simulasi (ModelSim 13):**
```bash
mkdir -p sim13 && cd sim13      # folder kerja simulasi, tidak di-commit
M=/data/altera_lite/launch_modelsim13.sh
$M vlib work
$M vcom -2002 -work work ../src/cordic_hyp_pkg.vhd ../src/cordic_hyp.vhd ../src/uart_rx.vhd ../src/uart_tx.vhd ../src/cordic_uart_top.vhd ../tb/tb_cordic_hyp.vhd ../tb/tb_cordic_uart.vhd
$M vsim -c -do "run -all; quit -f" work.tb_cordic_hyp
$M vsim -c -do "run -all; quit -f" work.tb_cordic_uart
```

**Compile Quartus:**
```bash
cd quartus
/data/altera_lite/launch_quartus13.sh quartus_sh --flow compile cordic_uart_top
```

**Program FPGA** (USB-Blaster, switch RUN/PROG di posisi RUN; hasilnya hilang saat board dimatikan):
```bash
cd quartus
/data/altera_lite/launch_quartus13.sh quartus_pgm -c USB-Blaster -m jtag -o "p;output_uart/cordic_uart_top.sof"
```

**Kirim sudut dari PC** (sudut dalam radian):
```bash
python3 host_cordic.py /dev/ttyUSB0            # mode interaktif, ketik sendiri
python3 host_cordic.py /dev/ttyUSB0 0.5 -0.9   # sekali kirim
```

### Hasil compile

Semua angka diambil dari report Quartus II 13.0sp1 (Cyclone II EP2C20F484C7, slow model untuk setup dan hold, fast model dicatat terpisah).

#### Resource

| Revisi | Top-level | LE | Register | Pin | Memory bit | Multiplier |
|---|---|---|---|---|---|---|
| `cordic_hyp` | core saja | 1.180 / 18.752 (6%) | 844 | 64 | 0 | 0 |
| `cordic_uart_top` | core + UART | 1.439 / 18.752 (8%) | 962 | 6 | 0 | 0 |

#### Timing pada 50 MHz (clock board DE1)

| Revisi | Setup slack (slow) | Setup slack (fast) | Hold slack (slow) | Fmax dilaporkan |
|---|---|---|---|---|
| `cordic_hyp` | +13,832 ns | +17,490 ns | +0,611 ns | 162,13 MHz |
| `cordic_uart_top` | +13,186 ns | +17,507 ns | +0,445 ns | 146,76 MHz |

Timing terpenuhi di 50 MHz dengan margin besar. File program siap pakai: `quartus/output_uart/cordic_uart_top.sof`.

#### Sapuan target frekuensi (`cordic_uart_top`, revisi `cu_<MHz>`)

File revisi `cu_*` sudah dihapus; tabel ini hasil compile waktu itu. Sapuan ulang (CORDIC dan ResNet) ada di [timing/](timing/README.md).

| Target | Periode (ns) | Setup slack slow (ns) | Setup slack fast (ns) | Hold slack slow (ns) | LE | Status |
|---|---|---|---|---|---|---|
| 50 MHz | 20,000 | +13,038 | +17,243 | +0,445 | 1.439 | Lulus |
| 100 MHz | 10,000 | +3,042 | +7,336 | +0,445 | 1.439 | Lulus |
| 140 MHz | 7,143 | +0,822 | +4,790 | +0,445 | 1.441 | Lulus |
| 150 MHz | 6,667 | +1,085 | +4,454 | +0,445 | 1.441 | Lulus |
| 160 MHz | 6,250 | +0,700 | +4,039 | +0,445 | 1.450 | Lulus |
| 170 MHz | 5,882 | +0,613 | +3,756 | +0,445 | 1.443 | Lulus |
| 180 MHz | 5,556 | +0,288 | +3,453 | +0,445 | 1.441 | Lulus (tipis) |
| 190 MHz | 5,263 | +0,167 | +3,180 | +0,445 | 1.441 | Lulus (tipis) |
| 195 MHz | 5,128 | +0,032 | +3,045 | +0,445 | 1.441 | Lulus (nyaris nol) |
| 196 MHz | 5,102 | +0,006 | +3,019 | +0,445 | 1.441 | Lulus (nyaris nol) |
| 197 MHz | 5,076 | -0,020 | +2,993 | +0,445 | 1.441 | **Gagal** |
| 200 MHz | 5,000 | -0,096 | +2,917 | +0,445 | 1.441 | **Gagal** |

Batas maksimum terukur: **196 MHz** (slack +0,006 ns, praktis tanpa margin). Untuk pemakaian nyata disarankan 150 sampai 160 MHz. Kolom Fmax di report tidak dipakai di tabel karena angkanya ikut naik-turun mengikuti target (Fitter hanya mengoptimasi sampai constraint terpenuhi). Yang bisa dipegang adalah slack pada constraint yang dipilih.

Catatan:
- Yang diukur hanya jalur register ke register. I/O timing tidak dikonstrain.
- Revisi `cu_*` di-compile sebelum pin DE1 di-assign, jadi pin ditempatkan otomatis oleh Fitter.
- Clock board DE1 hanya 50 MHz. Untuk 100 MHz ke atas dibutuhkan PLL (ALTPLL), yang belum ada di desain.
- Satu compile di Quartus GUI (pukul 09:11, 19 Nov 2026) melaporkan 1.808 LE dan 151,35 MHz untuk revisi `cordic_uart_top`. Compile ulang lewat CLI dengan file yang sama menghasilkan 1.439 LE. Penyebab selisih itu belum diselidiki.

#### Simulasi

| Testbench | Hasil |
|---|---|
| `tb_cordic_hyp` (core, 45 sudut dari -1,1 sampai 1,1) | Lulus, error maksimum 8,02e-5 |
| `tb_cordic_uart` (UART end-to-end, 5 sudut termasuk satu yang di-clamp) | Lulus, error maksimum 1,98e-4 |

Batas akurasi core sekitar 8e-5 (sisa sudut setelah iterasi ke-14). Penambahan bit di atas W=20, FRAC=17 tidak menurunkan error lebih jauh.

#### Tes di hardware (DE1, USB-TTL di `/dev/ttyUSB0`)

| z | cosh FPGA | cosh ref | sinh FPGA | sinh ref |
|---|---|---|---|---|
| +0,5 | 1,12756 | 1,12763 | 0,52106 | 0,52110 |
| -0,9 | 1,43311 | 1,43309 | -1,02661 | -1,02652 |
| 0,0 | 0,99994 | 1,00000 | 0,00000 | 0,00000 |
| +1,0 | 1,54309 | 1,54308 | 1,17523 | 1,17520 |
| +1,5 (di-clamp ke 1,1) | 1,66833 | 1,66852 | 1,33545 | 1,33565 |

Selisih terbesar sekitar 2e-4, sesuai simulasi (batas format Q2.14 dan jumlah iterasi).
