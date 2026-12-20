# Compile input_board_top + testbench test vector, jalankan, dan rekam waveform.
# Biasanya dipanggil oleh uji_sampel.py. Manual dari folder tb (input: hasil/manual/input.txt):
#   vsim -c -do vektor_uji.do                              (terminal)
#   do vektor_uji.do                                       (ModelSim GUI, jendela Wave ikut terisi)
# Folder hasil lain:  vsim -c -do "set OUT hasil/nama; do vektor_uji.do"
# Format input.txt dijelaskan di tb_vektor_uji.vhd.
onerror {if {[batch_mode]} {quit -f -code 1} else {abort all}}
if {![info exists OUT]} {set OUT hasil/manual}
file mkdir $OUT

# library kerja ditaruh di folder hasil supaya folder tb tetap bersih
set LIB hasil/work
if {![file exists $LIB]} {vlib $LIB}
foreach f {
    ../full_adder.vhd ../rca_n.vhd ../rca_12bit.vhd ../comparator_12bit.vhd ../dff_12bit.vhd
    ../head_types_pkg.vhd ../head_const_pkg.vhd ../mul_seq.vhd ../fc_layer.vhd ../argmax_unit.vhd
    ../cordic_hyp_pkg.vhd ../cordic_hyp.vhd ../exp_cordic.vhd ../softmax_pct.vhd ../head_top.vhd
    ../backbone_const_pkg.vhd ../weight_const.vhd ../fmap_reg.vhd
    ../mutliplier_12bit.vhd ../residual_stage_datapath.vhd ../residual_stage_fsm.vhd ../resnet_backbone.vhd
    ../input_loader_10x10.vhd ../sample_match.vhd ../bin2bcd_2d.vhd ../seg7_dec.vhd
    ../input_board_top.vhd
    tb_vektor_uji.vhd
} {
    vcom -93 -quiet -work $LIB $f
}

vsim -quiet -lib $LIB -t ns -wlf $OUT/gelombang.wlf -gFILE_IN=$OUT/input.txt -gFILE_OUT=$OUT/hasil.txt tb_vektor_uji

set T  /tb_vektor_uji
set B  $T/dut/backbone_u
set F1 "$B/g_stage(1)/fsm_u"
set D1 "$B/g_stage(1)/dp_u"

# sinyal yang berubah pelan: direkam sepanjang simulasi
set W_INPUT  [list $T/KEY $T/SW $T/dut/row_cnt]
set W_PROSES [list $T/LEDG $B/st_busy $T/dut/pass_no $T/dut/hd_busy]
set W_HASIL  [list $T/HEX3 $T/HEX2 $T/HEX1 $T/tampil_persen $T/tampil_digit]
# sinyal per clock: direkam hanya saat detail_on = '1' (12 us per sampel)
set W_DETAIL [list $T/CLOCK_50 $F1/w_ptr $D1/q7 $D1/w_q $B/st_mst $B/st_mdn $D1/mul_prod \
                   $B/st_acc $D1/acc_q $B/st_vld $B/st_rld $D1/v_reg $B/fm_we $B/waddr $B/fm_wdata]

vcd files $OUT/ringkas.vcd
vcd files $OUT/detail.vcd
foreach s [concat $W_INPUT $W_PROSES $W_HASIL $T/detail_on] {vcd add -file $OUT/ringkas.vcd $s; log $s}
foreach s $W_DETAIL {vcd add -file $OUT/detail.vcd $s; log $s}
log $F1/state
vcd off $OUT/detail.vcd

# VCD tidak bisa menyimpan tipe enum, jadi nama state FSM dicatat ke file teks
set fh [open $OUT/state.txt w]
when -label det_on "$T/detail_on == '1'" {
    vcd on $OUT/detail.vcd
    puts $fh "$now [examine $F1/state]"
    when -label st_ch "$F1/state'event" {puts $fh "$now [examine $F1/state]"}
}
when -label det_off "$T/detail_on'event and $T/detail_on == '0'" {
    vcd off $OUT/detail.vcd
    catch {nowhen st_ch}
}

if {![batch_mode]} {
    add wave -divider Input
    foreach s $W_INPUT {add wave $s}
    add wave -divider {Proses backbone}
    foreach s $W_PROSES {add wave $s}
    add wave -divider Hasil
    foreach s $W_HASIL {add wave $s}
    add wave -divider {Detail MAC (stage 1)}
    add wave $F1/state
    foreach s $W_DETAIL {add wave $s}
}

# peringatan numeric_std saat sinyal belum direset (t = 0) tidak relevan
set NumericStdNoWarnings 1
run 100 ns
set NumericStdNoWarnings 0
run -all
vcd flush $OUT/ringkas.vcd
vcd flush $OUT/detail.vcd
close $fh
if {[batch_mode]} {quit -f}
