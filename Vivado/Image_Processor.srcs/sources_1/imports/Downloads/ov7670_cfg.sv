`timescale 1ns / 1ps
// Writes the OV7670 registers over SCCB (I2C-like, write only, ~100 kHz) after power-up: software reset, then
// RGB565 / VGA 640x480 with PCLK = XCLK = 25 MHz. clk = 25 MHz.
module ov7670_cfg #(
    parameter int POWERUP_CLKS = 500_000,   // 20 ms before the first command
    parameter int RESET_CLKS   = 500_000    // 20 ms after the software reset
)(
    input  logic clk, rst,
    output logic sioc,
    output logic sda_low,                   // 1 = pull SIOD low, 0 = release
    output logic done
);
    localparam int N = 71;
    function automatic logic [15:0] rom(input int i);
        case (i)
            0:  return 16'h1280;  // COM7 software reset
            1:  return 16'h1204;  // COM7 RGB output, VGA
            2:  return 16'h1100;  // CLKRC PCLK = XCLK
            3:  return 16'h0C00;  // COM3
            4:  return 16'h3E00;  // COM14 no PCLK scaling
            5:  return 16'h8C00;  // RGB444 off
            6:  return 16'h0400;  // COM1
            7:  return 16'h40D0;  // COM15 RGB565, full range
            8:  return 16'h3A04;  // TSLB
            9:  return 16'h1438;  // COM9
            10: return 16'h4FB3;  11: return 16'h50B3;  12: return 16'h5100;  13: return 16'h523D;
            14: return 16'h53A7;  15: return 16'h54E4;  16: return 16'h589E;  // colour matrix
            17: return 16'h3DC0;  // COM13 gamma, UV auto
            18: return 16'h1713;  // HSTART
            19: return 16'h1801;  // HSTOP
            20: return 16'h32B6;  // HREF
            21: return 16'h1902;  // VSTRT
            22: return 16'h1A7A;  // VSTOP
            23: return 16'h030A;  // VREF
            24: return 16'h703A;  25: return 16'h7135;  26: return 16'h7211;  27: return 16'h73F0;  28: return 16'hA202;
            29: return 16'h0E61;  30: return 16'h0F4B;  31: return 16'h1602;  32: return 16'h1E07;
            33: return 16'h2102;  34: return 16'h2291;  35: return 16'h2907;  36: return 16'h330B;
            37: return 16'h350B;  38: return 16'h371D;  39: return 16'h3871;  40: return 16'h392A;
            41: return 16'h3C78;  42: return 16'h4D40;  43: return 16'h4E20;  44: return 16'h6900;
            45: return 16'h7410;  46: return 16'h8D4F;  47: return 16'h8E00;  48: return 16'h8F00;
            49: return 16'h9000;  50: return 16'h9100;
            // colour / white-balance tuning (from the Linux ov7670 driver's default register set)
            51: return 16'hB084;  52: return 16'hB10C;  53: return 16'hB20E;  54: return 16'hB382;  55: return 16'hB80A;
            56: return 16'h4314;  57: return 16'h44F0;  58: return 16'h4534;  59: return 16'h4658;  60: return 16'h4728;  61: return 16'h483A;
            62: return 16'h5988;  63: return 16'h5A88;  64: return 16'h5B44;  65: return 16'h5C67;
            66: return 16'h6C0A;  67: return 16'h6D55;  68: return 16'h6E11;  69: return 16'h6F9F;
            default: return 16'h13E7;       // 70: COM8 = E7 (AGC, AWB, AEC on)
        endcase
    endfunction

    localparam int QTR = 62;                 // 4 quarters of 62 clocks = one SCCB bit at ~100 kHz
    typedef enum logic [2:0] {S_WAIT, S_START, S_BITS, S_STOP, S_NEXT, S_DONE} st_t;
    st_t         st;
    logic [31:0] wait_cnt;
    logic [6:0]  idx;
    logic [26:0] sh;                         // {ID, x, reg, x, val, x}  (x = ACK slot, released)
    logic [4:0]  bitn;
    logic [1:0]  q;
    logic [6:0]  tick;
    logic        scl, sda;                   // sda = level wanted (1 = released)
    wire         tick_en = (tick == QTR - 1);
    wire [15:0] rom_w = rom(int'(idx));       // (a function result can't be bit-selected directly)
    assign sioc = scl;
    assign sda_low = ~sda;
    assign done = (st == S_DONE);


    always_ff @(posedge clk) begin
        if (rst) begin
            st <= S_WAIT; wait_cnt <= POWERUP_CLKS; idx <= '0; scl <= 1'b1; sda <= 1'b1; tick <= '0; q <= '0; bitn <= '0;
        end else begin
            tick <= tick_en ? 7'd0 : tick + 7'd1;
            case (st)
                S_WAIT: if (wait_cnt == 0) begin
                            sh <= {8'h42, 1'b1, rom_w[15:8], 1'b1, rom_w[7:0], 1'b1};
                            q <= 2'd0; tick <= '0; st <= S_START;
                        end else wait_cnt <= wait_cnt - 1;
                S_START: if (tick_en) begin                      // SDA falls while SCL high, then SCL low
                            case (q)
                                2'd0: begin scl <= 1'b1; sda <= 1'b1; q <= 2'd1; end
                                2'd1: begin sda <= 1'b0; q <= 2'd2; end
                                2'd2: begin scl <= 1'b0; q <= 2'd3; end
                                default: begin bitn <= 5'd0; q <= 2'd0; st <= S_BITS; end
                            endcase
                        end
                S_BITS: if (tick_en) begin
                            case (q)
                                2'd0: begin sda <= sh[26]; q <= 2'd1; end               // present the bit, SCL low
                                2'd1: begin scl <= 1'b1; q <= 2'd2; end                 // SCL high
                                2'd2: q <= 2'd3;                                        // hold
                                default: begin
                                    scl <= 1'b0; sh <= {sh[25:0], 1'b0}; q <= 2'd0;
                                    if (bitn == 5'd26) begin st <= S_STOP; end else bitn <= bitn + 5'd1;
                                end
                            endcase
                        end
                S_STOP: if (tick_en) begin
                            case (q)
                                2'd0: begin sda <= 1'b0; q <= 2'd1; end
                                2'd1: begin scl <= 1'b1; q <= 2'd2; end
                                2'd2: begin sda <= 1'b1; q <= 2'd3; end
                                default: begin q <= 2'd0; st <= S_NEXT; end
                            endcase
                        end
                S_NEXT: begin
                            if (idx == N - 1) st <= S_DONE;
                            else begin
                                idx <= idx + 7'd1;
                                wait_cnt <= (idx == 7'd0) ? RESET_CLKS : 32'd2000;   // wait after the reset command
                                st <= S_WAIT;
                            end
                        end
                default: ;
            endcase
        end
    end
endmodule