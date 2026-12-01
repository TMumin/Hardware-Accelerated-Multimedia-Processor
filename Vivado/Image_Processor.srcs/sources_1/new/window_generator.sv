`timescale 1ns / 1ps
// 3x3 window generator with edge replication.
//  en       : one pulse per fed sample (640 per line); writes the line buffers and advances x
//  shift_en : moves the window; one extra shift-only cycle after the last sample replicates the right edge
// Window taps are row-major, p4 = centre. Output is the window centred on the pixel of the cycle in which the
// sample (pixel x+1) is presented, exactly like before (centre aligned with drawX_d).
module window_generator(
        input logic clk, rst, en, shift_en,
        input logic [3:0] din,
        output logic [3:0] p0, p1, p2, p3, p4, p5, p6, p7, p8
    );

    logic [9:0] x, x_next, raddr;
    logic [3:0] row1, row2;
    logic [3:0] q0, q1, q2, q3, q4, q5, q6, q7, q8;
    logic       lc_r;                                   // window is centred on column 0

    assign x_next = (x == 10'd639) ? 10'd0 : x + 10'd1;
    assign raddr  = en ? x_next : 10'd0;                // idle: park the read address on column 0 (pre-sample)

    line_buffer buffer_1 (.clk, .we(en), .waddr(x), .raddr(raddr), .din(din),  .dout(row1));
    line_buffer buffer_2 (.clk, .we(en), .waddr(x), .raddr(raddr), .din(row1), .dout(row2));

    always_ff @(posedge clk) begin
        if (rst) begin
            x <= 10'd0; lc_r <= 1'b0;
        end else begin
            x <= en ? x_next : 10'd0;                   // idle between lines: always restart at column 0
            if (shift_en) begin
                lc_r <= en && (x == 10'd1);
                q0 <= q1;  q1 <= q2;  q3 <= q4;  q4 <= q5;  q6 <= q7;  q7 <= q8;
                if (en) begin q2 <= row2; q5 <= row1; q8 <= din; end
                // shift-only cycle: right edge repeats the last column
            end
        end
    end

    // left edge: column -1 repeats column 0
    assign p0 = lc_r ? q1 : q0;   assign p1 = q1;   assign p2 = q2;
    assign p3 = lc_r ? q4 : q3;   assign p4 = q4;   assign p5 = q5;
    assign p6 = lc_r ? q7 : q6;   assign p7 = q7;   assign p8 = q8;
endmodule