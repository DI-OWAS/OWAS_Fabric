`timescale 1ps / 1ps
`default_nettype none

// FLUT logic test: loads the bitstream, resets the fabric logic (pad input
// 8'hFF), drives random pad inputs every cycle and checks PMOD_IO_O /
// PMOD_IO_OE_O against a cycle-accurate model of user_design/flut_logic.v
// behind EXT_PMOD_BEL (no BEL config bits set). Exercises FLUT LUT,
// flip-flop and carry configuration bits.
// Build: task build-test-design run-simulation DESIGN=flut_logic
//        TOP_WRAPPER=flut_logic_top
module flut_logic_tb;
    reg  [7:0]  PAD_I = 0;
    reg  [31:0] W32 = 0;
    wire [15:0] W = W32[15:0];
    wire [7:0]  PAD_O, PAD_OE;

    reg         CLK = 1'b0;
    reg         resetn = 1'b1;
    reg         self_write_strobe = 1'b0;
    reg  [31:0] self_write_data = 32'b0;

    eFPGA_top top_i (
        .PMOD_IO_I      (PAD_I),
        .PMOD_IO_O      (PAD_O),
        .PMOD_IO_OE_O   (PAD_OE),
        .CLK            (CLK),
        .resetn         (resetn),
        .SelfWriteStrobe(self_write_strobe),
        .SelfWriteData  (self_write_data),
        .Rx             (1'b1),
        .ComActive      (),
        .ReceiveLED     (),
        .s_clk          (1'b0),
        .s_data         (1'b0)
    );

    // ---- model of EXT_PMOD_BEL (registered in and out) plus the fabric logic ----
    reg  [7:0]  r_o, r_oe, r_fab_i;
    reg  [15:0] l0, l1, l2, l3, acc;
    reg  [7:0]  cnt;
    wire [7:0]  fab_i = r_fab_i;
    wire        rst = (fab_i == 8'hFF);
    wire [7:0]  fab_o  = l0[7:0] ^ l1[15:8] ^ acc[11:4] ^ {l3[3:0], cnt[7:4]};
    wire [7:0]  fab_oe = (l2[7:0] & l3[15:8]) | (acc[15:8] ^ cnt) | {8{fab_i[7] & fab_i[6]}};
    always @(posedge CLK) begin
        r_o     <= fab_o;
        r_oe    <= fab_oe;
        r_fab_i <= PAD_I;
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
    wire [7:0] exp_o  = r_o;
    wire [7:0] exp_oe = r_oe;

    localparam integer MAX_BITBYTES = 49152;  // must match MAX_BITBYTES in Test/Taskfile.yml
    reg [7:0] bitstream[MAX_BITBYTES];
    reg [2047:0] bitstream_hex_arg;
    reg [2047:0] output_waveform_arg;
    always #500000 CLK = (CLK === 1'b0);

    integer n, errors = 0;

    task automatic check(input integer cycle, input comb);
        if (PAD_O !== exp_o || PAD_OE !== exp_oe) begin
            errors = errors + 1;
            if (errors <= 10)
                $display("MISMATCH cycle %0d%0s: PMOD_IO_O %h (exp %h) PMOD_IO_OE_O %h (exp %h)",
                         cycle, comb ? " (comb)" : "", PAD_O, exp_o, PAD_OE, exp_oe);
        end
    endtask

    initial begin
        if ($value$plusargs("output_waveform=%s", output_waveform_arg)) begin
            $dumpfile(output_waveform_arg);
            $dumpvars(0, flut_logic_tb);
        end
        if (!$value$plusargs("bitstream_hex=%s", bitstream_hex_arg)) begin
            $display("Error: No bitstream provided as $plusargs bitstream_hex.");
            $fatal;
        end
        $readmemh(bitstream_hex_arg, bitstream);

        #100;
        resetn = 1'b0;
        #10000;
        resetn = 1'b1;
        #10000;
        repeat (20) @(posedge CLK);
        for (n = 0; n < MAX_BITBYTES; n = n + 4) begin
            self_write_data <= {bitstream[n], bitstream[n+1], bitstream[n+2], bitstream[n+3]};
            repeat (2) @(posedge CLK);
            self_write_strobe <= 1'b1;
            @(posedge CLK);
            self_write_strobe <= 1'b0;
            repeat (2) @(posedge CLK);
        end
        repeat (10) @(posedge CLK);

        // Reset the fabric logic (pad input 8'hFF reaches it one cycle later),
        // then random inputs; outputs are checked from the first cycle after
        // reset has propagated through the input and output registers.
        for (n = 0; n < 4; n = n + 1) begin
            @(negedge CLK);
            PAD_I = 8'hFF;
        end
        for (n = 0; n < 400; n = n + 1) begin
            @(negedge CLK);
            if (n >= 2) check(n, 0);
            PAD_I = $random;
            W32 = $random;
            #1000;
            if (n >= 2) check(n, 1);
        end

        $display("398 cycles checked, %0d mismatches", errors);
        if (errors != 0) $fatal;
        $display("TEST PASSED");
        $finish;
    end
endmodule
`resetall
