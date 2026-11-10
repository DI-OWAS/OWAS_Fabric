`default_nettype none

// Fabric logic for the FLUT logic test (see flut_logic_top.v): registered
// LFSRs, an accumulator (carry chain) and a counter between the EXT_PMOD
// pads, so that many FLUT LUT, flip-flop and carry configuration bits are in
// use. Test/flut_logic_tb.v holds the same model; keep them in sync.
module flut_logic (
    input  wire       clk,
    input  wire [7:0] fab_i,
    output wire [7:0] fab_o,
    output wire [7:0] fab_oe
);
    reg [15:0] l0, l1, l2, l3, acc;
    reg [7:0]  cnt;
    wire rst = (fab_i == 8'hFF);

    always @(posedge clk) begin
        if (rst) begin
            l0  <= 16'hACE1;
            l1  <= 16'h1D0F;
            l2  <= 16'hBEEF;
            l3  <= 16'h0F0F;
            acc <= 16'h0000;
            cnt <= 8'h00;
        end else begin
            l0  <= {l0[14:0], l0[15] ^ l0[13] ^ l0[12] ^ l0[10] ^ fab_i[0]};
            l1  <= {l1[14:0], l1[15] ^ l1[14] ^ l1[12] ^ l1[3] ^ fab_i[1]};
            l2  <= {l2[0] ^ l2[2] ^ l2[3] ^ l2[5] ^ fab_i[2], l2[15:1]};
            l3  <= {l3[14:0], ^(l3 & 16'hB400) ^ fab_i[3]};
            acc <= acc + {fab_i, l0[7:0]} + {8'h00, l1[15:8]};
            cnt <= cnt + {7'b0, fab_i[4] | l2[0]};
        end
    end

    assign fab_o  = l0[7:0] ^ l1[15:8] ^ acc[11:4] ^ {l3[3:0], cnt[7:4]};
    assign fab_oe = (l2[7:0] & l3[15:8]) | (acc[15:8] ^ cnt) | {8{fab_i[7] & fab_i[6]}};
endmodule
`resetall
