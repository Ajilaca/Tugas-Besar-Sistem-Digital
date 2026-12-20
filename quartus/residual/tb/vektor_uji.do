# Compile seluruh sistem board (input_board_top) + testbench test vector, lalu jalankan.
# Dari folder tb:
#   vsim -c -do vektor_uji.do            semua vektor
#   vsim -c -do "do vektor_uji.do 3"     hanya vektor nomor 3
# Di ModelSim GUI: cd ke folder tb, ketik  do vektor_uji.do
# Test vector diedit di tb_vektor_uji.vhd (tabel VEKTOR).
if {$argc > 0} {set pilih $1} else {set pilih -1}

if {![file exists work]} {vlib work}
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
    vcom -93 -quiet $f
}

vsim -quiet -gPILIH=$pilih work.tb_vektor_uji
# peringatan numeric_std saat sinyal belum direset (t = 0) tidak relevan
set NumericStdNoWarnings 1
run 100 ns
set NumericStdNoWarnings 0
run -all
if {[batch_mode]} {quit -f}
