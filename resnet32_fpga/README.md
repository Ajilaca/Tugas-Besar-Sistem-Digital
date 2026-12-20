# Akselerator ResNet-32 (CIFAR-10) pada FPGA — input switch, output 7-segment

Implementasi VHDL-2008 yang mengikuti diagram "Resnet Architecture" (Block Diagram EL2002).
Input berupa citra uji di ROM yang dipilih dengan switch; tidak ada UART.

## Pemetaan blok diagram ke kode

| Diagram | File / entity |
|---|---|
| (1) Stage 1: input 32x32x1 (R dari RGB), padding, mux k1..k16 (SW 4 bit), Conv | `image_rom_loader`, `conv_unit` (padding nol di dalamnya) |
| Memori berarsir (feature map) | `fm_bank` di `memories.vhd` (3 buffer x 16.384 x 16 bit) |
| Conv + mux kernel (SW 4/5/6 bit) + mux piksel (SW 10/8/6 bit) | `conv_unit`; `kernel` dari FSM, penghitung piksel di dalam unit |
| BN: Comp min (+inf), Comp max (-inf), BN | `bn_unit` (+ `seq_divider`) |
| ReLU | `relu_unit` di `eltwise_units.vhd` |
| ADD (shortcut dari input blok) | `add_unit` di `eltwise_units.vhd` |
| (2)-(7) Stage 2/3/4, "do part 5x then ReLU" | `controller_fsm` + `LAYER_TABLE` di `resnet32_pkg.vhd` |
| (8) Global pooling: Comp max | `gpool_unit` |
| (9) FC: MUL, ADD, w1..w10, b1..b10 | `fc_unit`, bobot di `weight_rom`, bias di `param_rom` |
| (10) Softmax | `softmax_unit` (LUT exp + pembagi) |
| (11) Final prediction: Comp max -> val, idx -> 2 x 7-seg | `pred_unit`, `seg7_decoder` x2 |
| Semua sinyal "SW" | `controller_fsm` |

## Struktur folder

```
rtl/      kode VHDL (sintesis)
tb/       testbench + run_sim.sh (GHDL)
python/   pelatihan, ekspor parameter, golden model, pembuat ROM citra
data/     weights.hex, params.hex, images.hex, expected_<i>.txt
```

Urutan kompilasi: `resnet32_pkg`, `image_rom_pkg`, `memories`, `image_rom_loader`, `conv_unit`,
`bn_unit`, `eltwise_units`, `head_units`, `controller_fsm`, `resnet32_datapath`, `resnet32_top`.

## Alur pemakaian

1. Latih model yang strukturnya sama dengan hardware (input kanal R, BN min-max, global max pooling):
   `python python/train_resnet32.py --data ./data_cifar --epochs 60 --qat`
2. Ekspor ke ROM: `python python/export_params.py --npz resnet32_params.npz --mif`
3. Buat ROM citra (satu citra per kelas, SW = i adalah kelas i):
   `python python/make_image_rom.py --cifar-batch cifar-10-batches-py/test_batch`
4. Lihat digit yang seharusnya muncul: `python python/golden_model.py`
5. (Opsional) Simulasikan: `cd tb && ./run_sim.sh 0`
6. Sintesis dengan top `resnet32_top`; salin `data/weights.hex` dan `data/params.hex` ke folder
   proyek (atau isi generic `WEIGHT_FILE`/`PARAM_FILE` dengan path lengkap).

File di `data/` dan `rtl/image_rom_pkg.vhd` yang disertakan berisi parameter ACAK dan citra
SINTETIS, hanya untuk menguji kebenaran hardware. Hasil klasifikasinya tidak bermakna sebelum
langkah 1-3 dijalankan.

## Pin top level

| Port | Fungsi |
|---|---|
| `clk` | clock board (desain diuji pada 50 MHz) |
| `rst_n` | tombol reset (aktif-rendah, ubah generic `RST_ACTIVE_LOW` bila perlu) |
| `start` | switch/tombol: 1 = mulai, 0 = kembali ke IDLE |
| `sw_img[3:0]` | pilih citra 0..9 |
| `seg_idx[6:0]` | 7-segment kelas prediksi (`{g,f,e,d,c,b,a}`) |
| `seg_val[6:0]` | 7-segment keyakinan: floor(probabilitas x 10), maks. 9 |
| `led_busy`, `led_done` | status |

Saat inferensi berjalan kedua display menampilkan "-". `SEG_ACTIVE_LOW` mengatur polaritas segmen.
Pada board dengan 7-segment multipleks (mis. Basys3, Nexys A7) perlu tambahan pencacah refresh.

## Waktu dan verifikasi

Satu inferensi = 69.516.164 siklus, sekitar 1,39 detik pada 50 MHz (satu MAC per siklus).
`tb/tb_resnet32.vhd` (GHDL, inferensi penuh) mencocokkan 64 nilai pooling, 10 logit,
10 probabilitas, dan digit idx/val dengan `golden_model.py` secara bit-exact.
`tb/tb_top_smoke.vhd` menguji pin top level (reset, start, switch, tampilan "-").

## Format bilangan

Aktivasi 16 bit Q7.8, bobot 8 bit Q1.6, bias/gamma/beta 16 bit Q7.8, probabilitas Q0.16.
Piksel R disimpan dengan raw = byte (nilai byte/256). Pergeseran kanan bersifat floor.
`golden_model.py` meniru aritmetika ini secara bit-exact.

## Kebutuhan memori

| Memori | Ukuran |
|---|---|
| Feature map (3 buffer) | 786.432 bit |
| Bobot (461.584 x 8 bit) | 3.692.672 bit |
| Parameter (1.146 x 48 bit) | 55.008 bit |
| ROM citra (10 x 1.024 x 8 bit) | 81.920 bit |
| Total | sekitar 4,6 Mbit |

Pastikan block RAM FPGA Anda cukup. Bila tidak, bobot perlu dipindah ke memori eksternal (SDRAM).
Untuk Quartus, bila inisialisasi lewat file hex (textio) tidak didukung, pakai `weights.mif` dan
`params.mif` dari `export_params.py --mif` dengan atribut `ram_init_file`.

## Interpretasi diagram yang dipakai

- Angka 10/8/6 pada "SW" dianggap lebar alamat piksel (32x32, 16x16, 8x8); 4/5/6 lebar pemilih kernel.
- "Do part (2) 5x then ReLU": ReLU setelah ADD hanya pada blok ke-5 tiap stage. Ubah
  `RELU_EACH_BLOCK` (di `resnet32_pkg.vhd` dan `resnet32_layout.py`) menjadi true untuk ResNet standar.
- BN = normalisasi min-max per kanal: `y = gamma*(x-min)/(max-min) + beta`.
- Konvolusi pertama Stage 3/4 memakai stride 2; shortcut-nya di-subsampling dan kanal tambahan diisi nol.
- Stage 1 tidak memakai BN/ReLU (sesuai diagram).
