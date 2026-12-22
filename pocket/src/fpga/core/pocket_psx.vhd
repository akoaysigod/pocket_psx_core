-- Analogue Pocket glue around the PSX core (VHDL part of the Pocket top level, instantiated by core_top.v):
--  * the PSX core with all MiSTer-only options tied off (psx_pocket_core, generated, see pocket/tools)
--  * VRAM / memory card buffer: the core's DDR3-style port served from the two PSRAMs (vram_psram)
--  * BIOS download: APF bridge writes (data slot 0, clk_74a) -> FIFO -> SDRAM channel 3 at the BIOS address
--  * SPU RAM: the core's spuram port on SDRAM channel 3 once the BIOS is loaded
--  * CD: track files streamed sector by sector from APF data slots (pocket_cd)
--  * memory card 1: the APF save slot (0x20000000) loaded into / read back from the core's card in PSRAM
--    (pocket_memcard)
--  * controller 1 (APF cont1_key) -> PSX digital pad, L2 / R2 also from button combos (pocket_buttons) as chosen in
--    Core Settings (interact.json: bridge writes to 0x80000000 / 0x80000004)
--  * controller 2 (APF cont2_key) -> PSX digital pad in port 2, plugged in while APF reports a docked game controller
--    there (type 2 or 3); otherwise port 2 is empty, as on a PlayStation with one pad
--  * video: core output (clkvid, 53.69 MHz, one pixel per video_ce) -> Pocket scaler signals on clkpix (half of
--    clkvid, same PLL; APF takes pixel clocks up to ~50 MHz), video_skip on clocks without a new pixel, scaler slot
--    0-4 = width 256/320/368/512/640 sent when DE falls
-- The SDRAM controller (rtl/sdram.sv), the PLL, the APF bridge and I2S audio are in core_top.v.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library altera_mf;
use altera_mf.altera_mf_components.all;

entity pocket_psx is
   port
   (
      clk_74a            : in  std_logic;
      clk1x              : in  std_logic;
      clk2x              : in  std_logic;
      clk3x              : in  std_logic;
      clkvid             : in  std_logic;
      clkpix             : in  std_logic;   -- clkvid / 2, phase aligned (Pocket pixel clock)
      -- 74a domain control
      reset_n_74a        : in  std_logic;   -- APF reset_n (released after the data slots are loaded)
      pll_locked         : in  std_logic;
      loading_74a        : in  std_logic;   -- APF is writing data slots
      -- APF bridge (clk_74a)
      bridge_addr        : in  std_logic_vector(31 downto 0);
      bridge_wr          : in  std_logic;
      bridge_wr_data     : in  std_logic_vector(31 downto 0);
      bridge_rd          : in  std_logic;
      memcard_rd_data    : out std_logic_vector(31 downto 0);   -- bridge read data for 0x2xxxxxxx and 0x5xxxxxxx
      -- APF data slot table and target command "data slot read" (core_bridge_cmd, clk_74a), for the CD
      datatable_addr     : out std_logic_vector(9 downto 0);
      datatable_q        : in  std_logic_vector(31 downto 0);
      datatable_wren     : out std_logic;
      datatable_data     : out std_logic_vector(31 downto 0);
      dsr_read           : out std_logic;
      dsr_id             : out std_logic_vector(15 downto 0);
      dsr_offset         : out std_logic_vector(31 downto 0);
      dsr_bridgeaddr     : out std_logic_vector(31 downto 0);
      dsr_length         : out std_logic_vector(31 downto 0);
      dsr_done           : in  std_logic;
      cont1_key          : in  std_logic_vector(31 downto 0);
      cont2_key          : in  std_logic_vector(31 downto 0);
      loader_overflow   : out std_logic;   -- sticky, for debugging (BIOS words lost)
      -- APF save states (core_bridge_cmd, clk_74a): the state is the bridge window 0x50000000-0x503FFFFF (see
      -- "save states" below). savestate_supported is always set: APF asks once, when the core loads (maybe before
      -- the save-state routine, data slot 0x10000000, is written); without the routine a save or load is refused
      ss_supported       : out std_logic := '1';
      ss_start           : in  std_logic;
      ss_start_ack       : out std_logic := '0';
      ss_start_busy      : out std_logic := '0';
      ss_start_ok        : out std_logic := '0';
      ss_start_err       : out std_logic := '0';
      ss_load            : in  std_logic;
      ss_load_ack        : out std_logic := '0';
      ss_load_busy       : out std_logic := '0';
      ss_load_ok         : out std_logic := '0';
      ss_load_err        : out std_logic := '0';
      -- SDRAM controller (rtl/sdram.sv in core_top.v), channels as on MiSTer: ch1 = core reads, ch2 = core
      -- writes, ch3 = BIOS download then SPU RAM
      sdram_init         : out std_logic;
      ram_refresh        : out std_logic;
      ram_addr           : out std_logic_vector(26 downto 0);
      ram_din            : out std_logic_vector(31 downto 0);
      ram_be             : out std_logic_vector(3 downto 0);
      ram_rd_req         : out std_logic;
      ram_wr_req         : out std_logic;
      ram_dma            : out std_logic;
      ram_cntDMA         : out std_logic_vector(1 downto 0);
      ram_cache          : out std_logic;
      ram_dout32         : in  std_logic_vector(31 downto 0);
      ram_rd_ready       : in  std_logic;
      ram_wr_ready       : in  std_logic;
      cache_wr           : in  std_logic_vector(3 downto 0);
      cache_data         : in  std_logic_vector(31 downto 0);
      cache_addr         : in  std_logic_vector(7 downto 0);
      dma_wr             : in  std_logic;
      dma_reqprocessed   : in  std_logic;
      dma_data           : in  std_logic_vector(31 downto 0);
      dmafifo_adr        : out std_logic_vector(26 downto 0);
      dmafifo_data       : out std_logic_vector(31 downto 0);
      dmafifo_empty      : out std_logic;
      dmafifo_read       : in  std_logic;
      ch3_addr           : out std_logic_vector(26 downto 0);
      ch3_din            : out std_logic_vector(31 downto 0);
      ch3_be             : out std_logic_vector(3 downto 0);
      ch3_req            : out std_logic;
      ch3_rnw            : out std_logic;
      ch3_dout           : in  std_logic_vector(31 downto 0);
      ch3_ready          : in  std_logic;
      -- PSRAM pins (dq split into out / output enable / in; joined in core_top.v)
      cram0_a            : out std_logic_vector(21 downto 16);
      cram0_dq_out       : out std_logic_vector(15 downto 0);
      cram0_dq_oe        : out std_logic;
      cram0_dq_in        : in  std_logic_vector(15 downto 0);
      cram0_clk          : out std_logic;
      cram0_adv_n        : out std_logic;
      cram0_cre          : out std_logic;
      cram0_ce0_n        : out std_logic;
      cram0_ce1_n        : out std_logic;
      cram0_oe_n         : out std_logic;
      cram0_we_n         : out std_logic;
      cram0_ub_n         : out std_logic;
      cram0_lb_n         : out std_logic;
      cram1_a            : out std_logic_vector(21 downto 16);
      cram1_dq_out       : out std_logic_vector(15 downto 0);
      cram1_dq_oe        : out std_logic;
      cram1_dq_in        : in  std_logic_vector(15 downto 0);
      cram1_clk          : out std_logic;
      cram1_adv_n        : out std_logic;
      cram1_cre          : out std_logic;
      cram1_ce0_n        : out std_logic;
      cram1_ce1_n        : out std_logic;
      cram1_oe_n         : out std_logic;
      cram1_we_n         : out std_logic;
      cram1_ub_n         : out std_logic;
      cram1_lb_n         : out std_logic;
      -- video to the Pocket scaler (clkvid domain)
      video_rgb          : out std_logic_vector(23 downto 0) := (others => '0');
      video_de           : out std_logic := '0';
      video_skip         : out std_logic := '0';
      video_vs           : out std_logic := '0';
      video_hs           : out std_logic := '0';
      -- audio: 48 kHz samples for sound_i2s (clk1x domain, signed), one per frame of its word clock audio_lrck
      audio_lrck         : in  std_logic;
      sound_left         : out std_logic_vector(15 downto 0);
      sound_right        : out std_logic_vector(15 downto 0)
   );
