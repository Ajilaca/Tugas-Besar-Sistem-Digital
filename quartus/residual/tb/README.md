# quartus/residual/tb/ - Testbench ModelSim

Testbench untuk desain `input_board` di folder atas. Setiap testbench membandingkan keluaran VHDL dengan file referensi dari model Python bit-exact. "Bit-exact" berarti setiap nilai harus sama persis, bukan hanya prediksinya.

## Isi folder

| File | Menguji | Referensi |
|---|---|---|
| `tb_resnet.vhd` | Bagian 1-11: `resnet_backbone` (3 stage) + `head_top`. Membandingkan 16 nilai GAP, prediksi, dan persen | `backbone_ref.txt` |
| `tb_head.vhd` | Bagian 9-11 (`head_top`) untuk 30 sampel dari `GAP_ROM`. Membandingkan logit, prediksi, dan persen | `head_ref.txt` |
| `tb_exp.vhd` | `exp_cordic` untuk semua k = 0..255 | `exp_ref.txt` |
| `tb_input.vhd` | `input_loader_10x10` + `sample_match`: input baris demi baris, load ke-11 diabaikan, clear, gambar acak | `IMG_ROM` di `head_const_pkg.vhd` |
| `uji_sampel.py` | **Test vector dinamis**: menerima sampel 10×10 dari file atau tempelan, menjalankan ModelSim, menampilkan hasil seperti di board, membandingkan dengan model Python, dan menyimpan waveform PNG | model di `training/tiny_resnet8` |
| `tb_vektor_uji.vhd`, `vektor_uji.do` | Dipakai `uji_sampel.py`: seluruh `input_board_top` seperti di board. Testbench mengatur switch, menekan KEY1, lalu membaca HEX dan LED | - |
| `gelombang_png.py` | Dipakai `uji_sampel.py`: membaca VCD dan menggambar PNG bergaya jendela Wave ModelSim (hanya pustaka standar Python) | - |
| `vektor/contoh_11.txt` | 11 test vector contoh, sekaligus contoh format file sampel | - |
| `backbone_ref.txt`, `head_ref.txt` | **Dibuat generator** (`gen_backbone_vhdl.py`, `gen_head_vhdl.py`). 30 sampel asli + 16 gambar tambahan (sampel diubah 3 piksel, kosong, penuh, papan catur, acak) | |
| `exp_ref.txt` | Dibuat dari model Python `exp_cordic` | |

`hasil/`, `transcript`, `work/`, dan `fmap_writes.txt` adalah hasil simulasi. Jangan di-commit; boleh dihapus setelah simulasi selesai.

## Menjalankan

Siapkan ModelSim ASE dari Quartus 13.0sp1:

```bash
export PATH=/data/altera_lite/modelsim_13.0sp1/modelsim_ase/bin:$PATH
cd quartus/residual/tb
```

**Jalankan satu simulasi dalam satu waktu.** Lisensi ModelSim ASE gagal ("Unable to read lock file") bila beberapa `vsim` berjalan bersamaan.

### Test vector dinamis (seluruh sistem board)

```bash
python3 uji_sampel.py                                                        # tempel sampel di terminal
python3 uji_sampel.py ../../../training/samples/values/digit_0_sample_1.txt  # dari file
python3 uji_sampel.py vektor/contoh_11.txt                                   # 11 vektor contoh
```

Satu sampel butuh sekitar 1 menit. Formatnya 10 baris berisi 10 angka 0/1, spasi boleh ada atau tidak. Baris pertama adalah baris paling atas, angka pertama adalah SW9 (piksel paling kiri):

```
nama: nol_saya
harapan: 0
0 0 0 0 0 0 0 0 0 0
0 0 0 0 0 0 0 0 0 0
0 0 0 0 1 1 1 1 0 0
0 0 0 1 1 0 0 1 1 0
0 0 0 1 0 0 0 0 1 0
0 0 0 1 0 0 0 0 1 0
0 0 0 1 0 0 0 0 1 0
0 0 0 1 0 0 0 1 0 0
0 0 0 1 1 1 1 0 0 0
0 0 0 0 0 0 0 0 0 0
```

`nama` dan `harapan` opsional. Satu file boleh berisi beberapa sampel. Untuk file bernama `digit_<d>_...`, harapan otomatis diisi `<d>`.

Yang ditampilkan: gambar sampel, isi HEX3..HEX1 (persen dan digit), BENAR/SALAH, dan COCOK/BEDA terhadap model Python (butuh `numpy`; tanpa `numpy` langkah ini dilewati). Hasil disimpan di `hasil/<nama>/`:

