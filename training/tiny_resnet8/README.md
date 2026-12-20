# training/tiny_resnet8/ - Model Tiny ResNet-8 dan generator VHDL

Folder ini menghubungkan model PyTorch dengan hardware. Model dilatih dan diekspor ke Q5.7. Generator lalu mengubah bobotnya menjadi package VHDL dan membuat file referensi bit-exact untuk testbench. Skrip akurasi mengukur model yang sama persis dengan FPGA pada 10.000 gambar uji MNIST.

## Model

```
input 1×10×10 ─► conv1 3×3 (1→4) ─► block1 (4→4) ─► block2 (4→8, s2) ─► block3 (8→16, s2) ─► GAP ─► FC 16→10
                     10×10              10×10              5×5                 3×3            16
```

- Setiap block berisi conv 3×3 + ReLU, conv 3×3, ditambah shortcut (identitas, atau conv 1×1 stride 2), lalu ReLU.
- BatchNorm dilipat ke bobot dan bias (`FoldedTinyResNet8`). Totalnya **5.058 parameter**: 4.888 untuk konvolusi dan 170 untuk FC.
- GAP di hardware cukup berupa jumlah 9 piksel, karena `fc.weight` sudah dibagi 9 saat ekspor.

## File

| File | Dibuat oleh | Fungsi |
|---|---|---|
| `model.py` | Brian | `TinyResNet8` (dengan BN, untuk training) dan `FoldedTinyResNet8` (tanpa BN, untuk FPGA) |
| `train.py` | Brian | Training (dengan teacher ResNet-32 dan augmentasi), pelipatan BN, ekspor ke `weights_folded/` |
| `export_q57_gap_sum.py` | Brian | Ekspor bobot ke Q5.7 12 bit (`fc.weight / 9`) ke `weights_q57/` |
| `log_step_ranges.py` | Brian | Mencatat nilai min/maks tiap langkah hitung pada 10.000 gambar (`weights_q57/layer_range_log.*`) |
| `weights_folded/` | Brian | Bobot float BN-folded (`.pth`, `.npz`, `layers/`, `WEIGHTS_EXPLANATION.md`) |
| `weights_q57/` | Brian | Bobot Q5.7 integer (`tiny_resnet8_q57_gap_sum.npz`, dipakai semua skrip di bawah) |
| `gen_head_vhdl.py` | Ajilaca | Model integer bit-exact (`forward_sum9`, CORDIC, softmax) dan generator `head_const_pkg.vhd` + `tb/head_ref.txt` |
| `gen_backbone_vhdl.py` | Ajilaca | Generator `backbone_const_pkg.vhd` (bobot konvolusi per stage `W_CONST1/2/3`, lebar akumulator `ACC_W`, tabel 9 pass) + `tb/backbone_ref.txt`. Juga mensimulasikan urutan alamat dan aritmetika hardware 3 stage, lalu mengeceknya terhadap `forward_sum9` |
| `akurasi_mnist.py` | Ajilaca | Akurasi 10.000 gambar uji: model float vs model integer 12 bit dan 8 bit |

`gen_head_vhdl.py` dan `gen_backbone_vhdl.py` hanya butuh `numpy`. `akurasi_mnist.py` butuh `torch`, `torchvision`, dan dataset MNIST.

## Model integer (sama dengan hardware)

```
conv : acc = Σ a·w + (b << 7);  out = (acc + 64) >> 7;  ReLU;  clamp [−2048, 2047]       (Q5.7)
simpan feature map : q = clamp((out + 2) >> 2, −128, 127)  → dibaca kembali q << 2      (8 bit Q3.5)
GAP  : sum9 = jumlah 9 keluaran layer3 per channel (langsung, tidak lewat penyimpanan 8 bit)
FC   : logit = sum9 · w + (b << 7)
softmax : k = (zmax − z + 256) >> 9;  E = 32768·e^(−k/32) dari CORDIC;  persen = (100·32768 + S/2) / S
```

