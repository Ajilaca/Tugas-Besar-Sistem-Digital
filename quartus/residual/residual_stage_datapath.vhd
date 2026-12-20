-- Datapath satu stage residual (konvolusi, ReLU, penjumlahan shortcut, dan GAP di stage 3), dipasang 3 kali di resnet_backbone.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.head_types_pkg.all;
use work.backbone_const_pkg.all;

entity residual_stage_datapath is
    generic (STAGE : integer range 1 to 3 := 1);
    port (
        clk           : in  std_logic;
        rst_n         : in  std_logic;
        w_addr        : in  std_logic_vector(11 downto 0);
        src_img       : in  std_logic;
        img_q         : in  std_logic;
        fm_q8         : in  std_logic_vector(7 downto 0);
        act_zero      : out std_logic;
        acc_load_bias : in  std_logic;
        mul_start     : in  std_logic;
        mul_done      : out std_logic;
        acc_en        : in  std_logic;
        relu          : in  std_logic;
        v_load        : in  std_logic;
        res_load      : in  std_logic;
        gap_add       : in  std_logic;
        gap_last      : in  std_logic;
        gap_idx       : in  std_logic_vector(3 downto 0);
        fm_wdata      : out std_logic_vector(7 downto 0);
        gap           : out gap_vec_t
    );
end entity residual_stage_datapath;

architecture structural of residual_stage_datapath is
    constant AW : integer := ACC_W(STAGE);

    signal w_q        : std_logic_vector(11 downto 0);
    signal q7         : std_logic_vector(6 downto 0);
    signal mul_prod   : std_logic_vector(18 downto 0);
    signal prod_ext   : std_logic_vector(AW - 1 downto 0);
    signal bias_ext   : std_logic_vector(AW - 1 downto 0);
    signal acc_q      : std_logic_vector(AW - 1 downto 0);
    signal acc_sum    : std_logic_vector(AW - 1 downto 0);
    signal acc_rnd    : std_logic_vector(AW - 1 downto 0);
    signal rnd_const  : std_logic_vector(AW - 1 downto 0);
    signal v_sat      : std_logic_vector(11 downto 0);
    signal relu_lt_zero : std_logic;
    signal v_conv     : std_logic_vector(11 downto 0);
    signal v_reg      : std_logic_vector(11 downto 0);
    signal v_d        : std_logic_vector(11 downto 0);
    signal v_en       : std_logic;
    signal fm_q12     : std_logic_vector(11 downto 0);
    signal res_sum    : std_logic_vector(11 downto 0);
    signal res_ovf    : std_logic;
    signal v_res      : std_logic_vector(11 downto 0);
    signal v_reg13    : std_logic_vector(12 downto 0);
    signal v_rnd13    : std_logic_vector(12 downto 0);

    constant ZERO12 : std_logic_vector(11 downto 0) := (others => '0');
    constant MAX12  : std_logic_vector(11 downto 0) := "011111111111";
    constant MIN12  : std_logic_vector(11 downto 0) := "100000000000";
begin
    wc_u : entity work.weight_const generic map (STAGE => STAGE)
        port map (clk => clk, addr => w_addr, q => w_q);

    q7 <= ("0" & img_q & "00000") when src_img = '1' else fm_q8(6 downto 0);
    act_zero <= '1' when q7 = "0000000" else '0';

    mul_inst : entity work.multiplier_12bit
        port map (clk => clk, rst_n => rst_n, start => mul_start, a => w_q, b => q7,
                  prod => mul_prod, done => mul_done);

    prod_ext <= std_logic_vector(resize(signed(mul_prod), AW));
    bias_ext <= std_logic_vector(shift_left(resize(signed(w_q), AW), 5));

    rca_acc : entity work.rca_n generic map (N => AW)
        port map (a => acc_q, b => prod_ext, cin => '0', sum => acc_sum, cout => open, overflow => open);

    process (clk, rst_n)
    begin
        if rst_n = '0' then
            acc_q <= (others => '0');
        elsif rising_edge(clk) then
            if acc_load_bias = '1' then
                acc_q <= bias_ext;
            elsif acc_en = '1' then
                acc_q <= acc_sum;
            end if;
        end if;
    end process;

    rnd_const <= std_logic_vector(to_unsigned(16, AW));
    rca_rnd : entity work.rca_n generic map (N => AW)
        port map (a => acc_q, b => rnd_const, cin => '0', sum => acc_rnd, cout => open, overflow => open);

    process (acc_rnd)
        variable q    : std_logic_vector(AW - 6 downto 0);
        variable sama : boolean;
    begin
        q := acc_rnd(AW - 1 downto 5);
        sama := true;
        for i in 11 to AW - 6 loop
            if q(i) /= q(11) then
                sama := false;
            end if;
        end loop;
        if sama then
            v_sat <= q(11 downto 0);
        elsif q(AW - 6) = '1' then
            v_sat <= MIN12;
        else
            v_sat <= MAX12;
        end if;
    end process;

    relu_cmp_inst : entity work.comparator_12bit
        port map (a => v_sat, b => ZERO12, lt_flag => relu_lt_zero);
    v_conv <= ZERO12 when (relu = '1' and relu_lt_zero = '1') else v_sat;

    fm_q12 <= fm_q8(7) & fm_q8(7) & fm_q8 & "00";
    rca_res : entity work.rca_12bit
        port map (a => v_reg, b => fm_q12, sum => res_sum, overflow => res_ovf);
    v_res <= MAX12  when res_ovf = '1' and res_sum(11) = '1' else
             ZERO12 when res_ovf = '1' else
             ZERO12 when res_sum(11) = '1' else
             res_sum;

    v_d  <= v_conv when v_load = '1' else v_res;
    v_en <= v_load or res_load;
    v_dff_inst : entity work.dff_12bit
        port map (clk => clk, d => v_d, en => v_en, q => v_reg);

    v_reg13 <= v_reg(11) & v_reg;
    rca_fmr : entity work.rca_n generic map (N => 13)
        port map (a => v_reg13, b => "0000000000010", cin => '0', sum => v_rnd13, cout => open, overflow => open);
    fm_wdata <= v_rnd13(9 downto 2) when v_rnd13(12 downto 9) = "0000" or v_rnd13(12 downto 9) = "1111" else
                "10000000" when v_rnd13(12) = '1' else
                "01111111";

    g_gap : if STAGE = 3 generate
        signal gap_acc, gap_sum, v_reg16 : std_logic_vector(15 downto 0);
        signal gap_r : gap_vec_t;
    begin
        v_reg16 <= "0000" & v_reg;
        rca_gap : entity work.rca_n generic map (N => 16)
            port map (a => gap_acc, b => v_reg16, cin => '0', sum => gap_sum, cout => open, overflow => open);

        process (clk, rst_n)
        begin
            if rst_n = '0' then
                gap_acc <= (others => '0');
                gap_r   <= (others => (others => '0'));
            elsif rising_edge(clk) then
                if gap_add = '1' then
                    if gap_last = '1' then
                        gap_acc <= (others => '0');
                        if gap_sum(15 downto 13) = "000" then
                            gap_r(to_integer(unsigned(gap_idx))) <= gap_sum(13 downto 0);
                        else
                            gap_r(to_integer(unsigned(gap_idx))) <= "01111111111111";
                        end if;
                    else
                        gap_acc <= gap_sum;
                    end if;
                end if;
            end if;
        end process;
        gap <= gap_r;
    end generate;

    g_nogap : if STAGE /= 3 generate
        gap <= (others => (others => '0'));
    end generate;
end architecture structural;
