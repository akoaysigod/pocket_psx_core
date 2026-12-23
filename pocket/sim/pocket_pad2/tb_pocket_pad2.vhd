-- pocket_psx controllers 1 and 2 -> the PSX core's pad inputs, with a stub PSX core (run.sh). APF's cont1_key /
-- cont2_key (clk_74a) get random keys and device types (cont2_key bits 27:16 random as well); after each change has
-- settled the stub core's inputs are checked:
--  * Key*(1) is controller 2's button (APF key bit order: 0 up, 1 down, 2 left, 3 right, 4 A = circle, 5 B = cross,
--    6 X = triangle, 7 Y = square, 8 L1, 9 R1, 10 L2, 11 R2, 12 L3, 13 R3, 14 select, 15 start)
--  * Key*(0) is controller 1's button (Core Settings at their defaults: pocket_buttons passes every key)
--  * PadPortEnable2 and PadPortDigital2 are '1' exactly for a docked game controller (type 2 or 3)
-- and every key of both players is seen pressed and released, port 2 plugged in and empty, every type tried.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity tb_pocket_pad2 is
   generic
   (
      STEPS : integer := 3000;
      SEED  : integer := 1
   );
end entity;

architecture sim of tb_pocket_pad2 is

   constant TICK : time := 2460500 fs;   -- clk1x / 12 (as pocket/sim/boot)
   signal clk1x, clk2x, clk3x : std_logic := '1';
   signal clk_74a, clkvid, clkpix : std_logic := '0';
   signal done : boolean := false;

   signal cont1_key, cont2_key : std_logic_vector(31 downto 0) := (others => '0');

   type tcram is record
      a : std_logic_vector(21 downto 16); dq_out, dq_in : std_logic_vector(15 downto 0); dq_oe : std_logic;
      clk, adv_n, cre, ce0_n, ce1_n, oe_n, we_n, ub_n, lb_n : std_logic;
   end record;
   signal c0, c1 : tcram;
   signal dq0, dq1 : std_logic_vector(15 downto 0);