| File | Isi |
|---|---|
| `<sampel>_waveform.png` | Satu sampel penuh: KEY, SW, nomor baris, stage dan pass yang aktif, HEX, digit, persen |
| `<sampel>_mac_zoom.png` | Zoom 2 µs (100 clock) di layer1.conv2: clock, state FSM, bobot, pengali, akumulator, ReLU, residual, tulis feature map |
| `gelombang.vcd`, `gelombang.waveql` | Sinyal yang sama untuk zoom interaktif di VS Code. WaveTrace membuka `.vcd` langsung; VCDrom butuh VS Code yang dijalankan dengan `code --enable-coi` |
| `gelombang.wlf` | Waveform asli ModelSim: `vsim -view gelombang.wlf` (butuh GUI ModelSim) |

PNG digambar oleh Python dari data VCD ModelSim, dengan warna bawaan ModelSim 10.1d. ModelSim sendiri tidak bisa menyimpan gambar waveform dalam mode terminal. Sinyal per clock hanya direkam 12 µs per sampel (awal pass 2) supaya file tetap kecil; di luar jendela itu nilainya `X` pada `gelombang.vcd`.

Bila `vsim` tidak ada di PATH, pakai `--vsim <path>`. Di ModelSim GUI, `do vektor_uji.do` menjalankan `hasil/manual/input.txt` dan mengisi jendela Wave. Format file input dan hasilnya:

| File | Isi, satu baris per sampel |
|---|---|
| `input.txt` | `<harapan> <100 karakter 0/1>`. `harapan` = angka yang dimaksud (0..9), atau -1 bila tidak dinilai. 100 karakter = baris 0 (atas) sampai baris 9, tiap baris dari SW9 (kiri) sampai SW0 |
| `hasil.txt` | `<no> <harapan> <prediksi> <persen> <t_mulai_ns> <t_penuh_ns> <t_hasil_ns> <100 bit>` |

`uji_sampel.py` membuat `input.txt` ini sendiri dari file sampel biasa, jadi format ini hanya perlu untuk menjalankan `vektor_uji.do` secara manual.

### Testbench lain

Compile desain dulu, lalu compile dan jalankan testbench yang diinginkan:

```bash
vlib work
for f in full_adder rca_n rca_12bit comparator_12bit dff_12bit \
         head_types_pkg head_const_pkg mul_seq fc_layer argmax_unit \
         cordic_hyp_pkg cordic_hyp exp_cordic softmax_pct head_top \
         backbone_const_pkg weight_const fmap_reg \
         mutliplier_12bit residual_stage_datapath residual_stage_fsm resnet_backbone \
         input_loader_10x10 sample_match; do
  vcom -93 -quiet ../$f.vhd
done

vcom -93 tb_resnet.vhd && vsim -c -do "run -all; quit -f" work.tb_resnet
vcom -93 tb_head.vhd   && vsim -c -do "run -all; quit -f" work.tb_head
vcom -93 tb_exp.vhd    && vsim -c -do "run -all; quit -f" work.tb_exp
vcom -93 tb_input.vhd  && vsim -c -do "run -all; quit -f" work.tb_input
```

Generic `tb_resnet`:

| Generic | Default | Fungsi |
|---|---|---|
| `N_IMG` | 1000 | Jumlah gambar maksimum (berhenti di akhir `backbone_ref.txt`). Contoh: `vsim -gN_IMG=2 ...` untuk uji cepat |
| `DUMP` | false | `true` menulis setiap penulisan feature map ke `fmap_writes.txt` untuk debug |

`tb_resnet` dengan 46 gambar butuh sekitar 30 menit.

## Hasil terakhir (desain 3 stage)

| Testbench | Hasil |
|---|---|
| `tb_resnet`, 46 gambar | LULUS 46/46 bit-exact; bagian 1-8 butuh 379.693 sampai 443.309 clock (7,6 sampai 8,9 ms) |
| `tb_vektor_uji`, 11 vektor | 10/11 benar (vektor 10, angka 7 gambar tangan, terbaca 1); 11/11 sama persis dengan model Python (`uji_sampel.py vektor/contoh_11.txt`) |
| `tb_head`, 30 sampel | LULUS 30/30 bit-exact; 23/30 prediksi benar |
| `tb_exp`, k = 0..255 | LULUS 256/256 bit-exact |
| `tb_input` | LULUS |

`tb_head`, `tb_exp`, dan `tb_input` menguji modul yang tidak berubah saat backbone dijadikan 3 stage.
