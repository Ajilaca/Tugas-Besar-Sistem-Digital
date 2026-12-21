# Softmax dengan CORDIC di FPGA DE1

Fungsi softmax dari 10 bilangan bertanda, ditulis seluruhnya dalam **VHDL** untuk board **Terasic DE1 (Cyclone II EP2C20F484C7)**. Hanya p[0] (nilai yang pertama dimasukkan) yang ditampilkan, dalam persen dengan 2 desimal, di 4 HEX (9429 dibaca 94,29 %).

Batasan desain:

- Semua hardware ditulis dalam VHDL.
- e^x dihitung dengan CORDIC hiperbolik, pembagian dengan CORDIC linear.
- Tanpa memori (RAM, ROM, M4K) dan tanpa embedded multiplier. Tabel geser dan sudut CORDIC berupa LUT logika.
- Penjumlahan memakai `full_adder` dan `rca_n` buatan sendiri.
- Input dari switch dan tombol fisik board.

## Cara kerja

p[0] = e^(x0 - xmax) / Σ e^(xj - xmax), dengan xmax nilai terbesar (supaya pangkatnya tidak pernah positif).

1. Ketik nilai di SW, tekan KEY1. Ulangi 10 kali. Register x0..x9 terisi dan xmax dicari saat itu juga.
2. Untuk tiap nilai: d = xmax - x (dibatasi sampai 16), dipecah menjadi d = q·ln2 + r.
3. CORDIC hiperbolik (16 iterasi) menghitung e^(-r), lalu digeser q kali menjadi e^(-d). Hasilnya dijumlahkan menjadi S. E0 menyimpan e^(-d) milik x0.
4. CORDIC linear (16 iterasi) menghitung E0 / S.
5. P = p[0] × 10000 (dibatasi 0..9999), diubah ke BCD dengan double dabble sekuensial, lalu ditampilkan di HEX.

Format angka Q4.16, 21 bit bertanda. FSM utama 14 state: LOAD, BCDL, BCDS, INIT, DIFF, RED, HSET, ITER, EXP, SHIFT, ACC, DSET, PCT, DONE.

## Pemakaian di board

| Komponen | Fungsi |
|---|---|
| SW9..0 | Nilai bertanda, -512..511 (SW9 = tanda) |
| KEY1 | Masukkan nilai (10 kali) |
| KEY0 | Reset |
| KEY2, KEY3 | Tidak dipakai |
| HEX3..0 | Setelah tiap KEY1: nilai yang baru dimasukkan (HEX3 = "-" bila negatif). Setelah 10 nilai: hasil P |
| LEDR | Mengikuti SW |
| LEDG7..4 | Jumlah nilai yang sudah masuk |
| LEDG2 / LEDG1 / LEDG0 | done / busy / full |

HEX tidak mengikuti SW secara langsung; ia berubah hanya setelah KEY1 ditekan.

Program ke board (USB-Blaster):

```
quartus_pgm -c USB-Blaster -m JTAG -o "p;quartus/softmax_cordic/output_files/softmax_cordic.sof"
```

## Contoh hasil

| Input (urutan KEY1) | HEX | Eksak | Penjelasan |
|---|---:|---:|---|
| 0 0 0 0 0 0 0 0 0 0 | 1000 | 1000,00 | semua sama, 1/10 |
| 5 0 0 0 0 0 0 0 0 0 | 9429 | 9428,26 | x0 terbesar, e^5 jauh lebih besar dari e^0 |
| 3 1 2 -1 0 0 2 3 -5 1 | 3200 | 3200,35 | x0 = xmax, nilai lain mengecil |
| 1 2 3 4 5 6 7 8 9 10 | 0 | 0,78 | x0 kecil; 0,78 dipotong ke 0 oleh tampilan bulat |
| -512 511 511 ... 511 | 0 | 0,00 | selisih disaturasi di 16, e^-16 sangat kecil |
| 511 -512 -512 ... -512 | 9999 | 10000,00 | P dibatasi maksimum 9999 |

Galat maksimum terhadap softmax eksak 0,008 % pada contoh di atas (sekitar 0,02 % pada 20.000 input acak). Sumbernya: CORDIC 16 iterasi, Q4.16, dan pemotongan ke bilangan bulat.

## Hasil sintesis dan timing

Quartus II 13.0sp1, Cyclone II EP2C20F484C7, target 50 MHz.

| Resource | Dipakai |
|---|---:|
| Logic element | 931 / 18.752 (5 %) |
| Register | 341 |
| Bit memori | 0 |
| Embedded multiplier | 0 |

Timing pada 50 MHz: setup +2,68 ns, hold +0,45 ns. Latensi hitung maksimum 668 clock (sekitar 13 µs). Sapuan frekuensi (`timing/`): lulus sampai **60 MHz**, gagal mulai 61 MHz. Jalur kritis: counter iterasi, LUT geser, shifter, adder 21 bit, register X. Detail di [timing/README.md](timing/README.md).

## Isi repo

```
quartus/softmax_cordic/
  smx_pkg.vhd             konstanta dan LUT (LUT_SH, LUT_ANG)
  smx_input.vhd           input 10 nilai, pencari maksimum
  smx_datapath.vhd        CORDIC hiperbolik dan linear
  smx_fsm.vhd             FSM 14 state
  smx_display.vhd         BIN2BCD sekuensial (double dabble), 7-segment
  softmax_cordic_top.vhd  top level DE1
  full_adder.vhd, rca_n.vhd, seg7_dec.vhd
  softmax_cordic.qpf/.qsf/.sdc
  output_files/softmax_cordic.sof   siap diprogram
  tb/                     testbench dan test vektor dinamis
timing/                   sapuan frekuensi clock (skrip, hasil, laporan)
```

## Simulasi dan test vektor dinamis

Perlu ModelSim dan Python 3. Dari folder `quartus/softmax_cordic/tb`:

```
python3 uji_softmax.py                       # ketik 10 angka
python3 uji_softmax.py 5 0 0 0 0 0 0 0 0 0
python3 uji_softmax.py vektor/contoh.txt
python3 uji_softmax.py --acak 30 --seed 9
```

Hasil VHDL dibandingkan dengan model bit-exact Python dan softmax eksak. Gambar gelombang bergaya ModelSim disimpan di `tb/hasil/<nama>/`. `gen_vektor.py` membuat `vektor.txt` (60 vektor) untuk `tb_softmax_cordic.vhd`, yang juga memeriksa tampilan HEX setelah tiap tekanan KEY1.

Simulasi: 60/60 vektor lulus, 8/8 contoh dan 30/30 acak cocok dengan model.

## Sapuan timing

Dari folder `timing`: `python3 sapuan_frekuensi.py` (±2,5 menit, 8 compile paralel).
