# tb/ - Testbench

Testbench dijalankan di ModelSim-Altera 10.1d (`vcom -2002`). Keduanya berhenti sendiri setelah selesai (clock dimatikan lewat sinyal `done`), jadi `run -all` selesai tanpa perlu batas waktu. Testbench tidak memakai `std.env.stop` karena ModelSim 10.1d tidak mendukung VHDL-2008 penuh.

| File | Menguji | Cara kerja |
|---|---|---|
| `tb_cordic_hyp.vhd` | Core `cordic_hyp` | Mengirim 45 sudut dari -1,1 sampai 1,1 secara berurutan (satu per clock), membandingkan keluaran dengan `cosh` dan `sinh` dari `ieee.math_real`. Toleransi 1,5e-4 |
| `tb_cordic_uart.vhd` | `cordic_uart_top` end-to-end | Mengirim 2 byte sudut lewat sinyal `rx`, menerima 4 byte dari `tx`, lalu membandingkan. Memakai 5 sudut: 0,5, -0,9, 0,0, 1,0, dan 1,5 (yang terakhir di-clamp ke 1,1). Toleransi 2e-4 |

## Cara menjalankan

Dari folder [../sim13](../sim13) (lihat [README-nya](../sim13/README.md)):

```bash
M=/data/altera_lite/launch_modelsim13.sh
$M vlib work
$M vcom -2002 -work work ../src/cordic_hyp_pkg.vhd ../src/cordic_hyp.vhd ../src/uart_rx.vhd ../src/uart_tx.vhd ../src/cordic_uart_top.vhd ../tb/tb_cordic_hyp.vhd ../tb/tb_cordic_uart.vhd
$M vsim -c -do "run -all; quit -f" work.tb_cordic_hyp
$M vsim -c -do "run -all; quit -f" work.tb_cordic_uart
```

## Hasil yang diharapkan

- `tb_cordic_hyp`: baris `DONE: 45 samples, max abs error = 8.02e-05`, tanpa `MISMATCH`.
- `tb_cordic_uart`: lima baris `z=... cosh=... sinh=...`, lalu `UART DONE, max abs error = 1.98e-04`, tanpa `UART MISMATCH`.

## Catatan

- `tb_cordic_uart` memakai clock 1,6 MHz dan baud 100.000 (16 clock per bit) supaya simulasi cepat. Ini hanya untuk simulasi, bukan nilai di hardware.
- Mismatch dilaporkan dengan `assert ... severity error`, yang tidak menghentikan simulasi. Periksa log untuk kata `MISMATCH`.
