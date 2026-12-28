#!/bin/sh
# Runs all the testbenches with Icarus Verilog.
# The .vcd files end up in sim/ and can be opened with GTKWave.
cd "$(dirname "$0")"
mkdir -p sim && cp 3_Firmware/*.hex sim/ && cd sim
SRC="../1_Verilog_Source/alu.v ../1_Verilog_Source/cpu.v ../1_Verilog_Source/memory.v ../1_Verilog_Source/peripherals.v ../1_Verilog_Source/calc_top.v"
for t in tb_alu tb_keypad tb_cpu tb_top; do
  echo "===== $t"; iverilog -g2005 -o $t.out $SRC ../2_Testbenches/$t.v && vvp -n $t.out
done
