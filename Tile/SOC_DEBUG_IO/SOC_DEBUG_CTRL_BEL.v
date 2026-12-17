`timescale 1ns / 1ps

(* FABulous, BelMap,
    INV_RESET      = 0,
    INV_IRQ        = 1,
    BYPASS_RST     = 2,
    BYPASS_IRQ     = 3,
    BYPASS_IN_REG  = 4,
    BYPASS_OUT_REG = 5
*)
module SOC_DEBUG_CTRL_BEL #(
    parameter integer NoConfigBits = 6
)(
    // =========================================================================
    // Manager & SoC Facing Pins (Slot Debug & Control)
    // =========================================================================
    (* FABulous, EXTERNAL *) input  wire [7:0] DEBUG_OUT,
    (* FABulous, EXTERNAL *) output wire [7:0] DEBUG_IN,
    (* FABulous, EXTERNAL *) output wire       USR_IRQ,
    (* FABulous, EXTERNAL *) input  wire       SLOT_SOFT_RST_N,

    // =========================================================================
    // Fabric Facing Pins (Switch Matrix Routing)
    // =========================================================================
    output wire [7:0] FAB_DEBUG_OUT,
    input  wire [7:0] FAB_DEBUG_IN,
    input  wire       FAB_USR_IRQ,
    output wire       FAB_SLOT_SOFT_RST_N,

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
    // Bit 0: INV_RESET      -> Inverts soft reset polarity on ASIC side
    // Bit 1: INV_IRQ        -> Inverts user IRQ polarity on ASIC side
    // Bit 2: BYPASS_RST     -> Register bypass on reset (0 = reg, 1 = async)
    // Bit 3: BYPASS_IRQ     -> Register bypass on interrupt (0 = reg, 1 = async)
    // Bit 4: BYPASS_IN_REG  -> Register bypass on DEBUG_OUT -> FAB_DEBUG_OUT (0 = reg)
    // Bit 5: BYPASS_OUT_REG -> Register bypass on FAB_DEBUG_IN -> DEBUG_IN (0 = reg)
    // -------------------------------------------------------------------------
    wire INV_RESET      = ConfigBits[0];
    wire INV_IRQ        = ConfigBits[1];
    wire BYPASS_RST     = ConfigBits[2];
    wire BYPASS_IRQ     = ConfigBits[3];
    wire BYPASS_IN_REG  = ConfigBits[4];
    wire BYPASS_OUT_REG = ConfigBits[5];

    reg [7:0] reg_debug_in;
    reg [7:0] reg_fab_debug_out;
    reg       reg_usr_irq;
    reg       reg_soft_rst_n;

    // ASIC-side polarity inversion
    wire raw_asic_rst_n = INV_RESET ? ~SLOT_SOFT_RST_N : SLOT_SOFT_RST_N;
    wire raw_fab_irq    = INV_IRQ   ? ~FAB_USR_IRQ     : FAB_USR_IRQ;

    // -------------------------------------------------------------------------
    // Outbound Launch Pipeline Registers (Fabric -> Manager/SoC: +1 Clock Cycle)
    // -------------------------------------------------------------------------
    always @(posedge UserCLK) begin
        reg_debug_in <= FAB_DEBUG_IN;
        reg_usr_irq  <= raw_fab_irq;
    end

    // -------------------------------------------------------------------------
    // Inbound Capture Pipeline Registers (Manager -> Fabric: +1 Clock Cycle)
    // -------------------------------------------------------------------------
    always @(posedge UserCLK) begin
        reg_fab_debug_out <= DEBUG_OUT;
        reg_soft_rst_n    <= raw_asic_rst_n;
    end

    assign DEBUG_IN            = BYPASS_OUT_REG ? FAB_DEBUG_IN   : reg_debug_in;
    assign FAB_DEBUG_OUT       = BYPASS_IN_REG  ? DEBUG_OUT      : reg_fab_debug_out;
    assign USR_IRQ             = BYPASS_IRQ     ? raw_fab_irq    : reg_usr_irq;
    assign FAB_SLOT_SOFT_RST_N = BYPASS_RST     ? raw_asic_rst_n : reg_soft_rst_n;

endmodule
