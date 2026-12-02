`timescale 1ns / 1ps
// The Spartan-7 has ONE XADC. The MIG would normally take it for its temperature monitor, so with the MIG's own
// XADC turned off this module owns it and serves two things:
//   * channel 0 (on-die temperature) -> device_temp, wired to the MIG's device_temp_i
//   * channel 3 (VP/VN = the onboard potentiometer) -> pot / pot7
// The XADC runs in continuous sequence mode on the MIG ui_clk (DCLK = 83.33 MHz, ADCCLK = DCLK/4 = 20.8 MHz).
// After every conversion the result register of that channel is read over DRP.
module pot_adc (
    input  logic        clk_ui, rst_ui,        // MIG ui_clk, active-high reset
    input  logic        clk_vid,               // 25 MHz video clock (pot is delivered in this domain)
    input  logic        vp_in, vn_in,
    output logic [11:0] device_temp,           // ui_clk domain, for the MIG
    output logic [11:0] pot,                   // clk_vid domain
    output logic [6:0]  pot7                   // pot[11:5], glitch filtered
);
    logic [15:0] dout;
    logic        drdy, eoc;
    logic [4:0]  channel;
    logic [4:0]  ch_q;
    logic [11:0] pot_ui;

    XADC #(
        .INIT_40(16'h2000),         // average 64 samples
        .INIT_41(16'h2FFF),         // continuous sequence mode, alarms/over-temperature off, calibration on
        .INIT_42(16'h0400),         // ADCCLK = DCLK / 4
        .INIT_43(16'h0000), .INIT_44(16'h0000), .INIT_45(16'h0000), .INIT_46(16'h0000), .INIT_47(16'h0000),
        .INIT_48(16'h0901),         // sequence: calibration, temperature, VP/VN
        .INIT_49(16'h0000),
        .INIT_4A(16'h0900),         // average temperature and VP/VN
        .INIT_4B(16'h0000), .INIT_4C(16'h0000), .INIT_4D(16'h0000), .INIT_4E(16'h0000), .INIT_4F(16'h0000),
        .SIM_MONITOR_FILE("design.txt")
    ) xadc_i (
        .CONVST(1'b0), .CONVSTCLK(1'b0), .RESET(rst_ui),
        .DADDR({2'b00, channel}), .DCLK(clk_ui), .DEN(eoc), .DI(16'h0000), .DWE(1'b0),
        .DO(dout), .DRDY(drdy),
        .VAUXP(16'h0000), .VAUXN(16'h0000), .VP(vp_in), .VN(vn_in),
        .ALM(), .BUSY(), .CHANNEL(channel), .EOC(eoc), .EOS(), .JTAGBUSY(), .JTAGLOCKED(), .JTAGMODIFIED(),
        .OT(), .MUXADDR()
    );

    always_ff @(posedge clk_ui) begin
        if (rst_ui) begin device_temp <= 12'd0; pot_ui <= 12'd0; ch_q <= '0; end
        else begin
            if (eoc) ch_q <= channel;                    // channel whose result register is being read
            if (drdy) begin
                if (ch_q == 5'd0) device_temp <= dout[15:4];
                if (ch_q == 5'd3) pot_ui      <= dout[15:4];
            end
        end
    end

    // pot: ui_clk -> clk_vid. The value changes slowly; accept it only after two equal readings in a row.
    (* ASYNC_REG = "TRUE" *) logic [11:0] s1, s2;
    logic [11:0] s3;
    always_ff @(posedge clk_vid) begin
        s1 <= pot_ui; s2 <= s1; s3 <= s2;
        if (s2 == s3) pot <= s2;
        pot7 <= pot[11:5];
    end
endmodule