Hardware menghitung konvolusi dengan cara yang hasilnya sama persis, tetapi lebih hemat. Semua masukan konvolusi ≥ 0 (keluaran ReLU atau piksel 0/1), jadi dipakai q = nilai 8 bit tersimpan (0..127; piksel 1 menjadi q = 32):

```
acc' = (b << 5) + Σ q·w;   out = (acc' + 16) >> 5        ≡  (acc + 64) >> 7
```

Pengali cukup 12 bit signed × 7 bit unsigned. Generator menghitung lebar akumulator terburuk per stage (`ACC_W` = 19, 19, 24 bit) dan memastikan tidak pernah overflow.

## Menjalankan generator

Jalankan setelah bobot berubah. Hasilnya langsung menimpa file di `quartus/residual/`.

```bash
cd training/tiny_resnet8
python3 gen_head_vhdl.py       # head_const_pkg.vhd, tb/head_ref.txt     (cetak: benar 23/30)
python3 gen_backbone_vhdl.py   # backbone_const_pkg.vhd, tb/backbone_ref.txt
                               # (cetak: "model hardware == forward_sum9 untuk 46 gambar",
                               #  clock terburuk, dan lebar akumulator per stage)
```

## Mengukur akurasi MNIST

Instal sekali. Folder `.venv` dan `data` sudah ada di `.gitignore`.

```bash
cd training
python3 -m venv .venv            # bila gagal karena ensurepip: python3 -m venv --without-pip .venv, lalu pasang pip dari wheel PyPI
.venv/bin/pip install --index-url https://download.pytorch.org/whl/cpu torch torchvision   # sekitar 200 MB unduhan
.venv/bin/python -c "from torchvision import datasets; datasets.MNIST('data', train=True, download=True); datasets.MNIST('data', train=False, download=True)"
.venv/bin/python tiny_resnet8/akurasi_mnist.py
```

Sebelum mengukur, skrip mengecek dulu bahwa model batch-nya sama persis dengan `forward_sum9` pada 300 gambar.

### Hasil (10.000 gambar uji)

| Model | Input | Akurasi |
|---|---|---|
| Float PyTorch | abu-abu, bilinear (cara training) | 99,10 % |
| Float PyTorch | biner 0/1, nearest (seperti switch) | 77,25 % |
| Integer Q5.7, feature map 12 bit (desain lama, M4K) | biner | 77,09 % |
| **Integer Q5.7, feature map 8 bit (FPGA sekarang)** | biner | **76,73 %** |

- Penyimpanan 8 bit hanya menurunkan akurasi 0,36 poin. Prediksi 12 bit dan 8 bit berbeda pada 274 gambar: 75 menjadi benar dan 111 menjadi salah.
- GAP tidak pernah jenuh (batas 8191).
- Akurasi per digit (8 bit):

| 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 |
|---|---|---|---|---|---|---|---|---|---|
| 82,4 % | 96,9 % | 86,0 % | 83,0 % | 77,7 % | 85,3 % | 70,0 % | 88,0 % | 67,0 % | 28,4 % |

- Rata-rata keyakinan: 86,8 % saat benar dan 63,3 % saat salah.

**Penyebab akurasi turun dari 99 % ke 77 %.** `train.py` melatih model dengan gambar **abu-abu** (nilai 0..1, diperkecil bilinear). Board dan `training/samples` memakai gambar **biner** (piksel > 0 menjadi 1, diperkecil nearest). Karena input yang dilihat berbeda dari saat training, model float pun hanya mencapai 77 % pada input biner. Kehilangan akibat hardware (Q5.7 dan penyimpanan 8 bit) hanya sekitar 0,5 poin. Melatih ulang model dengan input biner kemungkinan besar akan menaikkan akurasi, tetapi semua konstanta VHDL dan referensi testbench harus dibuat ulang.
