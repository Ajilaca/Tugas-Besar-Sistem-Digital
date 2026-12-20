# quartus/residual/tb/ - Testbench ModelSim

Testbench untuk desain `input_board` di folder atas. Setiap testbench membandingkan keluaran VHDL dengan file referensi dari model Python bit-exact. "Bit-exact" berarti setiap nilai harus sama persis, bukan hanya prediksinya.

## Isi folder

| File | Menguji | Referensi |
|---|---|---|
| `tb_resnet.vhd` | Bagian 1-11: `resnet_backbone` (3 stage) + `head_top`. Membandingkan 16 nilai GAP, prediksi, dan persen | `backbone_ref.txt` |
| `tb_head.vhd` | Bagian 9-11 (`head_top`) untuk 30 sampel dari `GAP_ROM`. Membandingkan logit, prediksi, dan persen | `head_ref.txt` |
| `tb_exp.vhd` | `exp_cordic` untuk semua k = 0..255 | `exp_ref.txt` |
| `tb_input.vhd` | `input_loader_10x10` + `sample_match`: input baris demi baris, load ke-11 diabaikan, clear, gambar acak | `IMG_ROM` di `head_const_pkg.vhd` |
| `tb_vektor_uji.vhd`, `vektor_uji.do` | Test vector: seluruh `input_board_top` seperti di board. Testbench mengatur switch, menekan KEY1, lalu membaca HEX dan LED | - |
| `cek_vektor_uji.py` | Mengecek `hasil_vektor_uji.txt` terhadap model Python bit-exact | model di `training/tiny_resnet8` |
| `backbone_ref.txt`, `head_ref.txt` | **Dibuat generator** (`gen_backbone_vhdl.py`, `gen_head_vhdl.py`). 30 sampel asli + 16 gambar tambahan (sampel diubah 3 piksel, kosong, penuh, papan catur, acak) | |
| `exp_ref.txt` | Dibuat dari model Python `exp_cordic` | |

`hasil_vektor_uji.txt`, `transcript`, `work/`, dan `fmap_writes.txt` adalah hasil simulasi. Jangan di-commit; boleh dihapus setelah simulasi selesai.

## Menjalankan

Siapkan ModelSim ASE dari Quartus 13.0sp1:

```bash
export PATH=/data/altera_lite/modelsim_13.0sp1/modelsim_ase/bin:$PATH
cd quartus/residual/tb
```

**Jalankan satu simulasi dalam satu waktu.** Lisensi ModelSim ASE gagal ("Unable to read lock file") bila beberapa `vsim` berjalan bersamaan.

### Test vector (seluruh sistem board)

```bash
vsim -c -do vektor_uji.do              # semua vektor
vsim -c -do "do vektor_uji.do 3"       # hanya vektor nomor 3
python3 cek_vektor_uji.py              # cek bit-exact dengan model Python
```

`vektor_uji.do` sekaligus meng-compile semua file desain ke library `work`. Untuk mengganti atau menambah gambar, edit tabel `VEKTOR` di `tb_vektor_uji.vhd`; caranya dijelaskan di komentar bagian atas file itu.

### Testbench lain

Compile desain dulu (bisa juga dengan menjalankan `vektor_uji.do` sekali), lalu compile dan jalankan testbench yang diinginkan:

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
| `tb_vektor_uji`, 11 vektor | 10/11 benar (vektor 10, angka 7 gambar tangan, terbaca 1); 11/11 sama persis dengan model Python (`cek_vektor_uji.py`) |
| `tb_head`, 30 sampel | LULUS 30/30 bit-exact; 23/30 prediksi benar |
| `tb_exp`, k = 0..255 | LULUS 256/256 bit-exact |
| `tb_input` | LULUS |

`tb_head`, `tb_exp`, dan `tb_input` menguji modul yang tidak berubah saat backbone dijadikan 3 stage.
