#!/usr/bin/env bash
# run_sim.sh - kompilasi dan simulasi ResNet-32 dengan GHDL (VHDL-2008).
#
# Pemakaian (dari folder tb/):
#   ./run_sim.sh            # inferensi penuh citra SW = 0, dibandingkan dengan golden model
#   ./run_sim.sh 3          # citra SW = 3
#   ./run_sim.sh smoke      # uji singkat top level (pin board)
# Jalankan dulu python/golden_model.py agar data/expected_<SW>.txt tersedia.
# Satu inferensi sekitar 70 juta siklus: sekitar 25 menit dengan ghdl-llvm,
# lebih lama dengan backend mcode.
set -euo pipefail
ARG="${1:-0}"
HERE="$(cd "$(dirname "$0")" && pwd)"
RTL="$HERE/../rtl"
DATA="$HERE/../data/"
WORK="${WORK:-$HERE/work}"
GHDL="${GHDL:-$(command -v ghdl-llvm || command -v ghdl)}"
OPTS="--std=08 -frelaxed"

mkdir -p "$WORK"
cd "$WORK"
for f in resnet32_pkg image_rom_pkg memories image_rom_loader conv_unit bn_unit \
         eltwise_units head_units controller_fsm resnet32_datapath resnet32_top; do
  "$GHDL" -a $OPTS -O2 "$RTL/$f.vhd"
done
if [ "$ARG" = "smoke" ]; then
  "$GHDL" -a $OPTS -O2 "$HERE/tb_top_smoke.vhd"
  "$GHDL" -e $OPTS -O2 tb_top_smoke
  "$GHDL" -r $OPTS tb_top_smoke -gDATA_DIR="$DATA" --ieee-asserts=disable-at-0
else
  "$GHDL" -a $OPTS -O2 "$HERE/tb_resnet32.vhd"
  "$GHDL" -e $OPTS -O2 tb_resnet32
  "$GHDL" -r $OPTS tb_resnet32 -gSEL="$ARG" -gDATA_DIR="$DATA" --ieee-asserts=disable-at-0
fi
