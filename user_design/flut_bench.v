`default_nettype none

// Timing benchmark for configured-fabric STA: registered 8x8
// multiplier, 16-bit accumulate and xor network between the EXT_PMOD pads, so that LUT paths span
// several FLUT tiles and use all wire types. Same interface as flut_logic (flut_bench_top.v); no
// testbench, only the FASM/bitstream is used.
module flut_bench (
    input  wire       clk,
    input  wire [7:0] fab_i,
    output wire [7:0] fab_o,
    output wire [7:0] fab_oe
);
    reg [15:0] a, b, p, s;
    reg [7:0]  q;

    always @(posedge clk) begin
        a <= {a[7:0], fab_i};
        b <= {b[14:0], a[15] ^ fab_i[0]} ^ {8'h00, fab_i};
        p <= a[7:0] * b[7:0];
        s <= s + p + {a[15:8], b[15:8]};
        q <= s[15:8] ^ p[7:0] ^ a[15:8];
    end

    assign fab_o  = q ^ s[7:0];
    assign fab_oe = p[15:8] ^ b[15:8];
endmodule
`resetall
