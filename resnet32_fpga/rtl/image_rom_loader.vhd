--------------------------------------------------------------------------------
-- image_rom_loader.vhd                               (urutan kompilasi: 4)
--
-- Input sistem lewat switch. SW[3:0] memilih citra uji di image ROM; saat FSM
-- di state LOAD, citra (kanal R, 32x32 = 1.024 byte) disalin ke buffer tujuan.
-- Byte piksel b disimpan sebagai aktivasi Q7.8 dengan raw = b (nilai b/256).
--   * sel dikunci saat start, jadi switch boleh diubah selama proses.
--   * sel >= NUM_IMAGES dibatasi ke citra terakhir.
--   * 1.024 + 2 siklus, lalu pulsa done.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.resnet32_pkg.all;
use work.image_rom_pkg.all;

entity image_rom_loader is
  port (
    clk     : in  std_logic;
    rst     : in  std_logic;
    start   : in  std_logic;
    sel     : in  std_logic_vector(3 downto 0);   -- dari switch (sudah tersinkron)
    done    : out std_logic := '0';
    wr_en   : out std_logic;
    wr_ofs  : out ofs_t := (others => '0');
    wr_data : out act_t
  );
end entity image_rom_loader;

architecture rtl of image_rom_loader is
  signal gen     : std_logic := '0';
  signal img     : natural range 0 to NUM_IMAGES - 1 := 0;
  signal idx     : natural range 0 to IMG_PIX - 1 := 0;
  signal v1      : std_logic := '0';
  signal ofs1    : natural range 0 to IMG_PIX - 1 := 0;
  signal pix1    : natural range 0 to 255 := 0;
  signal wr_en_i : std_logic := '0';
  signal busy    : std_logic := '0';
begin
  wr_en <= wr_en_i;

  process (clk)
    variable s : natural;
  begin
    if rising_edge(clk) then
      done    <= '0';
      wr_en_i <= '0';
      if rst = '1' then
        gen  <= '0';
        busy <= '0';
        v1   <= '0';
      elsif start = '1' then
        s := to_integer(unsigned(sel));
        if s > NUM_IMAGES - 1 then
          s := NUM_IMAGES - 1;
        end if;
        img  <= s;
        idx  <= 0;
        gen  <= '1';
        busy <= '1';
        v1   <= '0';
      else
        -- tahap 1: baca image ROM
        if gen = '1' then
          pix1 <= IMG_ROM(img * IMG_PIX + idx);
          ofs1 <= idx;
          v1   <= '1';
          if idx = IMG_PIX - 1 then
            gen <= '0';
          else
            idx <= idx + 1;
          end if;
        else
          v1 <= '0';
        end if;
        -- tahap 2: tulis ke buffer
        if v1 = '1' then
          wr_en_i <= '1';
          wr_ofs  <= to_unsigned(ofs1, FM_OFS_W);
          wr_data <= to_signed(pix1, ACT_W);
        end if;
        if busy = '1' and gen = '0' and v1 = '0' and wr_en_i = '0' then
          busy <= '0';
          done <= '1';
        end if;
      end if;
    end if;
  end process;
end architecture rtl;
