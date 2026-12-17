// Maps Yosys $lut cells (up to 4 inputs) onto one FLUT51PSDM_architecture BEL
// each, used in plain LUT4 mode: AY4 = f4 = INIT[{A3,A2,A1,A0}] (rows 0 and 1).
//
// ponytail: LUT4 only, no FFs, carry or LUT5 packing; enough for the
// combinational test designs here. Use FAB-mapper for real designs.
module \$lut (A, Y);
    parameter WIDTH = 0;
    parameter LUT = 0;

    input [WIDTH-1:0] A;
    output Y;

    // Replicate the table over the unused inputs so they are don't-cares;
    // they stay unrouted and the BEL's mux tree yields a known value anyway.
    function [15:0] expand(input [15:0] lut);
        integer i;
        begin
            for (i = 0; i < 16; i = i + 1)
                expand[i] = lut[i % (1 << WIDTH)];
        end
    endfunction

    generate
        if (WIDTH > 4) begin : too_wide
            wire _TECHMAP_FAIL_ = 1;
        end else begin : lut4
            FLUT51PSDM_architecture #(
                .INIT(expand(LUT)),
                .CFG_AY4_MUX(1'b1)
            ) _TECHMAP_REPLACE_ (
                .A0(WIDTH > 0 ? A[0] : 1'bx),
                .A1(WIDTH > 1 ? A[1] : 1'bx),
                .A2(WIDTH > 2 ? A[2] : 1'bx),
                .A3(WIDTH > 3 ? A[3] : 1'bx),
                .AY4(Y)
            );
        end
    endgenerate
endmodule
