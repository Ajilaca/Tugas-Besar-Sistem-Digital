# quartus/residual/ - Tiny ResNet-8 MNIST di DE1 (bagian 1-11)

Seluruh jaringan Tiny ResNet-8 (4 → 8 → 16 channel) untuk mengenali angka MNIST 10×10, ditulis dalam VHDL-93 dan dijalankan di board **Terasic DE1 (Cyclone II EP2C20F484C7)**. Gambar dimasukkan lewat 10 switch fisik, satu baris per tekan tombol. Hasil prediksi dan persen keyakinannya tampil di 7-segment.

Desain ini **tidak memakai blok memori M4K** (memory bits = 0) dan tidak memakai multiplier hardware. Semua penjumlahan memakai `rca_n` atau `rca_12bit`, yang dirangkai dari `full_adder` buatan tim. Fungsi e^x untuk softmax dihitung dengan CORDIC hiperbolik.

Bagian 1-8 (backbone) dibangun dari residual block milik Brian (branch `feat/res`) yang sudah diperbaiki dan dijadikan **3 stage**. Setiap stage punya FSM dan datapath sendiri.

## Alur data

```
SW9..SW0 + KEY1 ──► input_loader_10x10 ──► gambar 100 bit (0/1)
                                              │
                    ┌─────────────────────────▼──────────────────────────┐
                    │ resnet_backbone (bagian 1-8)                         │
                    │                                                      │
                    │  stage 1 ──done──► stage 2 ──done──► stage 3         │
                    │  FSM + datapath    FSM + datapath    FSM + datapath  │
                    │  conv1, layer1     layer2            layer3 + GAP    │
                    │      │                 │                 │           │
                    │      └────────► fmap_reg ◄───────────────┘           │
                    │           800 register × 8 bit (dipakai bergantian)  │
                    └─────────────────────────┬──────────────────────────┘
                                              │ gap[0..15]
                    ┌─────────────────────────▼──────────────────────────┐
                    │ head_top (bagian 9-11)                               │
                    │   fc_layer    : 16 → 10 logit                        │
                    │   argmax_unit : digit prediksi                       │
                    │   softmax_pct : persen = 1 / Σ e^(z-zmax), CORDIC    │
                    └─────────────────────────┬──────────────────────────┘
                                              ▼
                     HEX1 = digit, HEX3..2 = persen, LEDG = status
```

| Bagian | Isi | Stage | Pass |
|---|---|---|---|
| 1 | conv1 1→4, 3×3, ReLU | 1 | 0 |
| 2-3 | residual block 1 (4→4, shortcut identitas) | 1 | 1-2 |
| 4-5 | residual block 2 (4→8, stride 2, shortcut 1×1) | 2 | 3-5 |
| 6-7 | residual block 3 (8→16, stride 2, shortcut 1×1) | 3 | 6-8 |
| 8 | Global Average Pooling (jumlah 9 piksel; `fc.weight` sudah dibagi 9 saat ekspor) | 3 | ikut pass 8 |
| 9 | Fully connected 16→10 | head | `fc_layer` |
| 10 | Softmax (persen kelas pemenang, e^x dengan CORDIC) | head | `softmax_pct`, `exp_cordic` |
| 11 | Prediksi akhir (argmax) | head | `argmax_unit` |

BatchNorm sudah dilipat ke bobot dan bias saat training, jadi di hardware tidak ada blok BN.

## Arsitektur 3 stage

Satu stage menghitung satu residual block (stage 1 juga menghitung conv1). Ketiga stage dibuat dari dua entity yang sama, dengan generic `STAGE` = 1, 2, atau 3:

- **`residual_stage_fsm`** mengatur 3 pass milik stage itu: penghitung output channel, posisi piksel, dan kernel, pembentuk alamat feature map (semuanya `rca_n`), serta sinyal kendali ke datapath.
- **`residual_stage_datapath`** berisi tabel bobot stage itu (`weight_const`), pengali `multiplier_12bit`, akumulator, pembulatan, ReLU (`comparator_12bit`), penjumlahan residual (`rca_12bit`), register hasil (`dff_12bit`), dan konversi ke 8 bit. GAP hanya dibuat di stage 3.

`resnet_backbone` hanya merangkai ketiganya. Stage 2 mulai saat stage 1 memberi `done`, dan stage 3 mulai saat stage 2 selesai. Karena hanya satu stage yang aktif dalam satu waktu, ketiganya memakai `fmap_reg` yang sama. Port baca dan tulis `fmap_reg` dipilih dari stage yang sedang `busy`.

