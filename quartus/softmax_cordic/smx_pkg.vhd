-- Tipe, konstanta Q4.16, dan tabel konstanta CORDIC (logika kombinasional, bukan memori).
library ieee;
use ieee.std_logic_1164.all;

package smx_pkg is
    type x_array_t is array (0 to 9) of std_logic_vector(9 downto 0);
    constant C_INVK : std_logic_vector(20 downto 0) := "000010011010100011111";
    constant C_LN2  : std_logic_vector(20 downto 0) := "000001011000101110010";
    function u4(k : natural) return std_logic_vector;
    function lut_sh(m : std_logic; i : std_logic_vector(3 downto 0)) return std_logic_vector;
    function lut_ang(m : std_logic; i : std_logic_vector(3 downto 0)) return std_logic_vector;
end package smx_pkg;

package body smx_pkg is
    function u4(k : natural) return std_logic_vector is
        variable v : std_logic_vector(3 downto 0);
        variable n : natural := k;
    begin
        for b in 0 to 3 loop
            if n mod 2 = 1 then v(b) := '1'; else v(b) := '0'; end if;
            n := n / 2;
        end loop;
        return v;
    end function;

    function lut_sh(m : std_logic; i : std_logic_vector(3 downto 0)) return std_logic_vector is
        variable s : std_logic_vector(3 downto 0);
    begin
        if m = '1' then
            s := i;
        else
            case i is
                when "0000" => s := "0001";
                when "0001" => s := "0010";
                when "0010" => s := "0011";
                when "0011" => s := "0100";
                when "0100" => s := "0100";
                when "0101" => s := "0101";
                when "0110" => s := "0110";
                when "0111" => s := "0111";
                when "1000" => s := "1000";
                when "1001" => s := "1001";
                when "1010" => s := "1010";
                when "1011" => s := "1011";
                when "1100" => s := "1100";
                when "1101" => s := "1101";
                when "1110" => s := "1101";
                when others => s := "1110";
            end case;
        end if;
        return s;
    end function;

    function lut_ang(m : std_logic; i : std_logic_vector(3 downto 0)) return std_logic_vector is
        variable a : std_logic_vector(20 downto 0);
    begin
        if m = '0' then
            case i is
                when "0000" => a := "000001000110010011111";
                when "0001" => a := "000000100000101100011";
                when "0010" => a := "000000010000000101011";
                when "0011" => a := "000000001000000000101";
                when "0100" => a := "000000001000000000101";
                when "0101" => a := "000000000100000000001";
                when "0110" => a := "000000000010000000000";
                when "0111" => a := "000000000001000000000";
                when "1000" => a := "000000000000100000000";
                when "1001" => a := "000000000000010000000";
                when "1010" => a := "000000000000001000000";
                when "1011" => a := "000000000000000100000";
                when "1100" => a := "000000000000000010000";
                when "1101" => a := "000000000000000001000";
                when "1110" => a := "000000000000000001000";
                when others => a := "000000000000000000100";
            end case;
        else
            case i is
                when "0000" => a := "000100111000100000000";
                when "0001" => a := "000010011100010000000";
                when "0010" => a := "000001001110001000000";
                when "0011" => a := "000000100111000100000";
                when "0100" => a := "000000010011100010000";
                when "0101" => a := "000000001001110001000";
                when "0110" => a := "000000000100111000100";
                when "0111" => a := "000000000010011100010";
                when "1000" => a := "000000000001001110001";
                when "1001" => a := "000000000000100111000";
                when "1010" => a := "000000000000010011100";
                when "1011" => a := "000000000000001001110";
                when "1100" => a := "000000000000000100111";
                when "1101" => a := "000000000000000010011";
                when "1110" => a := "000000000000000001001";
                when others => a := "000000000000000000100";
            end case;
        end if;
        return a;
    end function;
end package body smx_pkg;
