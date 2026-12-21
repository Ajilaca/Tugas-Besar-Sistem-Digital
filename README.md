# Softmax dengan CORDIC di FPGA DE1

Fungsi softmax dari 10 bilangan bertanda, ditulis seluruhnya dalam **VHDL** untuk board **Terasic DE1 (Cyclone II EP2C20F484C7)**. Hanya p[0] (nilai yang pertama dimasukkan) yang ditampilkan, dalam persen dengan 2 desimal, di 4 HEX (9429 = 94,29 %).

e^x dihitung dengan CORDIC hiperbolik dan pembagian dengan CORDIC linear. Tidak ada memori (RAM, ROM, M4K) dan tidak ada embedded multiplier. Penjumlahan memakai `full_adder` dan `rca_n` buatan sendiri. Tabel geser dan sudut berupa LUT logika.

## Cara pakai di board

| Komponen | Fungsi |
|---|---|
| SW9..0 | nilai bertanda, -512..511 |
| KEY1 | masukkan nilai (10 kali) |
| KEY0 | reset |
| HEX | nilai yang baru dimasukkan; setelah 10 nilai, hasil P |
| LEDG7..4 | jumlah nilai yang sudah masuk |
| LEDG2 / LEDG1 / LEDG0 | done / busy / full |
| LEDR | mengikuti SW |

## Isi repo

```
quartus/softmax_cordic/
  smx_pkg.vhd             konstanta dan LUT (LUT_SH, LUT_ANG)
  smx_input.vhd           input 10 nilai, pencari maksimum
  smx_datapath.vhd        CORDIC hiperbolik dan linear
  smx_fsm.vhd             FSM 14 state
  smx_display.vhd         BIN2BCD sekuensial (double dabble) dan 7-segment
  softmax_cordic_top.vhd  top level DE1
  full_adder.vhd, rca_n.vhd, seg7_dec.vhd
  softmax_cordic.qpf/.qsf/.sdc
  output_files/softmax_cordic.sof   siap diprogram
  tb/                     testbench dan test vektor dinamis
```

Program ke board:

```
quartus_pgm -c USB-Blaster -m JTAG -o "p;quartus/softmax_cordic/output_files/softmax_cordic.sof"
```

## Simulasi dan test vektor dinamis

Dari folder `quartus/softmax_cordic/tb` (perlu ModelSim dan Python 3):

```
python3 uji_softmax.py                       # ketik 10 angka
python3 uji_softmax.py 5 -3 100 0 7 -50 20 8 -1 12
python3 uji_softmax.py vektor/contoh.txt
python3 uji_softmax.py --acak 30 --seed 9
```

Hasil VHDL dibandingkan dengan model bit-exact Python dan softmax eksak. Gambar gelombang ala ModelSim disimpan di `tb/hasil/<nama>/`. `gen_vektor.py` membuat `vektor.txt` (60 vektor) untuk `tb_softmax_cordic.vhd`.

## Hasil

- Simulasi 60/60 lulus, latensi maksimum 668 clock.
- Quartus: 931 LE, 0 bit memori, slack setup +2,68 ns, hold +0,45 ns.
