`timescale 1ns / 1ps

(* FABulous, BelMap,
    TIE_OFF_SKEW_EN      = 0,
    QUANT_LOCK           = 1,
    STATIC_MODE_EN       = 2,
    STATIC_ACT_UNSIGNED  = 3,
    STATIC_WEIGHT_UNSIGNED = 4,
    STATIC_ACT_INT_FOUR_EN   = 5,
    STATIC_PSUM_IN_SHIFT = 6,
    STATIC_PSUM_IN_SHIFT_1 = 7,
    STATIC_RDATA_MODE_EN = 8,
    STATIC_RDATA_MODE    = 9,
    STATIC_RDATA_MODE_1  = 10,
    BYPASS_OUT_REG       = 11
*)
module NPU_CTRL_CFG_BEL #(
    parameter integer NoConfigBits = 12
)(
    // =========================================================================
    // NPU / ASIC Facing Pins (External Macro Boundary)
    // =========================================================================
    (* FABulous, EXTERNAL *) output wire [29:0] NPU_QUANT_SHIFT_IN,
    (* FABulous, EXTERNAL *) output wire        NPU_QUANT_SHIFT_EN,
    (* FABulous, EXTERNAL *) output wire        NPU_ARRAY_EN,
    (* FABulous, EXTERNAL *) output wire        NPU_PSUM_SYSTOLIC_EN,
    (* FABulous, EXTERNAL *) output wire        NPU_PSUM_LUT_EN,
    (* FABulous, EXTERNAL *) output wire        NPU_SWAP_WEIGHTS,
    (* FABulous, EXTERNAL *) output wire        NPU_PSUM_SKEW_EN,
    (* FABulous, EXTERNAL *) output wire        NPU_COMPUTE_BANK_SWAP,
    (* FABulous, EXTERNAL *) output wire        NPU_ACT_UNSIGNED,
    (* FABulous, EXTERNAL *) output wire        NPU_WEIGHT_UNSIGNED,
    (* FABulous, EXTERNAL *) output wire        NPU_ACT_INT_FOUR_EN,
    (* FABulous, EXTERNAL *) output wire [1:0]  NPU_PSUM_IN_SHIFT,
    (* FABulous, EXTERNAL *) output wire [1:0]  NPU_PSUM_RDATA_MODE,

    // =========================================================================
    // Fabric Facing Pins (Switch Matrix Routing)
    // =========================================================================
    input  wire [29:0] FAB_QUANT_SHIFT_IN,
    input  wire        FAB_QUANT_SHIFT_EN,
    input  wire        FAB_ARRAY_EN,
    input  wire        FAB_PSUM_SYSTOLIC_EN,
    input  wire        FAB_PSUM_LUT_EN,
    input  wire        FAB_SWAP_WEIGHTS,
    input  wire        FAB_PSUM_SKEW_EN,
    input  wire        FAB_COMPUTE_BANK_SWAP,
    input  wire        FAB_ACT_UNSIGNED,
    input  wire        FAB_WEIGHT_UNSIGNED,
    input  wire        FAB_ACT_INT_FOUR_EN,
    input  wire [1:0]  FAB_PSUM_IN_SHIFT,
    input  wire [1:0]  FAB_PSUM_RDATA_MODE,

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
    // Bit 0:     TIE_OFF_SKEW_EN      -> Clamps NPU_PSUM_SKEW_EN to 1'b1 (0 = dynamic)
    // Bit 1:     QUANT_LOCK           -> Clamps NPU_QUANT_SHIFT_EN to 1'b0 (0 = dynamic)
    // Bit 2:     STATIC_MODE_EN       -> Overrides precision/radix signals with STATIC_* (0 = dynamic)
    // Bit 3:     STATIC_ACT_UNSIGNED
    // Bit 4:     STATIC_WEIGHT_UNSIGNED
    // Bit 5:     STATIC_ACT_INT_FOUR_EN
    // Bits 7:6:  STATIC_PSUM_IN_SHIFT[1:0]
    // Bit 8:     STATIC_RDATA_MODE_EN -> Overrides NPU_PSUM_RDATA_MODE with STATIC_RDATA_MODE (0 = dynamic)
    // Bits 10:9: STATIC_RDATA_MODE[1:0]
    // Bit 11:    BYPASS_OUT_REG       -> Register bypass on all FAB_* -> NPU_* outputs (0 = reg)
    // -------------------------------------------------------------------------
    wire       TIE_OFF_SKEW_EN        = ConfigBits[0];
    wire       QUANT_LOCK             = ConfigBits[1];
    wire       STATIC_MODE_EN         = ConfigBits[2];
    wire       STATIC_ACT_UNSIGNED    = ConfigBits[3];
    wire       STATIC_WEIGHT_UNSIGNED = ConfigBits[4];
    wire       STATIC_ACT_INT_FOUR_EN     = ConfigBits[5];
    wire [1:0] STATIC_PSUM_IN_SHIFT   = ConfigBits[7:6];
    wire       STATIC_RDATA_MODE_EN   = ConfigBits[8];
    wire [1:0] STATIC_RDATA_MODE      = ConfigBits[10:9];
    wire       BYPASS_OUT_REG         = ConfigBits[11];

    wire        active_quant_shift_en = QUANT_LOCK           ? 1'b0                   : FAB_QUANT_SHIFT_EN;
    wire        active_skew_en        = TIE_OFF_SKEW_EN      ? 1'b1                   : FAB_PSUM_SKEW_EN;
    wire        active_act_unsigned   = STATIC_MODE_EN       ? STATIC_ACT_UNSIGNED    : FAB_ACT_UNSIGNED;
    wire        active_wgt_unsigned   = STATIC_MODE_EN       ? STATIC_WEIGHT_UNSIGNED : FAB_WEIGHT_UNSIGNED;
    wire        active_act_int_four_en    = STATIC_MODE_EN       ? STATIC_ACT_INT_FOUR_EN     : FAB_ACT_INT_FOUR_EN;
    wire [1:0]  active_psum_in_shift  = STATIC_MODE_EN       ? STATIC_PSUM_IN_SHIFT   : FAB_PSUM_IN_SHIFT;
    wire [1:0]  active_rdata_mode     = STATIC_RDATA_MODE_EN ? STATIC_RDATA_MODE      : FAB_PSUM_RDATA_MODE;

    reg [29:0] reg_quant_shift_in;
    reg        reg_quant_shift_en;
    reg        reg_array_en;
    reg        reg_psum_systolic_en;
    reg        reg_psum_lut_en;
    reg        reg_swap_weights;
    reg        reg_psum_skew_en;
    reg        reg_compute_bank_swap;
    reg        reg_act_unsigned;
    reg        reg_wgt_unsigned;
    reg        reg_act_int_four_en;
    reg [1:0]  reg_psum_in_shift;
    reg [1:0]  reg_psum_rdata_mode;

    // -------------------------------------------------------------------------
    // Outbound Launch Pipeline Registers (Fabric -> NPU: +1 Clock Cycle)
    // -------------------------------------------------------------------------
    always @(posedge UserCLK) begin
        reg_quant_shift_in    <= FAB_QUANT_SHIFT_IN;
        reg_quant_shift_en    <= active_quant_shift_en;
        reg_array_en          <= FAB_ARRAY_EN;
        reg_psum_systolic_en  <= FAB_PSUM_SYSTOLIC_EN;
        reg_psum_lut_en       <= FAB_PSUM_LUT_EN;
        reg_swap_weights      <= FAB_SWAP_WEIGHTS;
        reg_psum_skew_en      <= active_skew_en;
        reg_compute_bank_swap <= FAB_COMPUTE_BANK_SWAP;
        reg_act_unsigned      <= active_act_unsigned;
        reg_wgt_unsigned      <= active_wgt_unsigned;
        reg_act_int_four_en       <= active_act_int_four_en;
        reg_psum_in_shift     <= active_psum_in_shift;
        reg_psum_rdata_mode   <= active_rdata_mode;
    end

    assign NPU_QUANT_SHIFT_IN    = BYPASS_OUT_REG ? FAB_QUANT_SHIFT_IN    : reg_quant_shift_in;
    assign NPU_QUANT_SHIFT_EN    = BYPASS_OUT_REG ? active_quant_shift_en : reg_quant_shift_en;
    assign NPU_ARRAY_EN          = BYPASS_OUT_REG ? FAB_ARRAY_EN          : reg_array_en;
    assign NPU_PSUM_SYSTOLIC_EN  = BYPASS_OUT_REG ? FAB_PSUM_SYSTOLIC_EN  : reg_psum_systolic_en;
    assign NPU_PSUM_LUT_EN       = BYPASS_OUT_REG ? FAB_PSUM_LUT_EN       : reg_psum_lut_en;
    assign NPU_SWAP_WEIGHTS      = BYPASS_OUT_REG ? FAB_SWAP_WEIGHTS      : reg_swap_weights;
    assign NPU_PSUM_SKEW_EN      = BYPASS_OUT_REG ? active_skew_en        : reg_psum_skew_en;
    assign NPU_COMPUTE_BANK_SWAP = BYPASS_OUT_REG ? FAB_COMPUTE_BANK_SWAP : reg_compute_bank_swap;
    assign NPU_ACT_UNSIGNED      = BYPASS_OUT_REG ? active_act_unsigned   : reg_act_unsigned;
    assign NPU_WEIGHT_UNSIGNED   = BYPASS_OUT_REG ? active_wgt_unsigned   : reg_wgt_unsigned;
    assign NPU_ACT_INT_FOUR_EN       = BYPASS_OUT_REG ? active_act_int_four_en    : reg_act_int_four_en;
    assign NPU_PSUM_IN_SHIFT     = BYPASS_OUT_REG ? active_psum_in_shift  : reg_psum_in_shift;
    assign NPU_PSUM_RDATA_MODE   = BYPASS_OUT_REG ? active_rdata_mode     : reg_psum_rdata_mode;

endmodule
