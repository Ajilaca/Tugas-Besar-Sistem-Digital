-- DEBUG SAJA (tidak memengaruhi fungsi): sinyal probe bisa dibaca dari PC lewat JTAG
-- (In-System Sources and Probes, instance "INPT"). Hanya untuk Quartus/board.
-- Untuk simulasi ModelSim dipakai tb/debug_probe_sim.vhd (entity sama, isi kosong),
-- karena model simulasi altsource_probe punya port yang berbeda.
-- Urutan bit (MSB..LSB): valid | pct (7) | pred (4) | image (100) | row_cnt (4) | view (4) | found | idx (5) | full | SW (10)
library ieee;
use ieee.std_logic_1164.all;
library altera_mf;
use altera_mf.altera_mf_components.all;

entity debug_probe is
    port (probe : in std_logic_vector(136 downto 0));
end entity debug_probe;

architecture rtl of debug_probe is
begin
    issp_u : altsource_probe
        generic map (sld_auto_instance_index => "YES", sld_instance_index => 0, instance_id => "INPT",
                     probe_width => 137, source_width => 1, source_initial_value => "0",
                     enable_metastability => "YES")
        port map (probe => probe, source => open);
end architecture rtl;
