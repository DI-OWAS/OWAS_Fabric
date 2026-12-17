`timescale 1ns / 1ps

(* FABulous, BelMap,
    WRITE_LOCK     = 0,
    WRITE_LOCK_1   = 1,
    WRITE_LOCK_2   = 2,
    WRITE_LOCK_3   = 3,
    WRITE_LOCK_4   = 4,
    WRITE_LOCK_5   = 5,
    WRITE_LOCK_6   = 6,
    WRITE_LOCK_7   = 7,
    BYPASS_IN_REG  = 8,
    BYPASS_OUT_REG = 9,
    STATIC_RE_EN   = 10,
    STATIC_RE_VAL  = 11
*)
module NPU_ACCUM_SRAM_BEL #(
    parameter integer NoConfigBits = 12
)(
    // =========================================================================
    // NPU Facing Pins (External Macro Boundary - Used for Bank A and Bank B)
    // =========================================================================
    (* FABulous, EXTERNAL *) output wire [8:0]  NPU_ADDR,
    (* FABulous, EXTERNAL *) output wire [7:0]  NPU_WE,
    (* FABulous, EXTERNAL *) output wire        NPU_RE,
    (* FABulous, EXTERNAL *) output wire [31:0] NPU_WDATA,
    (* FABulous, EXTERNAL *) output wire [2:0]  NPU_READ_BANK_SEL,
    (* FABulous, EXTERNAL *) input  wire [31:0] NPU_RDATA,

    // =========================================================================
    // Fabric Facing Pins (Switch Matrix Routing)
    // =========================================================================
    input  wire [8:0]  FAB_ADDR,
    input  wire [7:0]  FAB_WE,
    input  wire        FAB_RE,
    input  wire [31:0] FAB_WDATA,
    input  wire [2:0]  FAB_READ_BANK_SEL,
    output wire [31:0] FAB_RDATA,

    // =========================================================================
    // Global User Clock (Dedicated Fabric Net)
    // =========================================================================
    (* FABulous, EXTERNAL, SHARED_PORT *) input wire UserCLK,

    // =========================================================================
    // Static Configuration Bits
    // =========================================================================
    (* FABulous, GLOBAL *) input wire [NoConfigBits-1:0] ConfigBits
);

    // -------------------------------------------------------------------------
    // Bits 7:0: WRITE_LOCK[7:0] -> Per-lane write lock (1 = clamps WE[i] to 0)
    // Bit 8:    BYPASS_IN_REG   -> Register bypass on NPU_RDATA -> FAB_RDATA (0 = reg)
    // Bit 9:    BYPASS_OUT_REG  -> Register bypass on FAB_* -> NPU_* (0 = reg)
    // Bit 10:   STATIC_RE_EN    -> Overrides FAB_RE with STATIC_RE_VAL (0 = dynamic)
    // Bit 11:   STATIC_RE_VAL   -> Static RE value when STATIC_RE_EN=1 (0 = READ_LOCK, 1 = ALWAYS_RE)
    // -------------------------------------------------------------------------
    wire [7:0] WRITE_LOCK     = ConfigBits[7:0];
    wire       BYPASS_IN_REG  = ConfigBits[8];
    wire       BYPASS_OUT_REG = ConfigBits[9];
    wire       STATIC_RE_EN   = ConfigBits[10];
    wire       STATIC_RE_VAL  = ConfigBits[11];

    wire [7:0] active_we = FAB_WE & ~WRITE_LOCK;
    wire       active_re = STATIC_RE_EN ? STATIC_RE_VAL : FAB_RE;

    reg [8:0]  reg_npu_addr;
    reg [7:0]  reg_npu_we;
    reg        reg_npu_re;
    reg [31:0] reg_npu_wdata;
    reg [2:0]  reg_npu_read_bank_sel;
    reg [31:0] reg_fab_rdata;

    // -------------------------------------------------------------------------
    // Outbound Launch Pipeline Registers (Fabric -> NPU: +1 Clock Cycle)
    // -------------------------------------------------------------------------
    always @(posedge UserCLK) begin
        reg_npu_addr          <= FAB_ADDR;
        reg_npu_we            <= active_we;
        reg_npu_re            <= active_re;
        reg_npu_wdata         <= FAB_WDATA;
        reg_npu_read_bank_sel <= FAB_READ_BANK_SEL;
    end

    // -------------------------------------------------------------------------
    // Inbound Capture Pipeline Registers (NPU -> Fabric: +1 Clock Cycle)
    // -------------------------------------------------------------------------
    always @(posedge UserCLK) begin
        reg_fab_rdata <= NPU_RDATA;
    end

    assign NPU_ADDR          = BYPASS_OUT_REG ? FAB_ADDR          : reg_npu_addr;
    assign NPU_WE            = BYPASS_OUT_REG ? active_we         : reg_npu_we;
    assign NPU_RE            = BYPASS_OUT_REG ? active_re         : reg_npu_re;
    assign NPU_WDATA         = BYPASS_OUT_REG ? FAB_WDATA         : reg_npu_wdata;
    assign NPU_READ_BANK_SEL = BYPASS_OUT_REG ? FAB_READ_BANK_SEL : reg_npu_read_bank_sel;
    assign FAB_RDATA         = BYPASS_IN_REG  ? NPU_RDATA         : reg_fab_rdata;

endmodule
