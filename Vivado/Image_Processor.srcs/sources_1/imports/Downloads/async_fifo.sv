`timescale 1ns / 1ps
// Dual-clock FIFO (gray-code pointers), first-word-fall-through, distributed-RAM storage.
module async_fifo #(parameter int DW = 32, parameter int AW = 8) (
    input  logic          wclk, wrst,
    input  logic          wr_en,
    input  logic [DW-1:0] wr_data,
    output logic          full,
    input  logic          rclk, rrst,
    input  logic          rd_en,
    output logic [DW-1:0] rd_data,
    output logic          empty,
    output logic [AW:0]   rd_level      // conservative number of words readable
);
    (* ram_style = "distributed" *) logic [DW-1:0] mem [0:(1<<AW)-1];
    logic [AW:0] wbin, wgray, rbin, rgray;
    (* ASYNC_REG = "TRUE" *) logic [AW:0] rg_w1, rg_w2;   // rgray into wclk
    (* ASYNC_REG = "TRUE" *) logic [AW:0] wg_r1, wg_r2;   // wgray into rclk

    wire         do_wr   = wr_en && !full;
    wire [AW:0]  wbin_n  = wbin + (do_wr ? 1 : 0);
    wire         do_rd   = rd_en && !empty;
    wire [AW:0]  rbin_n  = rbin + (do_rd ? 1 : 0);

    always_ff @(posedge wclk) begin
        if (wrst) begin wbin <= '0; wgray <= '0; end
        else begin
            wbin <= wbin_n; wgray <= (wbin_n >> 1) ^ wbin_n;
            if (do_wr) mem[wbin[AW-1:0]] <= wr_data;
        end
        rg_w1 <= rgray; rg_w2 <= rg_w1;
    end
    assign full = (wgray == {~rg_w2[AW:AW-1], rg_w2[AW-2:0]});

    always_ff @(posedge rclk) begin
        if (rrst) begin rbin <= '0; rgray <= '0; end
        else begin rbin <= rbin_n; rgray <= (rbin_n >> 1) ^ rbin_n; end
        wg_r1 <= wgray; wg_r2 <= wg_r1;
    end
    assign empty   = (rgray == wg_r2);
    assign rd_data = mem[rbin[AW-1:0]];

    logic [AW:0] wbin_s;
    always_comb for (int i = 0; i <= AW; i++) wbin_s[i] = ^(wg_r2 >> i);
    assign rd_level = wbin_s - rbin;
endmodule