end entity;

architecture arch of pocket_psx is

   -- BIOS goes to SDRAM byte address 0x800000 (as on MiSTer), SPU RAM to 0x1000000
   constant BIOS_BASE    : unsigned(26 downto 0) := to_unsigned(16#0800000#, 27);
   constant SPURAM_BASE  : unsigned(26 downto 0) := to_unsigned(16#1000000#, 27);

   -- resets (two-flop synchronisers)
   signal rst74_s        : std_logic_vector(1 downto 0) := (others => '1');
   signal resetsync      : std_logic_vector(2 downto 0) := (others => '1');
   signal psx_reset      : std_logic := '1';
   signal loading_1x     : std_logic_vector(2 downto 0) := (others => '0');

   -- loader FIFO (BIOS, save-state routine, save-state load): {SDRAM word address(22:0), data(31:0)}
   signal fifo_wrreq     : std_logic;
   signal fifo_data      : std_logic_vector(54 downto 0);
   signal fifo_wrfull    : std_logic;
   signal fifo_rdreq     : std_logic := '0';
   signal fifo_q         : std_logic_vector(54 downto 0);
   signal fifo_rdempty   : std_logic;
   signal overflow       : std_logic := '0';
   type tLoad is (L_IDLE, L_READ, L_WRITE, L_WAIT, L_RDWAIT);
   signal lstate         : tLoad := L_IDLE;
   signal l_addr         : unsigned(26 downto 0) := (others => '0');
   signal l_req          : std_logic := '0';
   signal loader_busy    : std_logic;

   -- save states. The save / restore routine runs on the PSX CPU (rtl/cpu.vhd SS_VECTOR); it is loaded from data
   -- slot 0x10000000 into SDRAM 0x200000 (above main RAM, reached by the CPU only in psx_top's ss_mode) and keeps
   -- the CPU / register state it collects at SDRAM 0x220000. APF reads (save) or writes (load) the state through
   -- the bridge window 0x50000000 + offset:
   --   0x000000-0x1FFFFF main RAM (SDRAM 0x0000000)   0x200000-0x27FFFF SPU RAM (SDRAM 0x1000000)
   --   0x280000-0x29FFFF routine's state block (SDRAM 0x0220000)   0x300000-0x3FFFFF VRAM (PSRAM region 0,
   --   pocket_memcard). Save: the routine collects the register state, then the core is paused (frozen) while
   --   APF reads the window, and released after the last word is read. Load: the first bridge write into the
   --   window holds the core in reset; APF's load command then restarts it into the routine (ss_restore), which
   --   puts the register state back and returns into the game.
   constant SS_SIZE      : std_logic_vector(31 downto 0) := x"00400000";
   constant SS_CMD_ENTER : std_logic_vector(3 downto 0) := x"1";   -- routine entered (drop ss_req)
   constant SS_CMD_CAPT  : std_logic_vector(3 downto 0) := x"2";   -- state collected: freeze for APF to read
   constant SS_CMD_DONE  : std_logic_vector(3 downto 0) := x"3";   -- returning into the game
   constant SS_CMD_RETRY : std_logic_vector(3 downto 0) := x"4";   -- not at a safe point: raise ss_req again
   constant SS_CMD_BAD   : std_logic_vector(3 downto 0) := x"5";   -- load: not the routine's state format (error)
   type tSS is (SS_IDLE, SS_SAVE_REQ, SS_SAVE_RUN, SS_SAVE_FROZEN, SS_SAVE_RESUME, SS_LOAD_HOLD, SS_LOAD_WAIT,
                SS_LOAD_RUN);
   signal ss_state       : tSS := SS_IDLE;
   signal ss_timer       : unsigned(29 downto 0) := (others => '0');   -- bit 26: ~2 s at clk1x, bit 29: ~16 s
   signal ss_req         : std_logic := '0';
   signal ss_restore     : std_logic := '0';
   signal ss_pause       : std_logic := '0';
   signal ss_hold_reset  : std_logic := '0';
   signal ss_frozen      : std_logic := '0';   -- core paused for APF reads: SDRAM channel 3 is the reader's
   signal ss_released    : std_logic := '0';
   signal ss_status      : std_logic_vector(7 downto 0);
   signal ss_cmd         : std_logic_vector(7 downto 0);
   signal ss_cmd_we      : std_logic;
   signal core_paused    : std_logic;
   signal ss_start_s, ss_load_s : std_logic_vector(2 downto 0) := (others => '0');
   signal ss_ack_s, ss_lack_s, ss_busy_1x, ss_ok_1x, ss_err_1x, ss_lbusy_1x, ss_lok_1x, ss_lerr_1x : std_logic := '0';
   signal ss_out_s1, ss_out_s2 : std_logic_vector(7 downto 0) := (others => '0');
   -- bridge side (clk_74a)
   signal ss_helper      : std_logic := '0';   -- the routine's data slot was written
   signal ss_wr_tog      : std_logic := '0';   -- a bridge write into the window (load starts)
   signal ss_last_tog    : std_logic := '0';   -- APF read the window's last word (save done)
   signal ss_rd_1        : std_logic := '0';
   signal ss_rd_sdram    : std_logic := '0';   -- the last bridge read was an SDRAM word (else pocket_memcard's)
   signal ss_rd_tog      : std_logic := '0';
   signal ss_rd_addr     : std_logic_vector(22 downto 0) := (others => '0');
   signal ss_rd_data     : std_logic_vector(31 downto 0) := (others => '0');
   signal mc_rd_data     : std_logic_vector(31 downto 0);
   -- clk1x side of the bridge crossings
   signal ss_wr_s, ss_last_s, ss_rd_s, ss_rack_s : std_logic_vector(2 downto 0) := (others => '0');
   signal ss_helper_s    : std_logic_vector(1 downto 0) := "00";
   signal ss_rd_ack      : std_logic := '0';
   signal ss_rd_q        : std_logic_vector(31 downto 0) := (others => '0');
   signal l_rnw          : std_logic := '0';

   -- bridge address -> SDRAM byte address for the loader and the save-state reader; valid: 1 = BIOS / routine
   -- slot (write only), 2 = save-state window (SDRAM part)
   procedure map_sdram(a : in std_logic_vector(31 downto 0); valid : out integer range 0 to 2;
                       sa : out unsigned(24 downto 0)) is
   begin
      valid := 0;
      sa    := resize(unsigned(a(20 downto 0)), 25);                       -- main RAM: SDRAM 0x0000000
      if (a(31 downto 28) = x"0") then                                     -- BIOS (data slot 1)
         valid := 1;
         sa    := to_unsigned(16#0800000#, 25) or resize(unsigned(a(18 downto 0)), 25);
      elsif (a(31 downto 28) = x"1") then                                  -- save-state routine (data slot 3)
         valid := 1;
         sa    := to_unsigned(16#0200000#, 25) or resize(unsigned(a(15 downto 0)), 25);
      elsif (a(31 downto 28) = x"5" and a(27 downto 21) = "0000000") then  -- main RAM
         valid := 2;
      elsif (a(31 downto 28) = x"5" and a(27 downto 19) = "000000100") then -- SPU RAM
         valid := 2;
         sa    := to_unsigned(16#1000000#, 25) or resize(unsigned(a(18 downto 0)), 25);
      elsif (a(31 downto 28) = x"5" and a(27 downto 17) = "00000010100") then -- the routine's state block
         valid := 2;
         sa    := to_unsigned(16#0220000#, 25) or resize(unsigned(a(16 downto 0)), 25);   -- 128 KB aligned
      end if;
   end procedure;

   -- bring-up diagnostics (pocket_diag hex page, Select held): snapshots of the core's debug outputs
   -- (psx_top debug_out), refreshed every 2^24 clk1x (~0.5 s); 4 PC samples spread over that window
   constant DIAG_PAGE    : boolean := false;   -- hex diagnostics page while Select is held (bring-up builds)
   constant AUDIO_INTERP : boolean := false;   -- 8-tap 44.1 -> 48 kHz interpolation (175 ALMs, 1 M10K, 1 DSP)
   constant DIAG_ROWS    : integer := 8;
   signal core_debug     : std_logic_vector(255 downto 0);
   signal dbg_tick       : unsigned(23 downto 0) := (others => '0');
   signal diag_we        : std_logic := '0';
   signal diag_wa        : std_logic_vector(2 downto 0) := (others => '0');
   signal diag_wd        : std_logic_vector(31 downto 0) := (others => '0');
   signal snd_l, snd_r   : std_logic_vector(15 downto 0);
   signal snd_tick       : std_logic;
   signal snd_valid      : std_logic;
   signal core_rgb       : std_logic_vector(23 downto 0);
   signal core_de, core_skip, core_vs, core_hs : std_logic;

   -- CD
   signal cd_ready       : std_logic;
   signal cd_dt_addr     : std_logic_vector(9 downto 0);
   signal has_cd         : std_logic;
   signal cdready_1x     : std_logic_vector(2 downto 0) := (others => '0');
   signal hascd_1x       : std_logic_vector(1 downto 0) := (others => '0');
   signal cd_hps_req     : std_logic;
   signal cd_hps_lba     : std_logic_vector(31 downto 0);
   signal cd_hps_ack     : std_logic;
   signal cd_hps_write   : std_logic;
   signal cd_hps_data    : std_logic_vector(15 downto 0);
   signal trackinfo_data : std_logic_vector(31 downto 0);
   signal trackinfo_addr : std_logic_vector(8 downto 0);
   signal trackinfo_write: std_logic;

   -- memory card / PSRAM
   -- VRAM_CLK3X: vram_psram (and the memory card's PSRAM side) run on clk3x, so the PSRAM clock is clk3x / 2 =
   -- 50.8 MHz instead of clk2x / 2 = 33.9 MHz (same latency code 3, allowed up to 52 MHz); vram_cdc carries the
   -- core's clk2x requests over. GPU drawing with SotN-like loads: 17-27 % less time (sim/gpu_perf).
   -- On since 0.2 (tested on hardware). The falling-edge read capture (vram_psram IN_REG) needs the cram*_dq
   -- I/O-cell input registers (ap_core.qsf) and the PSRAM pin constraints (core_constraints.sdc), with which the
   -- fitter centres the sample point in the data window (docs/perf.md, section 4). False: the 0.1.4 path.
   constant VRAM_CLK3X   : boolean := true;
   function vclk_mhz(clk3x_on : boolean) return real is
   begin
      if clk3x_on then return 101.6064; else return 67.7376; end if;
   end function;
   signal clkv           : std_logic;   -- vram_psram / pocket_memcard PSRAM side clock
   signal vramrst_v      : std_logic_vector(1 downto 0) := (others => '1');
   signal v_busy, v_rd, v_we, v_dout_ready : std_logic;
   signal v_burstcnt, v_be : std_logic_vector(7 downto 0);
   signal v_addr         : std_logic_vector(24 downto 0);
   signal v_din, v_dout  : std_logic_vector(63 downto 0);
   signal mc_busy        : std_logic;
   signal mcbusy_1x      : std_logic_vector(2 downto 0) := (others => '1');
   signal mc_overflow    : std_logic;
   signal aux_req, aux_we, aux_done, card_write : std_logic;
   signal aux_addr       : std_logic_vector(20 downto 0);
   signal aux_din, aux_dout : std_logic_vector(31 downto 0);

   -- core memory interfaces
   signal core_ram_Adr   : std_logic_vector(24 downto 0);
   signal core_ram_ena   : std_logic;
   signal core_ram_rnw   : std_logic;
   signal core_dmafifo_adr : std_logic_vector(22 downto 0);
   signal ddr_burstcnt   : std_logic_vector(7 downto 0);
   signal ddr_addr       : std_logic_vector(28 downto 0);
   signal ddr_dout       : std_logic_vector(63 downto 0);
   signal ddr_dout_ready : std_logic;
   signal ddr_rd         : std_logic;
   signal ddr_din        : std_logic_vector(63 downto 0);
   signal ddr_be         : std_logic_vector(7 downto 0);
   signal ddr_we         : std_logic;
   signal ddr_busy       : std_logic;
   signal spu_dataWrite  : std_logic_vector(31 downto 0);
   signal spu_Adr        : std_logic_vector(18 downto 0);
   signal spu_be         : std_logic_vector(3 downto 0);
   signal spu_rnw        : std_logic;
   signal spu_ena        : std_logic;

   -- controller
   signal keys_s1, keys_s2 : std_logic_vector(15 downto 0) := (others => '0');
   signal keys_pad       : std_logic_vector(15 downto 0);
   signal keys2_s1, keys2_s2 : std_logic_vector(15 downto 0) := (others => '0');
   signal pad2_74        : std_logic := '0';   -- controller 2 is a docked game controller (clk_74a)
   signal pad2_s1, pad2_s2 : std_logic := '0';
   signal cfg_r2_74, cfg_l2_74 : std_logic_vector(1 downto 0) := "00";   -- Core Settings "R2 button" / "L2 button"
   signal cfg_s1, cfg_s2 : std_logic_vector(3 downto 0) := (others => '0');

   -- video
   signal hblank, vblank, hsync, vsync, video_ce : std_logic;
   signal video_r, video_g, video_b : std_logic_vector(7 downto 0);
   signal video_hResMode : std_logic_vector(2 downto 0);

begin

   ---------------------------------------------------------------- resets
   process (clk1x)
   begin
      if rising_edge(clk1x) then
         loading_1x <= loading_1x(1 downto 0) & loading_74a;
         resetsync  <= resetsync(1 downto 0) & ((not reset_n_74a) or (not pll_locked));
         cdready_1x <= cdready_1x(1 downto 0) & cd_ready;
         hascd_1x   <= hascd_1x(0) & has_cd;
         mcbusy_1x  <= mcbusy_1x(1 downto 0) & mc_busy;
         -- the core is held in reset while APF loads data slots, until the loader FIFOs are drained and until
         -- the CD track table is built
         psx_reset  <= resetsync(2) or loading_1x(2) or (not fifo_rdempty) or loader_busy or (not cdready_1x(2)) or
                       mcbusy_1x(2) or ss_hold_reset;
      end if;
   end process;
   sdram_init <= not pll_locked;

   ---------------------------------------------------------------- loader: bridge writes -> SDRAM
   -- APF writes 32-bit words of data slot 1 (BIOS) at bridge addresses 0x00000000.. (bridge_endian_little = 1),
   -- of the save-state routine at 0x10000000.., and of a save state to load at 0x50000000.. (see map_sdram).
   -- They go straight into the load FIFO (its RAM registers data and wrreq).
   process (all)
      variable v  : integer range 0 to 2;
      variable sa : unsigned(24 downto 0);
   begin
      map_sdram(bridge_addr, v, sa);
      fifo_data  <= std_logic_vector(sa(24 downto 2)) & bridge_wr_data;
      fifo_wrreq <= '0';
      if (bridge_wr = '1' and v /= 0 and fifo_wrfull = '0') then
         fifo_wrreq <= '1';
      end if;
   end process;

   process (clk_74a)
      variable v  : integer range 0 to 2;
      variable sa : unsigned(24 downto 0);
   begin
      if rising_edge(clk_74a) then
         map_sdram(bridge_addr, v, sa);
         if (bridge_wr = '1' and v /= 0 and fifo_wrfull = '1') then
            overflow <= '1';
         end if;
         if (bridge_wr = '1' and bridge_addr(31 downto 28) = x"1") then
            ss_helper <= '1';
         end if;
         -- save states: a write anywhere in the window starts a load; a read of its last word ends a save
         if (bridge_wr = '1' and bridge_addr(31 downto 28) = x"5") then
            ss_wr_tog <= not ss_wr_tog;
         end if;
         ss_rd_1 <= bridge_rd;
         if (bridge_rd = '1' and ss_rd_1 = '0') then
            if (v = 2) then
               ss_rd_sdram <= '1';
               ss_rd_addr  <= std_logic_vector(sa(24 downto 2));
               ss_rd_tog   <= not ss_rd_tog;
            elsif (bridge_addr(31 downto 28) = x"2" or bridge_addr(31 downto 28) = x"5") then
               ss_rd_sdram <= '0';
            end if;
            if (bridge_addr = x"503FFFFC") then
               ss_last_tog <= not ss_last_tog;
            end if;
         end if;
         ss_rack_s <= ss_rack_s(1 downto 0) & ss_rd_ack;
         if (ss_rack_s(2) /= ss_rack_s(1)) then
            ss_rd_data <= ss_rd_q;
         end if;
      end if;
   end process;
   ss_supported    <= '1';
   memcard_rd_data <= ss_rd_data when (ss_rd_sdram = '1') else mc_rd_data;
   loader_overflow <= overflow or mc_overflow;

   iloadfifo : dcfifo
   generic map
   (
      intended_device_family => "Cyclone V", lpm_numwords => 256, lpm_showahead => "OFF", lpm_type => "dcfifo",
      lpm_width => 55, lpm_widthu => 8, overflow_checking => "ON", rdsync_delaypipe => 4,
      underflow_checking => "ON", use_eab => "ON", wrsync_delaypipe => 4
   )
   port map
   (
      data => fifo_data, rdclk => clk1x, rdreq => fifo_rdreq, wrclk => clk_74a, wrreq => fifo_wrreq,
      q => fifo_q, rdempty => fifo_rdempty, wrfull => fifo_wrfull
   );

   -- loader writes (FIFO) and, while the core is frozen for a save, the save-state reader's single word reads
   process (clk1x)
   begin
      if rising_edge(clk1x) then
         fifo_rdreq   <= '0';
         ss_rd_s      <= ss_rd_s(1 downto 0) & ss_rd_tog;
         case (lstate) is
            when L_IDLE =>
               if (fifo_rdempty = '0' and fifo_rdreq = '0') then
                  fifo_rdreq <= '1';
                  lstate     <= L_READ;
               elsif (ss_rd_s(2) /= ss_rd_ack and ss_frozen = '1') then
                  l_addr   <= "00" & unsigned(ss_rd_addr) & "00";
                  l_rnw    <= '1';
                  l_req    <= '1';
                  lstate   <= L_RDWAIT;
               end if;
            when L_READ =>                 -- q is valid one clock after rdreq
               lstate <= L_WRITE;
            when L_WRITE =>
               l_addr   <= "00" & unsigned(fifo_q(54 downto 32)) & "00";
               l_rnw    <= '0';
               l_req    <= '1';
               lstate   <= L_WAIT;
            when L_WAIT =>
               l_req <= '0';             -- sdram.sv takes one request per one-cycle pulse
               if (ch3_ready = '1') then
                  lstate <= L_IDLE;
               end if;
            when L_RDWAIT =>
               l_req <= '0';
               if (ch3_ready = '1') then
                  ss_rd_q   <= ch3_dout;
                  ss_rd_ack <= ss_rd_s(2);
                  lstate    <= L_IDLE;
               end if;
         end case;
      end if;
   end process;

   -- writing (holds the core in reset); the save-state reader's reads (L_RDWAIT, core frozen) do not count
   loader_busy <= '1' when (lstate = L_READ or lstate = L_WRITE or lstate = L_WAIT) else '0';

   -- channel 3: loader while loading (core in reset) and save-state reader (core frozen), SPU RAM otherwise.
   -- sdram.sv takes one request per one-cycle ch3_req pulse and answers with one ch3_ready pulse, like the core's
   -- spuram_ena/spuram_done.
   ch3_addr <= std_logic_vector(l_addr) when (psx_reset = '1' or ss_frozen = '1') else std_logic_vector(SPURAM_BASE + resize(unsigned(spu_Adr), 27));
   -- the loader's write data is the FIFO word: q holds until the next rdreq, which waits for ch3_ready
   ch3_din  <= fifo_q(31 downto 0)      when (psx_reset = '1' or ss_frozen = '1') else spu_dataWrite;
   ch3_be   <= "1111"                   when (psx_reset = '1' or ss_frozen = '1') else spu_be;
   ch3_req  <= l_req                    when (psx_reset = '1' or ss_frozen = '1') else spu_ena;
   ch3_rnw  <= l_rnw                    when (psx_reset = '1' or ss_frozen = '1') else spu_rnw;

   ---------------------------------------------------------------- save states: APF handshake (clk1x)
   process (clk1x)
      variable cmd : std_logic_vector(3 downto 0);
   begin
      if rising_edge(clk1x) then
         ss_start_s <= ss_start_s(1 downto 0) & ss_start;
         ss_load_s  <= ss_load_s(1 downto 0) & ss_load;
         ss_wr_s    <= ss_wr_s(1 downto 0) & ss_wr_tog;
         ss_last_s  <= ss_last_s(1 downto 0) & ss_last_tog;
         ss_helper_s <= ss_helper_s(0) & ss_helper;
         ss_timer   <= ss_timer + 1;
         cmd        := x"0";
         if (ss_cmd_we = '1' and ss_cmd(7) = '0') then
            cmd := ss_cmd(3 downto 0);
         end if;

         -- acks: held until APF drops its request (APF waits for one before it does; the states below set them,
         -- after this, in the clock of the request's edge)
         if (ss_start_s(2) = '0') then ss_ack_s <= '0'; end if;
         if (ss_load_s(2) = '0') then ss_lack_s <= '0'; end if;
         -- a request while another one runs (APF should not send one, but it would wait for the ack forever):
         -- refused
         if (ss_state /= SS_IDLE and ss_start_s(1) = '1' and ss_start_s(2) = '0') then
            ss_ack_s <= '1'; ss_err_1x <= '1';
         end if;
         if (ss_state /= SS_IDLE and ss_state /= SS_LOAD_HOLD and ss_load_s(1) = '1' and ss_load_s(2) = '0') then
            ss_lack_s <= '1'; ss_lerr_1x <= '1';
         end if;

         case (ss_state) is
            when SS_IDLE =>
               ss_req    <= '0';
               ss_pause  <= '0';
               ss_frozen <= '0';
               if (ss_start_s(1) = '1' and ss_start_s(2) = '0' and ss_helper_s(1) = '0') then   -- no routine
                  ss_busy_1x <= '0'; ss_ok_1x <= '0'; ss_err_1x <= '1'; ss_ack_s <= '1';
               elsif (ss_start_s(1) = '1' and ss_start_s(2) = '0') then       -- APF: save
                  ss_busy_1x <= '1'; ss_ok_1x <= '0'; ss_err_1x <= '0'; ss_ack_s <= '1';
                  ss_req     <= '1';
                  ss_timer   <= (others => '0');
                  ss_state   <= SS_SAVE_REQ;
               elsif (ss_wr_s(2) /= ss_wr_s(1)) then                          -- APF writes a state to load
                  ss_hold_reset <= '1';
                  ss_lok_1x  <= '0'; ss_lerr_1x <= '0';
                  ss_state   <= SS_LOAD_HOLD;
               elsif (ss_load_s(1) = '1' and ss_load_s(2) = '0') then         -- load without data
                  ss_lack_s  <= '1'; ss_lerr_1x <= '1'; ss_lok_1x <= '0';
               end if;

            when SS_SAVE_REQ =>                                             -- wait for the routine to start
               if (cmd = SS_CMD_ENTER) then
                  ss_req   <= '0';
                  ss_state <= SS_SAVE_RUN;
               elsif (ss_timer(26) = '1') then
                  ss_req     <= '0';
                  ss_busy_1x <= '0'; ss_err_1x <= '1';
                  ss_state   <= SS_IDLE;
               end if;

            when SS_SAVE_RUN =>
               if (cmd = SS_CMD_CAPT) then
                  ss_pause <= '1';
                  ss_timer <= (others => '0');
                  ss_state <= SS_SAVE_FROZEN;
               elsif (cmd = SS_CMD_RETRY) then                                -- routine returned, try again
                  ss_req   <= '1';
                  ss_state <= SS_SAVE_REQ;
               elsif (cmd = SS_CMD_DONE) then
                  ss_busy_1x <= '0'; ss_err_1x <= '1';
                  ss_state   <= SS_IDLE;
               end if;

            when SS_SAVE_FROZEN =>                                          -- APF reads the window (~1.2 s or more)
               if (core_paused = '1' and ss_frozen = '0') then
                  ss_frozen  <= '1';
                  ss_busy_1x <= '0'; ss_ok_1x <= '1';
               end if;
               if (ss_frozen = '1' and (ss_last_s(2) /= ss_last_s(1) or ss_timer(ss_timer'left) = '1')) then
                  ss_frozen   <= '0';
                  ss_pause    <= '0';
                  ss_released <= '1';
                  ss_state    <= SS_SAVE_RESUME;
               elsif (ss_frozen = '0' and ss_timer(26) = '1') then            -- the core did not pause in ~2 s:
                  ss_pause    <= '0';                                       -- an error, the routine returns
                  ss_released <= '1';
                  ss_busy_1x  <= '0'; ss_err_1x <= '1';
                  ss_state    <= SS_SAVE_RESUME;
               end if;

            when SS_SAVE_RESUME =>
               if (cmd = SS_CMD_DONE) then
                  ss_released <= '0';
                  ss_state    <= SS_IDLE;
               end if;

            when SS_LOAD_HOLD =>                                            -- core in reset, APF writes
               if (ss_load_s(1) = '1' and ss_load_s(2) = '0' and ss_helper_s(1) = '0') then   -- no routine: the
                  ss_lack_s     <= '1'; ss_lerr_1x <= '1';                    -- core boots afresh
                  ss_hold_reset <= '0';
                  ss_state      <= SS_IDLE;
               elsif (ss_load_s(1) = '1' and ss_load_s(2) = '0') then
                  ss_lack_s   <= '1'; ss_lbusy_1x <= '1';
                  ss_state    <= SS_LOAD_WAIT;
               end if;

            when SS_LOAD_WAIT =>                                            -- last words written
               if (fifo_rdempty = '1' and lstate = L_IDLE and mcbusy_1x(2) = '0') then
                  ss_hold_reset <= '0';
                  ss_restore    <= '1';
                  ss_timer      <= (others => '0');
                  ss_state      <= SS_LOAD_RUN;
                  -- APF still holds the core in reset (a wake from sleep writes the state and asks for the load
                  -- before it lets the core run, and may wait for the result first): done as far as APF is concerned,
                  -- the routine runs when the reset ends
                  if (resetsync(2) = '1') then
                     ss_lbusy_1x <= '0'; ss_lok_1x <= '1';
                  end if;
               end if;

            when SS_LOAD_RUN =>                                             -- the routine restores the state
               if (psx_reset = '1') then                                    -- the time-out counts while the core runs
                  ss_timer <= (others => '0');
               end if;
               if (cmd = SS_CMD_DONE) then
                  ss_restore  <= '0';
                  ss_lbusy_1x <= '0'; ss_lok_1x <= '1';
                  ss_state    <= SS_IDLE;
               elsif (cmd = SS_CMD_BAD or ss_timer(26) = '1') then
                  ss_restore  <= '0';
                  ss_lbusy_1x <= '0'; ss_lok_1x <= '0'; ss_lerr_1x <= '1';
                  ss_state    <= SS_IDLE;
               end if;
         end case;

      end if;
   end process;

   ss_status <= "000000" & ss_released & ss_restore;

   -- to APF (clk_74a): levels through two registers
   process (clk_74a)
   begin
      if rising_edge(clk_74a) then
         ss_out_s1 <= ss_ack_s & ss_busy_1x & ss_ok_1x & ss_err_1x & ss_lack_s & ss_lbusy_1x & ss_lok_1x & ss_lerr_1x;
         ss_out_s2 <= ss_out_s1;
      end if;
   end process;
   ss_start_ack  <= ss_out_s2(7);
   ss_start_busy <= ss_out_s2(6);
   ss_start_ok   <= ss_out_s2(5);
   ss_start_err  <= ss_out_s2(4);
   ss_load_ack   <= ss_out_s2(3);
   ss_load_busy  <= ss_out_s2(2);
   ss_load_ok    <= ss_out_s2(1);
   ss_load_err   <= ss_out_s2(0);

   ---------------------------------------------------------------- controller 1
   -- Core Settings pickers (interact.json, written by APF when changed and at start for persisted values; 0 until
   -- then = the default): value in the low bits, also taken from the top byte in case it arrives byte-swapped
   process (clk_74a)
   begin
      if rising_edge(clk_74a) then
         if (bridge_wr = '1' and bridge_addr = x"80000000") then
            cfg_r2_74 <= bridge_wr_data(1 downto 0) or bridge_wr_data(25 downto 24);
         end if;
         if (bridge_wr = '1' and bridge_addr = x"80000004") then
            cfg_l2_74 <= bridge_wr_data(1 downto 0) or bridge_wr_data(25 downto 24);
         end if;
      end if;
   end process;

   process (clk1x)
   begin
      if rising_edge(clk1x) then
         keys_s1 <= cont1_key(15 downto 0);
         keys_s2 <= keys_s1;
         cfg_s1  <= cfg_r2_74 & cfg_l2_74;   -- static settings: a plain two-register sync is enough
         cfg_s2  <= cfg_s1;
      end if;
   end process;

   ibuttons : entity work.pocket_buttons
   port map (clk => clk1x, cfg_r2 => cfg_s2(3 downto 2), cfg_l2 => cfg_s2(1 downto 0), keys_in => keys_s2, keys_out => keys_pad);

   ---------------------------------------------------------------- controller 2
   -- cont2_key(31:28) is the device type: 0 nothing, 2 / 3 docked game controller (without / with analog), 4 / 5
   -- keyboard / mouse (other key bits). Port 2 has a digital pad only for 2 / 3. The type is decoded to one bit in
   -- clk_74a, so the crossing sees one bit change; the keys cross like controller 1's (each bit on its own: the game
   -- reads the pad once per frame). No L2 / R2 combos: a docked controller has L2 / R2.
   process (clk_74a)
   begin
      if rising_edge(clk_74a) then
         if (cont2_key(31 downto 28) = x"2" or cont2_key(31 downto 28) = x"3") then
            pad2_74 <= '1';
         else
            pad2_74 <= '0';
         end if;
      end if;
   end process;

   process (clk1x)
   begin
      if rising_edge(clk1x) then
         keys2_s1 <= cont2_key(15 downto 0);
         keys2_s2 <= keys2_s1;
         pad2_s1  <= pad2_74;
         pad2_s2  <= pad2_s1;
      end if;
   end process;

   ---------------------------------------------------------------- the core
   ipsx : entity work.psx_pocket_core
   port map
   (
      clk1x => clk1x, clk2x => clk2x, clk3x => clk3x, clkvid => clkvid,
      reset => psx_reset,
      hasCD => hascd_1x(1),
      isPaused => core_paused,
      pause => ss_pause,
      ss_req => ss_req, ss_restore => ss_restore, ss_status => ss_status, ss_cmd => ss_cmd, ss_cmd_we => ss_cmd_we,
      ram_refresh => ram_refresh, ram_dataWrite => ram_din, ram_dataRead32 => ram_dout32, ram_Adr => core_ram_Adr,
      ram_cntDMA => ram_cntDMA, ram_be => ram_be, ram_rnw => core_ram_rnw, ram_ena => core_ram_ena, ram_dma => ram_dma,
      ram_cache => ram_cache, ram_done => (ram_rd_ready or ram_wr_ready),
      ram_dmafifo_adr => core_dmafifo_adr, ram_dmafifo_data => dmafifo_data, ram_dmafifo_empty => dmafifo_empty,
      ram_dmafifo_read => dmafifo_read,
      cache_wr => cache_wr, cache_data => cache_data, cache_addr => cache_addr,
      dma_wr => dma_wr, dma_reqprocessed => dma_reqprocessed, dma_data => dma_data,
      DDRAM_BUSY => ddr_busy, DDRAM_BURSTCNT => ddr_burstcnt, DDRAM_ADDR => ddr_addr, DDRAM_DOUT => ddr_dout,
      DDRAM_DOUT_READY => ddr_dout_ready, DDRAM_RD => ddr_rd, DDRAM_DIN => ddr_din, DDRAM_BE => ddr_be, DDRAM_WE => ddr_we,
      trackinfo_data => trackinfo_data, trackinfo_addr => trackinfo_addr, trackinfo_write => trackinfo_write,
      resetFromCD => open,
      cd_hps_req => cd_hps_req, cd_hps_lba => cd_hps_lba, cd_hps_ack => cd_hps_ack, cd_hps_write => cd_hps_write,
      cd_hps_data => cd_hps_data,
      spuram_dataWrite => spu_dataWrite, spuram_Adr => spu_Adr, spuram_be => spu_be, spuram_rnw => spu_rnw,
      spuram_ena => spu_ena, spuram_dataRead => ch3_dout, spuram_done => (ch3_ready and not psx_reset and not ss_frozen),
      memcard_changed => open, saving_memcard => open,
      -- the card lives in PSRAM region 1 (loaded / read back by APF through pocket_memcard), so MiSTer's HPS
      -- load / save transfers are not used
      memcard1_load => '0', memcard_save => '0', memcard1_mounted => '0', memcard1_available => '1',
      memcard1_rd => open, memcard1_wr => open, memcard1_lba => open, memcard1_ack => '0', memcard1_write => '0',
      memcard1_addr => (others => '0'), memcard1_dataIn => (others => '0'), memcard1_dataOut => open,
      hsync => hsync, vsync => vsync, hblank => hblank, vblank => vblank, video_ce => video_ce,
      video_interlace => open, video_r => video_r, video_g => video_g, video_b => video_b,
      video_hResMode => video_hResMode,
      -- APF cont1_key / cont2_key: 0 up, 1 down, 2 left, 3 right, 4 A, 5 B, 6 X, 7 Y, 8 L1, 9 R1, 10 L2, 11 R2,
      -- 12 L3, 13 R3, 14 select, 15 start. PSX: cross = B, circle = A, square = Y, triangle = X.
      -- Key*(0): player 1 (port 1), Key*(1): player 2 (port 2)
      KeyUp => keys2_s2(0) & keys_pad(0), KeyDown => keys2_s2(1) & keys_pad(1),
      KeyLeft => keys2_s2(2) & keys_pad(2), KeyRight => keys2_s2(3) & keys_pad(3),
      KeyCircle => keys2_s2(4) & keys_pad(4), KeyCross => keys2_s2(5) & keys_pad(5),
      KeyTriangle => keys2_s2(6) & keys_pad(6), KeySquare => keys2_s2(7) & keys_pad(7),
      KeyL1 => keys2_s2(8) & keys_pad(8), KeyR1 => keys2_s2(9) & keys_pad(9),
      KeyL2 => keys2_s2(10) & keys_pad(10), KeyR2 => keys2_s2(11) & keys_pad(11),
      KeyL3 => keys2_s2(12) & keys_pad(12), KeyR3 => keys2_s2(13) & keys_pad(13),
      KeySelect => keys2_s2(14) & keys_pad(14), KeyStart => keys2_s2(15) & keys_pad(15),
      PadPortEnable2 => pad2_s2, PadPortDigital2 => pad2_s2,
      sound_out_left => snd_l, sound_out_right => snd_r, sound_tick => snd_tick, sound_valid => snd_valid,
      debug_out => core_debug
   );

   ram_addr    <= "00" & core_ram_Adr;
   ram_rd_req  <= core_ram_ena and core_ram_rnw;
   ram_wr_req  <= core_ram_ena and (not core_ram_rnw);
   dmafifo_adr <= "0000" & core_dmafifo_adr;

   -- APF data slot table (core_bridge_cmd, port a): pocket_cd reads the track sizes from it after each reset;
   -- afterwards the memory card's size is kept in it, entry 2 (data slot index 2 in data.json, not id 2) =
   -- words 4 (id) and 5 (size): APF saves a nonvolatile slot with the size in this table when the core exits,
   -- and without a save file loaded at start that size would be 0 (no save written)
   datatable_addr <= cd_dt_addr when (cd_ready = '0') else "0000000101";
   datatable_wren <= cd_ready;
   datatable_data <= x"00020000";   -- 128 KB memory card

   ---------------------------------------------------------------- CD image from APF data slots
   icd : entity work.pocket_cd
   generic map (TRACK_ID_BASE => 16, MAX_TRACKS => 24)
   port map
   (
      clk_74a => clk_74a, reset_n_74a => reset_n_74a, cd_ready => cd_ready, has_cd => has_cd,
      datatable_addr => cd_dt_addr, datatable_q => datatable_q,
      dsr_read => dsr_read, dsr_id => dsr_id, dsr_offset => dsr_offset, dsr_bridgeaddr => dsr_bridgeaddr,
      dsr_length => dsr_length, dsr_done => dsr_done,
      bridge_addr => bridge_addr, bridge_wr => bridge_wr, bridge_wr_data => bridge_wr_data,
      clk1x => clk1x, psx_reset => psx_reset,
      cd_hps_req => cd_hps_req, cd_hps_lba => cd_hps_lba, cd_hps_ack => cd_hps_ack, cd_hps_write => cd_hps_write,
      cd_hps_data => cd_hps_data,
      trackinfo_data => trackinfo_data, trackinfo_addr => trackinfo_addr, trackinfo_write => trackinfo_write
   );

   ---------------------------------------------------------------- memory card 1 file <-> PSRAM
   clkv <= clk3x when VRAM_CLK3X else clk2x;

   process (clkv)
   begin
      if rising_edge(clkv) then
         vramrst_v <= vramrst_v(0) & (not pll_locked);
      end if;
   end process;

   imemcard : entity work.pocket_memcard
   port map
   (
      clk_74a => clk_74a, bridge_addr => bridge_addr, bridge_wr => bridge_wr, bridge_wr_data => bridge_wr_data,
      bridge_rd => bridge_rd, bridge_rd_data => mc_rd_data, overflow => mc_overflow,
      clk2x => clkv, reset_2x => vramrst_v(1), busy => mc_busy,
      aux_req => aux_req, aux_we => aux_we, aux_addr => aux_addr, aux_din => aux_din, aux_dout => aux_dout,
      aux_done => aux_done, card_write => card_write
   );

   ---------------------------------------------------------------- VRAM / memory card buffer in PSRAM
   gvcdc : if VRAM_CLK3X generate
      icdc : entity work.vram_cdc
      port map
      (
         clk2x => clk2x, clk3x => clk3x,
         a_busy => ddr_busy, a_burstcnt => ddr_burstcnt, a_addr => ddr_addr(24 downto 0), a_dout => ddr_dout,
         a_dout_ready => ddr_dout_ready, a_rd => ddr_rd, a_din => ddr_din, a_be => ddr_be, a_we => ddr_we,
         b_busy => v_busy, b_burstcnt => v_burstcnt, b_addr => v_addr, b_dout => v_dout,
         b_dout_ready => v_dout_ready, b_rd => v_rd, b_din => v_din, b_be => v_be, b_we => v_we
      );
   end generate;
   gvdirect : if not VRAM_CLK3X generate
      ddr_busy <= v_busy; v_burstcnt <= ddr_burstcnt; v_addr <= ddr_addr(24 downto 0); ddr_dout <= v_dout;
      ddr_dout_ready <= v_dout_ready; v_rd <= ddr_rd; v_din <= ddr_din; v_be <= ddr_be; v_we <= ddr_we;
   end generate;

   -- not reset with the core: APF loads the memory card into it while the core is held in reset
   ivram : entity work.vram_psram
   generic map (CLOCK_SPEED => vclk_mhz(VRAM_CLK3X), IN_REG => VRAM_CLK3X)
   port map
   (
      clk => clkv, reset => vramrst_v(1),
      ddr_busy => v_busy, ddr_burstcnt => v_burstcnt, ddr_addr => v_addr, ddr_dout => v_dout,
      ddr_dout_ready => v_dout_ready, ddr_rd => v_rd, ddr_din => v_din, ddr_be => v_be, ddr_we => v_we,
      aux_req => aux_req, aux_we => aux_we, aux_addr => aux_addr, aux_din => aux_din, aux_dout => aux_dout,
      aux_done => aux_done, card_write => card_write,
      cram0_a => cram0_a, cram0_dq_out => cram0_dq_out, cram0_dq_oe => cram0_dq_oe, cram0_dq_in => cram0_dq_in,
      cram0_clk => cram0_clk, cram0_adv_n => cram0_adv_n, cram0_cre => cram0_cre, cram0_ce0_n => cram0_ce0_n,
      cram0_ce1_n => cram0_ce1_n, cram0_oe_n => cram0_oe_n, cram0_we_n => cram0_we_n, cram0_ub_n => cram0_ub_n,
      cram0_lb_n => cram0_lb_n,
      cram1_a => cram1_a, cram1_dq_out => cram1_dq_out, cram1_dq_oe => cram1_dq_oe, cram1_dq_in => cram1_dq_in,
      cram1_clk => cram1_clk, cram1_adv_n => cram1_adv_n, cram1_cre => cram1_cre, cram1_ce0_n => cram1_ce0_n,
      cram1_ce1_n => cram1_ce1_n, cram1_oe_n => cram1_oe_n, cram1_we_n => cram1_we_n, cram1_ub_n => cram1_ub_n,
      cram1_lb_n => cram1_lb_n
   );

   ---------------------------------------------------------------- video to the Pocket scaler
   ivideo : entity work.pocket_video
   port map
   (
      clkvid => clkvid, hblank => hblank, vblank => vblank, hsync => hsync, vsync => vsync, video_ce => video_ce,
      video_r => video_r, video_g => video_g, video_b => video_b, video_hResMode => video_hResMode,
      clkpix => clkpix, video_rgb => core_rgb, video_de => core_de, video_skip => core_skip,
      video_vs => core_vs, video_hs => core_hs
   );

   ---------------------------------------------------------------- audio, bring-up diagnostics screen
   -- the SPU's samples in order on the 44.1 kHz grid (queue: the SPU may finish one late); with INTERP 44.1 kHz ->
   -- 48 kHz interpolated as well (otherwise sound_i2s takes the newest sample at each frame, as before)
   iaudio48 : entity work.pocket_audio48
   generic map (INTERP => AUDIO_INTERP)
   port map
   (
      clk => clk1x, tick => snd_tick, valid => snd_valid, in_l => snd_l, in_r => snd_r, lrck => audio_lrck,
      out_l => sound_left, out_r => sound_right
   );

   gdiag : if DIAG_PAGE generate
      -- snapshots for the diagnostics page (clk1x), written into pocket_diag's value RAM: row 1 = psx_top debug_out
      -- word 0 at the start of a 2^24 clk1x (~0.5 s) window, rows 2-8 = words 1-7 at its end, so the rows stay still
      -- (the layout of debug_out is described in psx_top: profiling rows with POCKET_PROFILE, row 8 = CPU PC)
      process (clk1x)
      begin
         if rising_edge(clk1x) then
            dbg_tick <= dbg_tick + 1;
            diag_we  <= '0';
            if (dbg_tick = x"000000") then
               diag_we <= '1';
               diag_wa <= "000";
               diag_wd <= core_debug(31 downto 0);
            elsif (dbg_tick(23 downto 3) = "111111111111111111111" and dbg_tick(2 downto 0) /= "111") then
               diag_we <= '1';                                   -- FFFFF8..FFFFFE -> words 1..7
               diag_wa <= std_logic_vector(dbg_tick(2 downto 0) + 1);
               case dbg_tick(2 downto 0) is
                  when "000"  => diag_wd <= core_debug( 63 downto  32);
                  when "001"  => diag_wd <= core_debug( 95 downto  64);
                  when "010"  => diag_wd <= core_debug(127 downto  96);
                  when "011"  => diag_wd <= core_debug(159 downto 128);
                  when "100"  => diag_wd <= core_debug(191 downto 160);
                  when "101"  => diag_wd <= core_debug(223 downto 192);
                  when others => diag_wd <= core_debug(255 downto 224);
               end case;
            end if;
         end if;
      end process;

      idiag : entity work.pocket_diag
      generic map (ROWS => DIAG_ROWS)
      port map
      (
         clkpix => clkpix, val_clk => clk1x, val_we => diag_we, val_addr => diag_wa, val_data => diag_wd,
         select_key => cont1_key(14),
         core_rgb => core_rgb, core_de => core_de, core_skip => core_skip, core_vs => core_vs, core_hs => core_hs,
         video_rgb => video_rgb, video_de => video_de, video_skip => video_skip, video_vs => video_vs, video_hs => video_hs
      );
   end generate;

   -- release build: the core's picture goes straight to the video output (registered like pocket_diag does)
   gnodiag : if not DIAG_PAGE generate
      process (clkpix)
      begin
         if rising_edge(clkpix) then
            video_rgb  <= core_rgb;
            video_de   <= core_de;
            video_skip <= core_skip;
            video_vs   <= core_vs;
            video_hs   <= core_hs;
         end if;
      end process;
   end generate;

end architecture;
