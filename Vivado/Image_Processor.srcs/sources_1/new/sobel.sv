`timescale 1ns / 1ps
// Sobel edge detector with an adjustable threshold. p0..p8 are the 4-bit gray 3x3 window (p4 = centre).
// |gx| + |gy| ranges 0..120; an edge is reported when it is greater than thr.
module sobel (
    input  logic [3:0] p0, p1, p2, p3, p4, p5, p6, p7, p8,
    input  logic [6:0] thr,
    output logic       edge_out
);
    logic signed [8:0] gx, gy;
    logic [7:0]        mag;
    always_comb begin
        gx  = $signed({1'b0, p2}) + ($signed({1'b0, p5}) <<< 1) + $signed({1'b0, p8})
            - $signed({1'b0, p0}) - ($signed({1'b0, p3}) <<< 1) - $signed({1'b0, p6});
        gy  = $signed({1'b0, p0}) + ($signed({1'b0, p1}) <<< 1) + $signed({1'b0, p2})
            - $signed({1'b0, p6}) - ($signed({1'b0, p7}) <<< 1) - $signed({1'b0, p8});
        mag = 8'((gx < 0 ? -gx : gx) + (gy < 0 ? -gy : gy));
        edge_out = (mag > {1'b0, thr});
    end
endmodule