begin

   -- clocks: clk1x / clk2x / clk3x edge aligned (one PLL), clk_74a and clkvid unrelated
   process
      variable n : integer := 0;
   begin
      while not done loop
         wait for TICK;
         n := n + 1;
         if (n mod 2 = 0) then clk3x <= not clk3x; end if;
         if (n mod 3 = 0) then clk2x <= not clk2x; end if;
         if (n mod 6 = 0) then clk1x <= not clk1x; end if;
         if (n = 12 * 1000) then n := 0; end if;
      end loop;
      wait;
   end process;
   clk_74a <= not clk_74a after 6734 ps when not done;
   clkvid  <= not clkvid after 9312 ps when not done;
   process (clkvid) begin if rising_edge(clkvid) then clkpix <= not clkpix; end if; end process;

   dut : entity work.pocket_psx
   port map
   (
      clk_74a => clk_74a, clk1x => clk1x, clk2x => clk2x, clk3x => clk3x, clkvid => clkvid, clkpix => clkpix,
      reset_n_74a => '0', pll_locked => '1', loading_74a => '0',
      bridge_addr => (others => '0'), bridge_wr => '0', bridge_wr_data => (others => '0'), bridge_rd => '0',
      memcard_rd_data => open,
      datatable_addr => open, datatable_q => (others => '0'), datatable_wren => open, datatable_data => open,
      dsr_read => open, dsr_id => open, dsr_offset => open, dsr_bridgeaddr => open, dsr_length => open, dsr_done => '0',
      cont1_key => cont1_key, cont2_key => cont2_key, loader_overflow => open,
      ss_supported => open, ss_start => '0', ss_start_ack => open, ss_start_busy => open,
      ss_start_ok => open, ss_start_err => open, ss_load => '0', ss_load_ack => open,
      ss_load_busy => open, ss_load_ok => open, ss_load_err => open,
      sdram_init => open, ram_refresh => open, ram_addr => open, ram_din => open, ram_be => open, ram_rd_req => open,
      ram_wr_req => open, ram_dma => open, ram_cntDMA => open, ram_cache => open, ram_dout32 => (others => '0'),
      ram_rd_ready => '0', ram_wr_ready => '0', cache_wr => (others => '0'), cache_data => (others => '0'),
      cache_addr => (others => '0'), dma_wr => '0', dma_reqprocessed => '0', dma_data => (others => '0'),
      dmafifo_adr => open, dmafifo_data => open, dmafifo_empty => open, dmafifo_read => '0',
      ch3_addr => open, ch3_din => open, ch3_be => open, ch3_req => open, ch3_rnw => open,
      ch3_dout => (others => '0'), ch3_ready => '0',
      cram0_a => c0.a, cram0_dq_out => c0.dq_out, cram0_dq_oe => c0.dq_oe, cram0_dq_in => c0.dq_in, cram0_clk => c0.clk,
      cram0_adv_n => c0.adv_n, cram0_cre => c0.cre, cram0_ce0_n => c0.ce0_n, cram0_ce1_n => c0.ce1_n, cram0_oe_n => c0.oe_n,
      cram0_we_n => c0.we_n, cram0_ub_n => c0.ub_n, cram0_lb_n => c0.lb_n,
      cram1_a => c1.a, cram1_dq_out => c1.dq_out, cram1_dq_oe => c1.dq_oe, cram1_dq_in => c1.dq_in, cram1_clk => c1.clk,
      cram1_adv_n => c1.adv_n, cram1_cre => c1.cre, cram1_ce0_n => c1.ce0_n, cram1_ce1_n => c1.ce1_n, cram1_oe_n => c1.oe_n,
      cram1_we_n => c1.we_n, cram1_ub_n => c1.ub_n, cram1_lb_n => c1.lb_n,
      video_rgb => open, video_de => open, video_skip => open, video_vs => open, video_hs => open,
      audio_lrck => '0', sound_left => open, sound_right => open
   );
   dq0 <= c0.dq_out when c0.dq_oe = '1' else (others => 'Z');
   dq1 <= c1.dq_out when c1.dq_oe = '1' else (others => 'Z');
   c0.dq_in <= dq0;
   c1.dq_in <= dq1;
   im0 : entity work.psram_model generic map (INIT => '0')
      port map (a => c0.a, dq => dq0, clk => c0.clk, cre => c0.cre, adv_n => c0.adv_n, ce0_n => c0.ce0_n, ce1_n => c0.ce1_n, oe_n => c0.oe_n, we_n => c0.we_n, ub_n => c0.ub_n, lb_n => c0.lb_n);
   im1 : entity work.psram_model generic map (INIT => '0')
      port map (a => c1.a, dq => dq1, clk => c1.clk, cre => c1.cre, adv_n => c1.adv_n, ce0_n => c1.ce0_n, ce1_n => c1.ce1_n, oe_n => c1.oe_n, we_n => c1.we_n, ub_n => c1.ub_n, lb_n => c1.lb_n);

   process
      -- the stub core's pad inputs
      alias kUp  is <<signal .tb_pocket_pad2.dut.ipsx.KeyUp       : std_logic_vector(1 downto 0)>>;
      alias kDn  is <<signal .tb_pocket_pad2.dut.ipsx.KeyDown     : std_logic_vector(1 downto 0)>>;
      alias kLt  is <<signal .tb_pocket_pad2.dut.ipsx.KeyLeft     : std_logic_vector(1 downto 0)>>;
      alias kRt  is <<signal .tb_pocket_pad2.dut.ipsx.KeyRight    : std_logic_vector(1 downto 0)>>;
      alias kCi  is <<signal .tb_pocket_pad2.dut.ipsx.KeyCircle   : std_logic_vector(1 downto 0)>>;
      alias kCr  is <<signal .tb_pocket_pad2.dut.ipsx.KeyCross    : std_logic_vector(1 downto 0)>>;
      alias kTr  is <<signal .tb_pocket_pad2.dut.ipsx.KeyTriangle : std_logic_vector(1 downto 0)>>;
      alias kSq  is <<signal .tb_pocket_pad2.dut.ipsx.KeySquare   : std_logic_vector(1 downto 0)>>;
      alias kL1  is <<signal .tb_pocket_pad2.dut.ipsx.KeyL1       : std_logic_vector(1 downto 0)>>;
      alias kR1  is <<signal .tb_pocket_pad2.dut.ipsx.KeyR1       : std_logic_vector(1 downto 0)>>;
      alias kL2  is <<signal .tb_pocket_pad2.dut.ipsx.KeyL2       : std_logic_vector(1 downto 0)>>;
      alias kR2  is <<signal .tb_pocket_pad2.dut.ipsx.KeyR2       : std_logic_vector(1 downto 0)>>;
      alias kL3  is <<signal .tb_pocket_pad2.dut.ipsx.KeyL3       : std_logic_vector(1 downto 0)>>;
      alias kR3  is <<signal .tb_pocket_pad2.dut.ipsx.KeyR3       : std_logic_vector(1 downto 0)>>;
      alias kSel is <<signal .tb_pocket_pad2.dut.ipsx.KeySelect   : std_logic_vector(1 downto 0)>>;
      alias kSt  is <<signal .tb_pocket_pad2.dut.ipsx.KeyStart    : std_logic_vector(1 downto 0)>>;
      alias en2  is <<signal .tb_pocket_pad2.dut.ipsx.PadPortEnable2  : std_logic>>;
      alias dig2 is <<signal .tb_pocket_pad2.dut.ipsx.PadPortDigital2 : std_logic>>;

      type tseen is array(0 to 1, 0 to 15) of std_logic_vector(1 downto 0);   -- (player, key): seen 0 / seen 1
      variable seen    : tseen := (others => (others => "00"));
      variable types   : std_logic_vector(15 downto 0) := (others => '0');
      variable en_seen : std_logic_vector(1 downto 0) := "00";
      variable s1, s2  : positive;
      variable r       : real;
      variable errors  : integer := 0;
      variable checks  : integer := 0;
      variable k1, k2  : std_logic_vector(15 downto 0);
      variable t1, t2  : integer;
      variable junk    : std_logic_vector(11 downto 0);
      variable got     : std_logic_vector(15 downto 0);
      variable exp_en  : std_logic;

      impure function rnd(n : integer) return integer is
      begin
         uniform(s1, s2, r);
         return integer(floor(r * real(n)));
      end function;

      impure function rndv(n : integer) return std_logic_vector is
      begin
         return std_logic_vector(to_unsigned(rnd(2 ** n), n));
      end function;

      -- the core's key inputs of one player, in APF key bit order
      impure function keys(p : integer) return std_logic_vector is
         variable v : std_logic_vector(15 downto 0);
      begin
         v := kSt(p) & kSel(p) & kR3(p) & kL3(p) & kR2(p) & kL2(p) & kR1(p) & kL1(p) &
              kSq(p) & kTr(p) & kCr(p) & kCi(p) & kRt(p) & kLt(p) & kDn(p) & kUp(p);
         return v;
      end function;

      procedure check(p : integer; exp : std_logic_vector(15 downto 0)) is
      begin
         got := keys(p);
         checks := checks + 1;
         if (got /= exp) then
            errors := errors + 1;
            if (errors <= 10) then
               report "player " & integer'image(p + 1) & ": keys " & to_hstring(got) & ", expected " & to_hstring(exp) severity error;
            end if;
         end if;
         for i in 0 to 15 loop
            if (exp(i) = '1') then seen(p, i)(1) := '1'; else seen(p, i)(0) := '1'; end if;
         end loop;
      end procedure;

   begin
      s1 := SEED; s2 := SEED * 31 + 7;
      wait for 2 us;
      for step in 1 to STEPS loop
         -- controller 1: the Pocket's own buttons (type 1) or a docked controller
         case rnd(3) is
            when 0      => t1 := 1;
            when 1      => t1 := 2;
            when others => t1 := 3;
         end case;
         -- controller 2: mostly nothing / a docked controller, sometimes any type
         case rnd(8) is
            when 0 | 1 | 2 => t2 := 0;
            when 3 | 4     => t2 := 2;
            when 5 | 6     => t2 := 3;
            when others    => t2 := rnd(16);
         end case;
         k1   := rndv(16);
         k2   := rndv(16);
         junk := rndv(12);
         wait until rising_edge(clk_74a);
         cont1_key <= std_logic_vector(to_unsigned(t1, 4)) & x"000" & k1;
         cont2_key <= std_logic_vector(to_unsigned(t2, 4)) & junk & k2;
         -- a few clk1x for the crossing (2 registers) and pocket_buttons (1)
         for i in 0 to 5 loop wait until rising_edge(clk1x); end loop;
         wait until falling_edge(clk1x);
         check(0, k1);
         check(1, k2);
         if (t2 = 2 or t2 = 3) then exp_en := '1'; else exp_en := '0'; end if;
         if (en2 /= exp_en or dig2 /= exp_en) then
            errors := errors + 1;
            if (errors <= 10) then
               report "type " & integer'image(t2) & ": PadPortEnable2 " & std_logic'image(en2) & ", PadPortDigital2 " &
                      std_logic'image(dig2) & ", expected " & std_logic'image(exp_en) severity error;
            end if;
         end if;
         if (exp_en = '1') then en_seen(1) := '1'; else en_seen(0) := '1'; end if;
         types(t2) := '1';
      end loop;
      for p in 0 to 1 loop
         for i in 0 to 15 loop
            if (seen(p, i) /= "11") then
               errors := errors + 1;
               report "player " & integer'image(p + 1) & " key " & integer'image(i) & " not seen both pressed and released" severity error;
            end if;
         end loop;
      end loop;
      if (en_seen /= "11" or types /= x"FFFF") then
         errors := errors + 1;
         report "coverage: port 2 plugged / empty " & to_string(en_seen) & ", types " & to_hstring(types) severity error;
      end if;
      report "DONE steps=" & integer'image(STEPS) & " checks=" & integer'image(checks) & " errors=" & integer'image(errors);
      if (errors = 0) then report "PASS"; else report "FAIL"; end if;
      done <= true;
      wait;
   end process;

end architecture;