Alasan memakai 3 FSM dan 3 datapath, bukan satu FSM dan satu datapath untuk 9 pass:

- Tabel bobot terpecah menjadi 3 tabel kecil (336, 920, dan 3.632 konstanta), jadi multiplexer konstanta tiap stage lebih dangkal.
- Lebar akumulator bisa disesuaikan per stage (19, 19, dan 24 bit). Hanya stage 3 yang butuh 24 bit.
- Setiap FSM hanya mengenal 3 pass, jadi logika dekode konfigurasinya lebih sederhana.

Hasilnya, satu inferensi butuh sekitar 8 ms (desain monolitik lama sekitar 12 ms), dengan slack setup yang hampir sama (lihat [Timing](#timing)).

## Format angka

| Data | Format | Keterangan |
|---|---|---|
| Bobot, bias, hasil neuron | 12 bit signed Q5.7 | jangkauan −16 sampai +15,99, resolusi 1/128 |
| Input piksel | 0 atau 1 | dari switch; di pengali menjadi q = 0 atau 32 |
| **Feature map tersimpan** | **8 bit signed Q3.5** | jangkauan −4 sampai +3,97, resolusi 1/32 |
| Masukan pengali | 7 bit unsigned (q) | selalu ≥ 0 karena berasal dari ReLU atau piksel 0/1 |
| Akumulator MAC | 19 / 19 / 24 bit per stage | dihitung generator dari bobot terburuk, tidak pernah overflow |
| GAP | 16 bit | jenuh di 8191 (tidak pernah tercapai di MNIST) |

Hanya penyimpanan feature map yang 8 bit. Saat menulis, hasil neuron `v` (Q5.7) dibulatkan menjadi `clamp((v + 2) >> 2, −128, 127)` (penambahan memakai `rca_n`). Saat dibaca untuk residual, nilainya digeser kiri 2 bit kembali ke Q5.7. Keluaran layer terakhir langsung dijumlahkan ke GAP tanpa lewat register 8 bit.

Karena setiap masukan konvolusi bernilai ≥ 0 dan tersimpan dalam skala 1/32, pengali cukup 12 bit signed × 7 bit unsigned. Akumulator bekerja pada skala 1/4:

```
acc' = (bias << 5) + Σ w · q
v    = (acc' + 16) >> 5          (sama persis dengan (acc + 64) >> 7 pada skala penuh)
```

## Mengapa tanpa M4K

Mata kuliah ini tidak mencakup SoC atau blok memori, jadi semua data harus berupa flip-flop atau konstanta di logika:

- **Bobot** (`weight_const.vhd`): tabel konstanta VHDL yang menjadi multiplexer di LUT, plus satu register keluaran. Ada satu instance per stage.
- **Feature map** (`fmap_reg.vhd`): array register 800 × 8 bit dengan atribut `ramstyle "logic"`.
- Di `input_board.qsf`, opsi `AUTO_RAM_RECOGNITION` dan `AUTO_ROM_RECOGNITION` dimatikan supaya Quartus tidak diam-diam memindahkannya ke M4K.
- Feature map dipakai bergantian di dua daerah, A (alamat 0) dan B (alamat 400), jadi cukup 800 entri. Pass residual menulis hasilnya langsung di atas daerah shortcut-nya.

| Pass | Stage | Layer | Baca dari | Tulis ke | Shortcut dari |
|---|---|---|---|---|---|
| 0 | 1 | conv1 | gambar | A | - |
| 1 | 1 | layer1.conv1 | A | B | - |
| 2 | 1 | layer1.conv2 | B | A | A |
| 3 | 2 | layer2.shortcut | A | B | - |
| 4 | 2 | layer2.conv1 | A | B+200 | - |
| 5 | 2 | layer2.conv2 | B+200 | B | B |
| 6 | 3 | layer3.shortcut | B | A | - |
| 7 | 3 | layer3.conv1 | B | A+200 | - |
| 8 | 3 | layer3.conv2 + GAP | A+200 | A | A |

Feature map disimpan 8 bit karena versi 12 bit tidak muat: 21.492 LE (115 %) dengan 800 entri, dan 35.826 LE (191 %) dengan 1.200 entri. Versi 8 bit hanya menurunkan akurasi MNIST 0,36 poin (lihat [hasil](#hasil)).

## File

Setiap file VHDL hanya berisi satu baris komentar di paling atas yang menyebut fungsinya; penjelasan rinci ada di README ini. File dari generator juga ditulis dengan format yang sama.

### Dipakai oleh `input_board` (urutan compile sama dengan `input_board.qsf`)

| File | Pembuat | Fungsi |
|---|---|---|
| `full_adder.vhd` | tim | Full adder 1 bit, dasar semua penjumlahan |
| `rca_n.vhd` | Ajilaca | Ripple carry adder N bit dari `full_adder`, ada carry-in untuk pengurangan |
| `rca_12bit.vhd` | Brian | RCA 12 bit dengan flag overflow, dipakai untuk penjumlahan residual |
| `comparator_12bit.vhd` | Brian | Pembanding 12 bit, dipakai untuk ReLU (cek v < 0) |
| `dff_12bit.vhd` | Brian | Register 12 bit dengan enable, menyimpan hasil neuron |
| `head_types_pkg.vhd` | Ajilaca | Tipe data bersama (`gap_vec_t`, logit, dll.) |
| `head_const_pkg.vhd` | generator | Bobot dan bias FC Q5.7, tabel 30 sampel uji (`IMG_ROM`, `GAP_ROM`) |
| `mul_seq.vhd` | Ajilaca | Pengali sekuensial signed 12 × 14 bit untuk `fc_layer` |
| `fc_layer.vhd` | Ajilaca | Bagian 9: 160 MAC dengan satu `mul_seq` |
| `argmax_unit.vhd` | Ajilaca | Bagian 11: logit terbesar dan indeksnya (seri → indeks terkecil) |
| `cordic_hyp_pkg.vhd`, `cordic_hyp.vhd` | Ajilaca | Core CORDIC hiperbolik 16 stage, salinan dari [../../src](../../src) (isi sama, hanya baris pertama berbeda) |
| `exp_cordic.vhd` | Ajilaca | E = 32768·e^(−k/32) dengan reduksi range (k/32 = q·ln2 + r) lalu cosh + sinh dari CORDIC |
| `softmax_pct.vhd` | Ajilaca | Bagian 10: S = Σ E(k_j), persen = (100·32768 + S/2) / S dengan pembagian restoring, dibatasi 99 |
| `head_top.vhd` | Ajilaca | Menggabungkan FC → argmax → softmax |
| `backbone_const_pkg.vhd` | generator | Bobot dan bias konvolusi per stage (`W_CONST1/2/3`), lebar akumulator `ACC_W`, tabel 9 pass |
| `weight_const.vhd` | Ajilaca | Tabel konstanta bobot satu stage (generic `STAGE`), keluaran diregister |
| `fmap_reg.vhd` | Ajilaca | Register feature map 800 × 8 bit |
| `mutliplier_12bit.vhd` | Brian, diperbaiki | Pengali shift-and-add 12 bit signed × 7 bit unsigned, 7 clock |
| `residual_stage_datapath.vhd` | Brian (struktur), Ajilaca | Datapath satu stage (generic `STAGE`) |
| `residual_stage_fsm.vhd` | Brian (struktur), Ajilaca | FSM satu stage (generic `STAGE`) |
| `resnet_backbone.vhd` | Ajilaca | Bagian 1-8: merangkai 3 stage dan `fmap_reg` |
| `input_loader_10x10.vhd` | Ajilaca | Menggeser satu baris switch per tekan tombol, `full` setelah 10 baris |
| `sample_match.vhd` | Ajilaca | Informasi saja: LEDG[1] menyala bila gambar sama persis dengan salah satu dari 30 sampel uji |
| `bin2bcd_2d.vhd` | Ajilaca | Biner 0..99 → 2 digit BCD (double dabble) |
| `seg7_dec.vhd` | Ajilaca | Decoder 7-segment aktif rendah |
| `input_board_top.vhd` | Ajilaca | Top-level board: tombol, switch, LED, 7-segment |
| `input_board.qpf`, `.qsf`, `.sdc` | Ajilaca | Project Quartus: device, daftar file, 61 pin DE1, clock 50 MHz |
| `output_input/input_board.sof` | | File program siap pakai untuk board |

### Bukan bagian desain board

| File | Keterangan |
|---|---|
| `convolution_block.vhd`, `mux_12bit.vhd`, `residual_block.vhd`, `residual_fsm.vhd`, `top_module.vhd`, `*.vhd.bak` | Template awal dari Brian. Tidak dipakai `input_board`. `mux_12bit.vhd` dan `top_module.vhd` tidak lolos compile (nama architecture salah dan titik koma berlebih) |
| `residual.qpf`, `residual.qsf`, `db/residual.*` | Project template Brian (target Cyclone V, Quartus 20.1) |
| [tb/](tb/) | Testbench ModelSim dan file referensi, lihat [tb/README.md](tb/README.md) |

File dari generator jangan diedit manual. Buat ulang dengan skrip di [../../training/tiny_resnet8](../../training/tiny_resnet8):

```bash
cd training/tiny_resnet8
python3 gen_head_vhdl.py       # head_const_pkg.vhd + tb/head_ref.txt
python3 gen_backbone_vhdl.py   # backbone_const_pkg.vhd + tb/backbone_ref.txt
```

## Perbaikan dari branch `feat/res`

Residual block Brian di `feat/res` menjadi dasar struktur stage, tetapi belum bisa dipakai langsung:

| Masalah di `feat/res` | Perbaikan |
|---|---|
| Datapath layer2 dan layer3 adalah salinan layer1: 144 bobot, tidak ada yang cocok dengan model (seharusnya 288 sampai 2.304 per layer) | Bobot semua layer diambil dari `tiny_resnet8_weights.json` oleh generator, satu tabel per stage |
| Tidak ada shortcut 1×1 untuk layer2 dan layer3 | Ditambahkan sebagai pass tersendiri (pass 3 dan 6) |
| `residual1/2/3_datapath` tidak bisa dicompile (nama entity dan architecture tidak cocok, port map salah, sinyal tidak dideklarasikan) | Diganti satu entity `residual_stage_datapath` dengan generic `STAGE` |
| Semua FSM salinan file yang sama | Diganti satu entity `residual_stage_fsm` dengan generic `STAGE` dan tabel pass |
| `top_module` kosong dan ada syntax error | Digantikan `resnet_backbone` |
| Pengali memotong hasil di tiap langkah, akumulator 12 bit (overflow), tidak ada pembulatan +64 | Pengali menghasilkan 19 bit penuh, akumulator 19/24 bit, pembulatan bit-exact dengan model Python |
| Bobot disimpan di `dff_12bit` dan tiap layer punya `reg_map_10x10` sendiri (sekitar 115 ribu flip-flop, tidak muat) | Bobot menjadi konstanta logika, feature map satu `fmap_reg` bersama 800 × 8 bit |
| Target Cyclone V 5CSXFC6D6F31C6 | Target DE1 Cyclone II EP2C20F484C7 |

Komponen Brian yang dipakai apa adanya: `rca_12bit`, `comparator_12bit` (versi `feat/res`), `dff_12bit`, `full_adder`. `mutliplier_12bit` tetap memakai struktur shift-and-add Brian, tetapi lebarnya diubah dan hasilnya tidak lagi dipotong.

## Cara pakai di board

1. Program FPGA (switch RUN/PROG di posisi RUN):
   ```bash
   cd quartus/residual
   /data/altera_lite/launch_quartus13.sh quartus_pgm -c USB-Blaster -m jtag -o "p;output_input/input_board.sof"
   ```
2. Atur `SW9..SW0` untuk satu baris gambar. SW9 adalah piksel paling kiri; LEDR menyala berarti piksel putih (1).
3. Tekan **KEY1** untuk menyimpan baris. HEX0 menunjukkan nomor baris berikutnya (0 = paling atas).
4. Ulangi sampai 10 baris. Setelah penuh, LEDG[0] menyala dan jaringan langsung berjalan (sekitar 8 ms).
5. Baca hasilnya: **HEX1 = digit prediksi**, **HEX3..HEX2 = keyakinan (persen)**.

| Kontrol | Fungsi |
|---|---|
| KEY0 | Reset |
| KEY1 | Simpan baris. Setelah gambar penuh: tampilkan baris tersimpan berikutnya di LEDR |
| KEY2 | Mulai gambar baru (kosongkan) |
| LEDG[0] / [1] / [2] / [3] | Gambar penuh / sama dengan sampel uji / hasil valid / sedang menghitung |

Contoh gambar ada di [../../training/samples](../../training/samples) (`values/digit_<d>_sample_<k>.txt`, baris pertama dimasukkan pertama).

## Compile

```bash
cd quartus/residual
/data/altera_lite/launch_quartus13.sh quartus_sh --flow compile input_board
```

Compile memakan sekitar 2,5 menit karena desainnya mengisi 96 % chip. Hasil build lain (`db/`, `incremental_db/`, report di `output_input/`) bisa dihapus; yang disimpan di git hanya `.sof`.

## Hasil

Semua angka dari Quartus II 13.0sp1, Cyclone II EP2C20F484C7, slow model 85 °C.

### Resource

| | 3 stage (sekarang) | Monolitik, tanpa M4K | Dulu, dengan M4K |
|---|---|---|---|
| Logic element | **18.094 / 18.752 (96 %)** | 17.838 (95 %) | 4.338 (23 %) |
| Fungsi kombinasional (LUT) | 15.234 (81 %) | 14.686 (78 %) | 4.016 |
| Register | 8.931 (48 %) | 8.546 (46 %) | 2.351 |
| **Memory bits** | **0 / 239.616 (0 %)** | 0 | 122.880 (51 %) |
| Embedded multiplier | 0 / 52 | 0 | 0 |
| Pin | 61 / 315 | 61 | 61 |
| PLL | 0 | 0 | 0 |

Rincian per modul (desain 3 stage):

| Modul | LE | LUT | Register |
|---|---:|---:|---:|
| `fmap_reg` (800 × 8 bit + mux baca 800:1) | 8.093 | 5.366 | 6.408 |
| Stage 1: `weight_const` (336 konstanta) | 332 | 332 | 10 |
| Stage 1: sisa datapath | 160 | 159 | 64 |
| Stage 1: FSM | 340 | 338 | 140 |
| Stage 2: `weight_const` (920 konstanta) | 752 | 752 | 9 |
| Stage 2: sisa datapath | 166 | 164 | 63 |
| Stage 2: FSM | 363 | 359 | 142 |
| Stage 3: `weight_const` (3.632 konstanta) | 4.253 | 4.253 | 12 |
| Stage 3: sisa datapath (termasuk GAP 16 × 16 bit) | 437 | 369 | 296 |
| Stage 3: FSM | 360 | 359 | 142 |
| Penghubung `resnet_backbone` (mux port `fmap_reg`, register gambar) | 203 | 73 | 101 |
| `head_top` (FC, argmax, softmax CORDIC) | 2.419 | 2.374 | 1.417 |
| Input, `sample_match`, 7-segment, top-level | 338 | 336 | 127 |

Dibanding desain monolitik, desain 3 stage hanya menambah 256 LE (FSM dan pengali sekarang ada tiga). Sisa ruang di chip 658 LE (4 %).

### Timing

| | 3 stage (sekarang) | Monolitik |
|---|---|---|
| Setup slack di 50 MHz | **+2,195 ns** | +2,285 ns |
| Hold slack | +0,445 ns | +0,445 ns |
| Fmax dilaporkan (constraint 50 MHz) | 56,16 MHz | 56,45 MHz |
| Waktu satu inferensi | **sekitar 8 ms**; terburuk 443.305 clock (8,9 ms) | sekitar 12 ms; terburuk 688.081 clock (13,8 ms) |

Jalur terpanjang ada di pembentukan alamat feature map: `ch_base` di FSM → penjumlah alamat (`rca_n`) → mux port stage → mux baca 800:1 di `fmap_reg`. Jalur ini sama dengan desain lama, jadi pemecahan menjadi 3 stage tidak memperburuk slack secara berarti.

Frekuensi tertinggi yang lulus menurut sapuan di [../../timing](../../timing) adalah 61 MHz. Angka itu diukur pada desain monolitik, sebelum diubah menjadi 3 stage.

### Pengujian

| Uji | Hasil |
|---|---|
| Board DE1 | Desain monolitik sudah dicoba di board dan hasilnya sesuai simulasi. Desain 3 stage belum dicoba di board |
| ModelSim `tb_resnet`, 46 gambar (bagian 1-11) | **LULUS 46/46 bit-exact** (16 nilai GAP, prediksi, persen); 379.693 sampai 443.309 clock per gambar, rata-rata 405.000 (8,1 ms) |
| ModelSim, 11 test vector pada `input_board_top` utuh | 10/11 benar (vektor 10, angka 7 gambar tangan, terbaca 1). **11/11 bit-exact** dengan model Python |
| ModelSim per modul | lihat [tb/README.md](tb/README.md) |
| Model Python bit-exact, 30 sampel | 23/30 benar |
| **MNIST 10.000 gambar uji** (model bit-exact) | **76,73 %** (feature map 12 bit: 77,09 %) |

Akurasi MNIST jauh di bawah 99,10 % milik model float. Penyebab utamanya bukan hardware: model dilatih dengan gambar abu-abu, sedangkan board memakai gambar biner 0/1. Model float yang sama dengan input biner hanya mencapai 77,25 %. Rinciannya ada di [../../training/tiny_resnet8/README.md](../../training/tiny_resnet8/README.md).
