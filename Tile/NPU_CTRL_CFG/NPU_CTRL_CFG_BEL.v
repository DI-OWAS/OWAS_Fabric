`timescale 1ns / 1ps

(* FABulous, BelMap,
    TIE_OFF_SKEW_EN = 0
*)
module NPU_CTRL_CFG_BEL #(
    parameter integer NoConfigBits = 1
)(
    // =========================================================================
    // NPU / ASIC Facing Pins (External Macro Boundary)
    // =========================================================================
    (* FABulous, EXTERNAL *) output reg  [29:0] NPU_QUANT_SHIFT_IN,
    (* FABulous, EXTERNAL *) output reg         NPU_QUANT_SHIFT_EN,
    (* FABulous, EXTERNAL *) output reg         NPU_ARRAY_EN,
    (* FABulous, EXTERNAL *) output reg         NPU_PSUM_SYSTOLIC_EN,
    (* FABulous, EXTERNAL *) output reg         NPU_PSUM_LUT_EN,
    (* FABulous, EXTERNAL *) output reg         NPU_SWAP_WEIGHTS,
    (* FABulous, EXTERNAL *) output reg         NPU_PSUM_SKEW_EN,
    (* FABulous, EXTERNAL *) output reg         NPU_COMPUTE_BANK_SWAP,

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
    // Bit 0: TIE_OFF_SKEW_EN -> Clamps NPU_PSUM_SKEW_EN to 1'b1 (systolic skew)
    // -------------------------------------------------------------------------
    wire TIE_OFF_SKEW_EN = ConfigBits[0];
    wire active_skew_en  = TIE_OFF_SKEW_EN ? 1'b1 : FAB_PSUM_SKEW_EN;

    // -------------------------------------------------------------------------
    // Outbound Launch Pipeline Registers (Fabric -> NPU: +1 Clock Cycle)
    // -------------------------------------------------------------------------
    // UserCLK through 7 leaf buffers, at most 8 FFs each, grouped by pin
    // position: control bits west (leaf 0), middle (3) and east (6),
    // QUANT_SHIFT_IN[14:0] (1, 2) and [29:15] (4, 5) in their two clusters.
    wire clk_l0, clk_l1, clk_l2, clk_l3, clk_l4, clk_l5, clk_l6;
    clk_leaf_buf inst_clk_leaf0 (.A(UserCLK), .X(clk_l0));
    clk_leaf_buf inst_clk_leaf1 (.A(UserCLK), .X(clk_l1));
    clk_leaf_buf inst_clk_leaf2 (.A(UserCLK), .X(clk_l2));
    clk_leaf_buf inst_clk_leaf3 (.A(UserCLK), .X(clk_l3));
    clk_leaf_buf inst_clk_leaf4 (.A(UserCLK), .X(clk_l4));
    clk_leaf_buf inst_clk_leaf5 (.A(UserCLK), .X(clk_l5));
    clk_leaf_buf inst_clk_leaf6 (.A(UserCLK), .X(clk_l6));

    always @(posedge clk_l0) begin
        NPU_ARRAY_EN          <= FAB_ARRAY_EN;
        NPU_QUANT_SHIFT_EN    <= FAB_QUANT_SHIFT_EN;
        NPU_PSUM_SYSTOLIC_EN  <= FAB_PSUM_SYSTOLIC_EN;
    end
    always @(posedge clk_l1) begin
        NPU_QUANT_SHIFT_IN[7:0]   <= FAB_QUANT_SHIFT_IN[7:0];
    end
    always @(posedge clk_l2) begin
        NPU_QUANT_SHIFT_IN[14:8]  <= FAB_QUANT_SHIFT_IN[14:8];
    end
    always @(posedge clk_l3) begin
        NPU_SWAP_WEIGHTS      <= FAB_SWAP_WEIGHTS;
        NPU_PSUM_LUT_EN       <= FAB_PSUM_LUT_EN;
    end
    always @(posedge clk_l4) begin
        NPU_QUANT_SHIFT_IN[22:15] <= FAB_QUANT_SHIFT_IN[22:15];
    end
    always @(posedge clk_l5) begin
        NPU_QUANT_SHIFT_IN[29:23] <= FAB_QUANT_SHIFT_IN[29:23];
    end
    always @(posedge clk_l6) begin
        NPU_PSUM_SKEW_EN      <= active_skew_en;
        NPU_COMPUTE_BANK_SWAP <= FAB_COMPUTE_BANK_SWAP;
    end

endmodule
