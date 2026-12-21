# Compile softmax_cordic_top + testbench test vector, jalankan, dan rekam waveform.
# Biasanya dipanggil oleh uji_softmax.py. Manual dari folder tb (input: hasil/manual/input.txt):
#   vsim -c -do uji_softmax.do                     (terminal)
#   do uji_softmax.do                              (ModelSim GUI, jendela Wave ikut terisi)
#   vsim -c -do "set OUT hasil/nama; do uji_softmax.do"
onerror {if {[batch_mode]} {quit -f -code 1} else {abort all}}
if {![info exists OUT]} {set OUT hasil/manual}
file mkdir $OUT

set LIB hasil/work
if {![file exists $LIB]} {vlib $LIB}
foreach f {
    ../full_adder.vhd ../rca_n.vhd ../seg7_dec.vhd
    ../smx_pkg.vhd ../smx_input.vhd ../smx_datapath.vhd ../smx_fsm.vhd ../smx_display.vhd
    ../softmax_cordic_top.vhd
    tb_uji_softmax.vhd
} {
    vcom -93 -quiet -work $LIB $f
}

vsim -quiet -lib $LIB -t ns -wlf $OUT/gelombang.wlf -gFILE_IN=$OUT/input.txt -gFILE_OUT=$OUT/hasil.txt tb_uji_softmax

set T  /tb_uji_softmax
set D  $T/dut
set DP $D/u_dp
set SIG [list $T/CLOCK_50 $T/KEY $T/SW $T/LEDG $T/HEX3 $T/HEX2 $T/HEX1 $T/HEX0 \
              $D/key1_p $D/u_in/cnt $D/u_in/xmax $D/busy $D/done \
              $DP/j $DP/d $DP/r $DP/q $DP/i $DP/m $DP/x $DP/y $DP/z $DP/e $DP/s $DP/e0 $DP/p]

vcd file $OUT/gelombang_mentah.vcd
foreach s $SIG {vcd add $s; log $s}
log $D/u_fsm/st

# VCD tidak bisa menyimpan tipe enum, jadi nama state FSM dicatat ke file teks
set fh [open $OUT/state.txt w]
when -label st_ch "$D/u_fsm/st'event" {puts $fh "$now [examine $D/u_fsm/st]"}

if {![batch_mode]} {
    add wave -divider Input
    foreach s {KEY SW tampil LEDG} {add wave $T/$s}
    add wave $D/key1_p $D/u_in/cnt $D/u_in/xmax
    add wave -divider FSM
    add wave $D/u_fsm/st $D/busy $D/done
    add wave -divider Datapath
    foreach s {j d r q i m x y z e s e0 p} {add wave -radix decimal $DP/$s}
}

set NumericStdNoWarnings 1
run 100 ns
set NumericStdNoWarnings 0
run -all
vcd flush
close $fh
if {[batch_mode]} {quit -f}
