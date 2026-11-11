`timescale 1ns / 1ps

(* FABulous, BelMap,
    WRITE_LOCK   = 0,
    WRITE_LOCK_1 = 1,
    WRITE_LOCK_2 = 2,
    WRITE_LOCK_3 = 3,
    WRITE_LOCK_4 = 4,
    WRITE_LOCK_5 = 5,
    WRITE_LOCK_6 = 6,
    WRITE_LOCK_7 = 7
*)
module NPU_ACCUM_SRAM_BEL #(
    parameter integer NoConfigBits = 8
)(
    // =========================================================================
    // NPU Facing Pins (External Macro Boundary - Used for Bank A and Bank B)
    // =========================================================================
    (* FABulous, EXTERNAL *) output reg  [7:0]  NPU_ADDR,
    (* FABulous, EXTERNAL *) output reg  [7:0]  NPU_WE,
    (* FABulous, EXTERNAL *) output reg  [31:0] NPU_WDATA,
    (* FABulous, EXTERNAL *) output reg  [2:0]  NPU_READ_BANK_SEL,
    (* FABulous, EXTERNAL *) input  wire [31:0] NPU_RDATA,

    // =========================================================================
    // Fabric Facing Pins (Switch Matrix Routing)
    // =========================================================================
    input  wire [7:0]  FAB_ADDR,
    input  wire [7:0]  FAB_WE,
    input  wire [31:0] FAB_WDATA,
    input  wire [2:0]  FAB_READ_BANK_SEL,
    output reg  [31:0] FAB_RDATA,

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
    // -------------------------------------------------------------------------
    wire [7:0] WRITE_LOCK = ConfigBits[7:0];
    wire [7:0] active_we  = FAB_WE & ~WRITE_LOCK;

    // UserCLK through 11 leaf buffers, one per register byte (the FFs of a byte
    // sit together at its pins): ADDR, WE, WDATA x4, READ_BANK_SEL, RDATA x4.
    wire clk_l0, clk_l1, clk_l2, clk_l3, clk_l4, clk_l5, clk_l6, clk_l7, clk_l8, clk_l9, clk_l10;
    clk_leaf_buf inst_clk_leaf0  (.A(UserCLK), .X(clk_l0));
    clk_leaf_buf inst_clk_leaf1  (.A(UserCLK), .X(clk_l1));
    clk_leaf_buf inst_clk_leaf2  (.A(UserCLK), .X(clk_l2));
    clk_leaf_buf inst_clk_leaf3  (.A(UserCLK), .X(clk_l3));
    clk_leaf_buf inst_clk_leaf4  (.A(UserCLK), .X(clk_l4));
    clk_leaf_buf inst_clk_leaf5  (.A(UserCLK), .X(clk_l5));
    clk_leaf_buf inst_clk_leaf6  (.A(UserCLK), .X(clk_l6));
    clk_leaf_buf inst_clk_leaf7  (.A(UserCLK), .X(clk_l7));
    clk_leaf_buf inst_clk_leaf8  (.A(UserCLK), .X(clk_l8));
    clk_leaf_buf inst_clk_leaf9  (.A(UserCLK), .X(clk_l9));
    clk_leaf_buf inst_clk_leaf10 (.A(UserCLK), .X(clk_l10));

    // -------------------------------------------------------------------------
    // Outbound Launch Pipeline Registers (Fabric -> NPU: +1 Clock Cycle)
    // -------------------------------------------------------------------------
    always @(posedge clk_l0) NPU_ADDR          <= FAB_ADDR;
    always @(posedge clk_l1) NPU_WE            <= active_we;
    always @(posedge clk_l2) NPU_WDATA[7:0]    <= FAB_WDATA[7:0];
    always @(posedge clk_l3) NPU_WDATA[15:8]   <= FAB_WDATA[15:8];
    always @(posedge clk_l4) NPU_WDATA[23:16]  <= FAB_WDATA[23:16];
    always @(posedge clk_l5) NPU_WDATA[31:24]  <= FAB_WDATA[31:24];
    always @(posedge clk_l6) NPU_READ_BANK_SEL <= FAB_READ_BANK_SEL;

    // -------------------------------------------------------------------------
    // Inbound Capture Pipeline Registers (NPU -> Fabric: +1 Clock Cycle)
    // -------------------------------------------------------------------------
    always @(posedge clk_l7)  FAB_RDATA[7:0]   <= NPU_RDATA[7:0];
    always @(posedge clk_l8)  FAB_RDATA[15:8]  <= NPU_RDATA[15:8];
    always @(posedge clk_l9)  FAB_RDATA[23:16] <= NPU_RDATA[23:16];
    always @(posedge clk_l10) FAB_RDATA[31:24] <= NPU_RDATA[31:24];

endmodule
