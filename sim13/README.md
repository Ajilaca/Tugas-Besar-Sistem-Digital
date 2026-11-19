# sim13/ - Simulasi ModelSim-Altera 13.0sp1

Direktori kerja simulasi yang dipakai. Isinya dihasilkan oleh ModelSim, bukan ditulis tangan:

| Item | Isi |
|---|---|
| `work/` | Library hasil `vlib` dan `vcom` (kode yang sudah dikompilasi) |
| `transcript` | Log sesi ModelSim terakhir |

Isi folder ini bisa dibuat ulang kapan saja dan aman dihapus. Yang perlu disimpan hanya [../src](../src) dan [../tb](../tb).

## Cara menjalankan

```bash
cd sim13
M=/data/altera_lite/launch_modelsim13.sh
$M vlib work
$M vcom -2002 -work work ../src/cordic_hyp_pkg.vhd ../src/cordic_hyp.vhd ../src/uart_rx.vhd ../src/uart_tx.vhd ../src/cordic_uart_top.vhd ../tb/tb_cordic_hyp.vhd ../tb/tb_cordic_uart.vhd
$M vsim -c -do "run -all; quit -f" work.tb_cordic_hyp
$M vsim -c -do "run -all; quit -f" work.tb_cordic_uart
```

Untuk GUI (melihat gelombang), jalankan `$M` tanpa argumen, lalu di konsol:

```
vsim work.tb_cordic_uart
add wave -r /*
run -all
```

## Tentang skrip peluncur

`launch_modelsim13.sh` menyiapkan lingkungan yang diperlukan ModelSim 10.1d (binary 32-bit) di Ubuntu modern: FreeType privat agar GUI tidak crash karena benturan libpng, dan mode 32-bit. Tidak ada yang diubah di seluruh sistem. Detail alasan ada di komentar skrip itu.

## Hasil simulasi

| Testbench | Hasil |
|---|---|
| `tb_cordic_hyp` | Lulus, error maksimum 8,02e-5 |
| `tb_cordic_uart` | Lulus, error maksimum 1,98e-4 |
