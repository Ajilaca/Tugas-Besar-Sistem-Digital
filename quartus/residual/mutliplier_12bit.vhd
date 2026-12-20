library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity multiplier_12bit is
    port (
        clk   : in  std_logic;
        rst_n : in  std_logic;
        start : in  std_logic;
        a     : in  signed(11 downto 0); -- Q4.7 multiplicand
        b     : in  signed(11 downto 0); -- Q4.7 multiplier
        prod  : out signed(11 downto 0); -- Q4.7 product
        done  : out std_logic
    );
end entity multiplier_12bit;

architecture rtl of multiplier_12bit is
    -- 18 bit accumulator (dari Q9.14, kita tau bahwa product = A * B / 2^7 karena kuantisasi (ada rumusnya sendiri), maka berlaku juga prod = A >> 5 * B / 2^12 sehingga 
	 -- A dapat dialign, yakni ke A >> 5.
	 -- intermediate overflow and aligns Q4.7
    signal acc       : signed(17 downto 0);
    signal b_reg     : std_logic_vector(11 downto 0);
    signal count     : unsigned(3 downto 0);
    signal busy      : std_logic;

    signal a_aligned : signed(17 downto 0);
    signal next_sum  : signed(17 downto 0);
begin
    -- make register a aligned by padding to max 18 bit (Q9.14) by left shift
    a_aligned <= a(11) & a & "00000";

    comb_proc : process(acc, a_aligned, b_reg, count)
    begin
        if b_reg(to_integer(count)) = '1' then
            if count = 11 then
                next_sum <= acc - a_aligned; 
            else
                next_sum <= acc + a_aligned; 
            end if;
        else
            next_sum <= acc;
        end if;
    end process comb_proc;

    seq_proc : process(clk, rst_n)
    begin
        if rst_n = '0' then
            acc   <= (others => '0');
            b_reg <= (others => '0');
            count <= (others => '0');
            busy  <= '0';
            done  <= '0';
        elsif rising_edge(clk) then
            done <= '0';

            if start = '1' and busy = '0' then
                acc   <= (others => '0');
                b_reg <= std_logic_vector(b);
                count <= (others => '0');
                busy  <= '1';
            elsif busy = '1' then
                -- right shift agar bisa tambahin ke belakangnya
                acc <= next_sum(17) & next_sum(17 downto 1);

                if count = 11 then
                    busy <= '0';
                    done <= '1';
                else
                    count <= count + 1;
                end if;
            end if;
        end if;
    end process seq_proc;

    -- slicing
    prod <= acc(11 downto 0);

end architecture rtl;