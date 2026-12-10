-- user_core_ent.vhd: Entity declaration of the user core to ensure consistent port names
-- Copyright (c) 2026 Universitaet Heidelberg, Institut fuer Technische Informatik (ZITI)
-- Author(s): Vladislav Valek <vladislav.valek@stud.uni-heidelberg.de>
--
-- SPDX-License-Identifier: CERN-OHL-P-2.0

library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

use work.math_pack.all;
use work.type_pack.all;
use work.combo_user_const.all;
use work.nvme_meta_pack.all;

entity USER_CORE is
    generic (
        -- MI parameters: width of data signals
        MI_WIDTH       : integer := 32;
        -- DMA: number of DMA streams
        DMA_STREAMS    : natural := 1;
        -- DMA: number of independent SQ/CQ queues (one per SSD) that the DMA is built with.
        -- Governs the width of NVME_RD_REQ_QID and of the QID field appended to NVME_WR_MFB_META.
        NUM_QUEUES     : natural := 1;
        -- DMA: number of PCIe endpoints, each draining its own read data on its own NVME_RD_MFB
        -- element. Queue q is served by endpoint queue_ep_f(q); must equal DMA_STREAMS.
        PCIE_ENDPOINTS : natural := 1;

        -- DMA MFB: number of regions in word
        DMA_MFB_REGIONS     : natural := 1;
        -- DMA MFB: number of blocks in region
        DMA_MFB_REGION_SIZE : natural := 8;
        -- MFB parameters: number of items in block
        DMA_MFB_BLOCK_SIZE  : natural := 8;
        -- MFB parameters: width of one item in bits
        DMA_MFB_ITEM_WIDTH  : natural := 8;

        -- TEST architecture only: build the line-rate read-data checker and the pattern-mode write
        -- payload (user_core_test_arch.vhd, data_check_g). Off, none of that logic exists.
        DATA_CHECK : boolean := false;

        -- HBM AXI3 port geometry, as core_logic drives hbm_ip (SIZE, BURST and RESP are fixed by AXI3).
        HBM_ADDR_WIDTH : natural := 34;
        HBM_DATA_WIDTH : natural := 256;
        HBM_ID_WIDTH   : natural := 6;
        HBM_LEN_WIDTH  : natural := 4;

        -- TEST architecture only: give the read-latency DATA_LOGGER its histogram, which the latency
        -- percentiles (calam_graph's hist field) are computed from.
        LAT_HIST_EN : boolean := false;

        FPGA_ID_WIDTH : integer := 16;
        DEVICE        : string  := "ULTRASCALE"
    );
    port (
        -- Custom user clock and reset
        USR_CLK : in std_logic;
        -- Driven from a clock tree and deasserted when the PLL in the MMCM locks
        USR_RST : in std_logic;

        DMA_CLK : in std_logic;
        -- Driven from the PCIe IP and deasserted when initialization of the link is done
        DMA_RST : in std_logic;

        -- =========================================================================================
        -- Memory Interface (MI) bus
        -- =========================================================================================
        MI_CLK : in std_logic;
        -- Driven from a clock tree and deasserted when the PLL in the MMCM locks
        MI_RST : in std_logic;

        -- data from master to slave (write data)
        MI_DWR  : in  std_logic_vector(MI_WIDTH-1 downto 0);
        -- slave address
        MI_ADDR : in  std_logic_vector(MI_WIDTH-1 downto 0);
        -- byte enable for write data
        MI_BE   : in  std_logic_vector((MI_WIDTH/8)-1 downto 0);
        -- read request
        MI_RD   : in  std_logic;
        -- write request
        MI_WR   : in  std_logic;
        -- ready of slave module
        MI_ARDY : out std_logic;
        -- data from slave to master (read data)
        MI_DRD  : out std_logic_vector(MI_WIDTH-1 downto 0);
        -- valid of MI_DRD data signal
        MI_DRDY : out std_logic;

        -- =========================================================================================
        -- Read operation submit interface
        -- =========================================================================================
        -- The size of data (0-based value).
        NVME_RD_REQ_LBA_NUM     : out std_logic_vector(7 downto 0);
        -- Pages the head request on each queue needs, so the DMA admits a queue against what
        -- that queue actually asks for rather than the largest read that could arrive. One element
        -- per queue: an 8 b LBA count is at most 32 pages.
        NVME_RD_REQ_NPAGES_ALL  : out slv_array_t(NUM_QUEUES -1 downto 0)(work.iuventus_sizing_pkg.RD_HEAD_NPAGES_W -1 downto 0);
        -- This is a LBA address (not a byte address) to the NVMe
        NVME_RD_REQ_LBA_PTR     : out std_logic_vector(63 downto 0);
        -- Per-queue handshake: at most one VLD bit, and it must be bit NVME_RD_REQ_QID. Accepted
        -- when VLD(QID) and RDY(QID) are both high.
        NVME_RD_REQ_VLD         : out std_logic_vector(NUM_QUEUES -1 downto 0);
        NVME_RD_REQ_RDY         : in  std_logic_vector(NUM_QUEUES -1 downto 0);
        -- Queue Identifier of the queue this read request targets (round-robin, see architecture)
        NVME_RD_REQ_QID         : out std_logic_vector(maximum(1, log2(NUM_QUEUES))-1 downto 0);
        -- Tag the accepted read was submitted under, qualified by CID_VLD. It arrives a few cycles
        -- after the accept, so it names the last accepted read, not the current handshake.
        NVME_RD_REQ_CID         : in  std_logic_vector(CQ_ENTRY_CMD_ID_W -1 downto 0);
        NVME_RD_REQ_CID_VLD     : in  std_logic;

        -- =========================================================================================
        -- Operation status interface
        -- =========================================================================================
        -- 0 for write, 1 for read
        NVME_OP_STAT_TYPE : in  std_logic;
        -- Identity of the reported command. CID is per-queue, so it names a command only together
        -- with QID. Neither is meaningful for CODE="10", an LBA-out-of-range rejection.
        NVME_OP_STAT_QID  : in  std_logic_vector(maximum(1, log2(NUM_QUEUES))-1 downto 0);
        NVME_OP_STAT_CID  : in  std_logic_vector(CQ_ENTRY_CMD_ID_W -1 downto 0);
        NVME_OP_STAT_CODE : in  std_logic_vector(1 downto 0);
        NVME_OP_STAT_VLD  : in  std_logic;

        -- =========================================================================================
        -- Read interface
        -- =========================================================================================
        -- One stream per endpoint: element e carries only the queues endpoint e serves.
        NVME_RD_MFB_DATA    : in  slv_array_t(DMA_STREAMS-1 downto 0)(DMA_MFB_REGIONS*DMA_MFB_REGION_SIZE*DMA_MFB_BLOCK_SIZE*DMA_MFB_ITEM_WIDTH-1 downto 0);
        -- Per region: bits [QID_W-1:0] = QID, bits above = CID (DMA_IUVENTUS drives CID & QID).
        -- Together they name the command whose data this frame carries.
        NVME_RD_MFB_META    : in  slv_array_t(DMA_STREAMS-1 downto 0)(DMA_MFB_REGIONS*(maximum(1, log2(NUM_QUEUES)) + CQ_ENTRY_CMD_ID_W) -1 downto 0);
        NVME_RD_MFB_SOF     : in  slv_array_t(DMA_STREAMS-1 downto 0)(DMA_MFB_REGIONS-1 downto 0);
        NVME_RD_MFB_EOF     : in  slv_array_t(DMA_STREAMS-1 downto 0)(DMA_MFB_REGIONS-1 downto 0);
        NVME_RD_MFB_SOF_POS : in  slv_array_t(DMA_STREAMS-1 downto 0)(DMA_MFB_REGIONS*maximum(1, log2(DMA_MFB_REGION_SIZE))-1 downto 0);
        NVME_RD_MFB_EOF_POS : in  slv_array_t(DMA_STREAMS-1 downto 0)(DMA_MFB_REGIONS*log2(DMA_MFB_REGION_SIZE*DMA_MFB_BLOCK_SIZE)-1 downto 0);
        NVME_RD_MFB_SRC_RDY : in  std_logic_vector(DMA_STREAMS-1 downto 0);
        NVME_RD_MFB_DST_RDY : out std_logic_vector(DMA_STREAMS-1 downto 0);

        -- ==============================
        -- Write interface: although the data size seems unlimited, the maximum is 128 KiB, or 256
        -- LBAs/32 pages
        -- ==============================
        -- One stream per endpoint: element e may only carry frames of the queues endpoint e serves.
        NVME_WR_MFB_DATA    : out slv_array_t(DMA_STREAMS-1 downto 0)(DMA_MFB_REGIONS*DMA_MFB_REGION_SIZE*DMA_MFB_BLOCK_SIZE*DMA_MFB_ITEM_WIDTH-1 downto 0);
        -- Per region: bits [SQE_LBA_PTR_W-1:0] = LBA address to which data should be written;
        -- bits [SQE_LBA_PTR_W+QID_W-1:SQE_LBA_PTR_W] = Queue Identifier this write request targets
        NVME_WR_MFB_META    : out slv_array_t(DMA_STREAMS-1 downto 0)(DMA_MFB_REGIONS*(SQE_LBA_PTR_W + maximum(1, log2(NUM_QUEUES))) -1 downto 0);
        NVME_WR_MFB_SOF     : out slv_array_t(DMA_STREAMS-1 downto 0)(DMA_MFB_REGIONS-1 downto 0);
        NVME_WR_MFB_EOF     : out slv_array_t(DMA_STREAMS-1 downto 0)(DMA_MFB_REGIONS-1 downto 0);
        NVME_WR_MFB_SOF_POS : out slv_array_t(DMA_STREAMS-1 downto 0)(DMA_MFB_REGIONS*maximum(1, log2(DMA_MFB_REGION_SIZE))-1 downto 0);
        NVME_WR_MFB_EOF_POS : out slv_array_t(DMA_STREAMS-1 downto 0)(DMA_MFB_REGIONS*log2(DMA_MFB_REGION_SIZE*DMA_MFB_BLOCK_SIZE)-1 downto 0);
        NVME_WR_MFB_SRC_RDY : out std_logic_vector(DMA_STREAMS-1 downto 0);
        NVME_WR_MFB_DST_RDY : in  std_logic_vector(DMA_STREAMS-1 downto 0);

        -- =========================================================================================
        -- HBM port: one AXI3 master on its own pseudo-channel, in DMA_CLK
        -- =========================================================================================
        -- HBM initialisation done, synchronised to DMA_CLK; nothing may be issued before it.
        HBM_READY : in std_logic;
        -- The port's own reset, in DMA_CLK, held until the port clocks run; it outlasts DMA_RST.
        HBM_RESET : in std_logic;

        HBM_AXI_ARADDR       : out std_logic_vector(HBM_ADDR_WIDTH-1 downto 0);
        HBM_AXI_ARBURST      : out std_logic_vector(1 downto 0);
        HBM_AXI_ARID         : out std_logic_vector(HBM_ID_WIDTH-1 downto 0);
        HBM_AXI_ARLEN        : out std_logic_vector(HBM_LEN_WIDTH-1 downto 0);
        HBM_AXI_ARSIZE       : out std_logic_vector(2 downto 0);
        HBM_AXI_ARVALID      : out std_logic;
        HBM_AXI_ARREADY      : in  std_logic;
        HBM_AXI_AWADDR       : out std_logic_vector(HBM_ADDR_WIDTH-1 downto 0);
        HBM_AXI_AWBURST      : out std_logic_vector(1 downto 0);
        HBM_AXI_AWID         : out std_logic_vector(HBM_ID_WIDTH-1 downto 0);
        HBM_AXI_AWLEN        : out std_logic_vector(HBM_LEN_WIDTH-1 downto 0);
        HBM_AXI_AWSIZE       : out std_logic_vector(2 downto 0);
        HBM_AXI_AWVALID      : out std_logic;
        HBM_AXI_AWREADY      : in  std_logic;
        HBM_AXI_WDATA        : out std_logic_vector(HBM_DATA_WIDTH-1 downto 0);
        HBM_AXI_WDATA_PARITY : out std_logic_vector(HBM_DATA_WIDTH/8-1 downto 0);
        HBM_AXI_WLAST        : out std_logic;
        HBM_AXI_WSTRB        : out std_logic_vector(HBM_DATA_WIDTH/8-1 downto 0);
        HBM_AXI_WVALID       : out std_logic;
        HBM_AXI_WREADY       : in  std_logic;
        HBM_AXI_BID          : in  std_logic_vector(HBM_ID_WIDTH-1 downto 0);
        HBM_AXI_BRESP        : in  std_logic_vector(1 downto 0);
        HBM_AXI_BVALID       : in  std_logic;
        HBM_AXI_BREADY       : out std_logic;
        HBM_AXI_RDATA        : in  std_logic_vector(HBM_DATA_WIDTH-1 downto 0);
        HBM_AXI_RID          : in  std_logic_vector(HBM_ID_WIDTH-1 downto 0);
        HBM_AXI_RLAST        : in  std_logic;
        HBM_AXI_RRESP        : in  std_logic_vector(1 downto 0);
        HBM_AXI_RVALID       : in  std_logic;
        HBM_AXI_RREADY       : out std_logic;

        -- =========================================================================================
        -- Status signals
        -- =========================================================================================
        -- driven by USR_CLK
        PCIE_LINK_UP : in std_logic;
        -- driven by MI_CLK
        FPGA_ID      : in std_logic_vector(FPGA_ID_WIDTH -1 downto 0);
        -- driven by MI_CLK
        FPGA_ID_VLD  : in std_logic
    );
end entity;
