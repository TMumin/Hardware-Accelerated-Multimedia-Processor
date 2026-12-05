`timescale 1ns / 1ps
// 640x480 image source for the video pipeline, backed by DDR3 over AXI.
//   - loader words arrive in clk_vid (push_*), cross to the AXI clock through a FIFO and are written to DDR3
//   - the selected image is fetched one line at a time into 3 rotating line buffers (two read copies each:
//     raw pixel at (x,y) and look-ahead pixel at (x+1,y+1)), so pix/pix_w behave like the old ROM outputs
//     (1 clock after the address inputs)
//   - the image changes only at a frame boundary
module ddr_image_src #(
    parameter int          NIMG     = 10,
    parameter logic [31:0] IMG_BASE = 32'h8700_0000
)(
    input  logic        clk_vid, rst_vid,
    input  logic [9:0]  drawX, drawX_n, drawY, drawY_n,   // video position and look-ahead position
    input  logic [3:0]  img_sel,
    input  logic        cam_mode,                         // 1 = show the live camera frame
    output logic [11:0] pix, pix_w,
    output logic        ready,                            // selected image is fully in DDR3
    output logic        restart,                          // DDR-side reset seen: the loader must start over
    // loader side (clk_vid)
    input  logic        push_en,
    input  logic [31:0] push_data,
    output logic        push_full,
    // camera side (pclk domain)
    input  logic        cam_pclk,
    input  logic        cam_wr_en,
    input  logic [33:0] cam_wr_data,
    output logic        cam_full,
    // AXI (aclk = MIG ui_clk)
    input  logic        aclk, aresetn,
    output logic [31:0] m_axi_awaddr, output logic [7:0] m_axi_awlen, output logic [2:0] m_axi_awsize, output logic [1:0] m_axi_awburst,
    output logic [0:0]  m_axi_awlock, output logic [3:0] m_axi_awcache, output logic [2:0] m_axi_awprot, output logic [3:0] m_axi_awqos,
    output logic        m_axi_awvalid, input logic m_axi_awready,
    output logic [31:0] m_axi_wdata, output logic [3:0] m_axi_wstrb, output logic m_axi_wlast, output logic m_axi_wvalid, input logic m_axi_wready,
    input  logic [1:0]  m_axi_bresp, input logic m_axi_bvalid, output logic m_axi_bready,
    output logic [31:0] m_axi_araddr, output logic [7:0] m_axi_arlen, output logic [2:0] m_axi_arsize, output logic [1:0] m_axi_arburst,
    output logic [0:0]  m_axi_arlock, output logic [3:0] m_axi_arcache, output logic [2:0] m_axi_arprot, output logic [3:0] m_axi_arqos,
    output logic        m_axi_arvalid, input logic m_axi_arready,
    input  logic [31:0] m_axi_rdata, input logic [1:0] m_axi_rresp, input logic m_axi_rlast, input logic m_axi_rvalid, output logic m_axi_rready
);
    // ---------------- loader FIFO ----------------
    logic [31:0] ff_data; logic ff_empty, ff_rd; logic [8:0] ff_level;
    logic rst_ui;
    assign rst_ui = ~aresetn;

    // If the DDR-side reset fires at any time (e.g. when Vitis resets the MicroBlaze system), everything already
    // written is lost, so the SD load has to restart from the beginning. Held in reset while aresetn is low.
    (* ASYNC_REG = "TRUE" *) logic [1:0] ur_s = 2'b11;
    always_ff @(posedge clk_vid) ur_s <= {ur_s[0], ~aresetn};
    assign restart = ur_s[1];

    async_fifo #(.DW(32), .AW(8)) wr_fifo (
        .wclk(clk_vid), .wrst(rst_vid | restart), .wr_en(push_en), .wr_data(push_data), .full(push_full),
        .rclk(aclk), .rrst(rst_ui), .rd_en(ff_rd), .rd_data(ff_data), .empty(ff_empty), .rd_level(ff_level)
    );

    // ---------------- camera FIFO ----------------
    logic [33:0] cf_data; logic cf_empty, cf_rd; logic [8:0] cf_level;
    logic [1:0]  cam_last_ui, cam_hold_ui; logic cam_valid_ui;
    (* ASYNC_REG = "TRUE" *) logic [1:0] cr_s = 2'b11;       // pclk-domain reset for the camera FIFO write side
    always_ff @(posedge cam_pclk) cr_s <= {cr_s[0], rst_vid | restart};
    async_fifo #(.DW(34), .AW(8)) cam_fifo (
        .wclk(cam_pclk), .wrst(cr_s[1]), .wr_en(cam_wr_en), .wr_data(cam_wr_data), .full(cam_full),
        .rclk(aclk), .rrst(rst_ui), .rd_en(cf_rd), .rd_data(cf_data), .empty(cf_empty), .rd_level(cf_level)
    );

    // ---------------- AXI master ----------------
    logic        req_ui, line_we;
    logic [8:0]  req_line_ui;
    logic [3:0]  req_img_ui, imgs_done;
    logic [1:0]  line_buf;
    logic [8:0]  line_waddr;
    logic [31:0] line_wdata;

    img_axi_master #(.NIMG(NIMG), .IMG_BASE(IMG_BASE)) axi_i (
        .aclk(aclk), .aresetn(aresetn),
        .fifo_data(ff_data), .fifo_level(ff_level), .fifo_rd(ff_rd), .imgs_done(imgs_done),
        .cam_data(cf_data), .cam_level(cf_level), .cam_rd(cf_rd), .cam_last(cam_last_ui), .cam_valid(cam_valid_ui), .cam_hold(cam_hold_ui),
        .req(req_ui), .req_line(req_line_ui), .req_img(req_img_ui),
        .line_we(line_we), .line_buf(line_buf), .line_waddr(line_waddr), .line_wdata(line_wdata),
        .awaddr(m_axi_awaddr), .awlen(m_axi_awlen), .awsize(m_axi_awsize), .awburst(m_axi_awburst),
        .awlock(m_axi_awlock), .awcache(m_axi_awcache), .awprot(m_axi_awprot), .awqos(m_axi_awqos),
        .awvalid(m_axi_awvalid), .awready(m_axi_awready),
        .wdata(m_axi_wdata), .wstrb(m_axi_wstrb), .wlast(m_axi_wlast), .wvalid(m_axi_wvalid), .wready(m_axi_wready),
        .bresp(m_axi_bresp), .bvalid(m_axi_bvalid), .bready(m_axi_bready),
        .araddr(m_axi_araddr), .arlen(m_axi_arlen), .arsize(m_axi_arsize), .arburst(m_axi_arburst),
        .arlock(m_axi_arlock), .arcache(m_axi_arcache), .arprot(m_axi_arprot), .arqos(m_axi_arqos),
        .arvalid(m_axi_arvalid), .arready(m_axi_arready),
        .rdata(m_axi_rdata), .rresp(m_axi_rresp), .rlast(m_axi_rlast), .rvalid(m_axi_rvalid), .rready(m_axi_rready)
    );

    // ---------------- line requests (clk_vid -> aclk) ----------------
    // At the start of display line y, fetch image line y+2 (y = 0..477). Rows 0 and 1 are preloaded earlier, at
    // lines 520 and 521, because the window feed reads row 0 during the two priming lines 523/524.
    logic [3:0]  sel_frame;
    logic        cam_frame;                 // latched with sel_frame
    logic [1:0]  cam_buf_frame;
    logic [1:0]  cam_last_v;                // camera buffer to show (synchronised, stable)
    logic        cam_valid_v;
    logic        req_tog;
    logic [8:0]  req_line_v;
    logic [3:0]  req_img_v;
    wire         ls = (drawX == 10'd0);
    wire [10:0]  tgt   = (drawY == 10'd520) ? 11'd0 : (drawY == 10'd521) ? 11'd1 : ({1'b0, drawY} + 11'd2);
    wire         do_rq = (drawY == 10'd520) || (drawY == 10'd521) || (drawY <= 10'd477);

    always_ff @(posedge clk_vid) begin
        if (rst_vid) begin
            sel_frame <= 4'd0; cam_frame <= 1'b0; cam_buf_frame <= 2'd0; req_tog <= 1'b0; req_line_v <= '0; req_img_v <= '0;
        end else if (ls) begin
            if (drawY == 10'd519) begin
                sel_frame     <= (img_sel >= NIMG[3:0]) ? 4'd0 : img_sel;
                cam_frame     <= cam_mode;
                cam_buf_frame <= cam_last_v;
            end
            if (do_rq) begin
                req_line_v <= tgt[8:0];
                req_img_v  <= cam_frame ? (4'(NIMG) + {2'b00, cam_buf_frame}) : sel_frame;
                req_tog    <= ~req_tog;
            end
        end
    end

    (* ASYNC_REG = "TRUE" *) logic [1:0] tog_s;
    logic tog_q;
    always_ff @(posedge aclk) begin
        tog_s <= {tog_s[0], req_tog};
        tog_q <= tog_s[1];
    end
    assign req_ui      = (tog_s[1] != tog_q) && aresetn;
    assign req_line_ui = req_line_v;      // stable for >= 25 us after the toggle
    assign req_img_ui  = req_img_v;

    // ---------------- images-done (aclk -> clk_vid), gray coded ----------------
    logic [3:0] done_gray;
    (* ASYNC_REG = "TRUE" *) logic [3:0] dg_s1, dg_s2;
    logic [3:0] done_vid;
    always_ff @(posedge aclk) done_gray <= (imgs_done >> 1) ^ imgs_done;
    always_ff @(posedge clk_vid) begin
        dg_s1 <= done_gray; dg_s2 <= dg_s1;
        for (int i = 0; i < 4; i++) done_vid[i] <= ^(dg_s2 >> i);
        ready <= cam_frame ? cam_valid_v : (sel_frame < done_vid);
    end

    // ---------------- camera status (aclk -> clk_vid) and buffer in use (clk_vid -> aclk) ----------------
    // Both are quasi-static; each is accepted only after two equal consecutive samples.
    (* ASYNC_REG = "TRUE" *) logic [2:0] cs1, cs2; logic [2:0] cs3;
    always_ff @(posedge clk_vid) begin
        cs1 <= {cam_valid_ui, cam_last_ui}; cs2 <= cs1; cs3 <= cs2;
        if (cs2 == cs3) {cam_valid_v, cam_last_v} <= cs3;
        if (rst_vid) begin cam_valid_v <= 1'b0; cam_last_v <= '0; end
    end
    logic [1:0] hold_v;
    always_ff @(posedge clk_vid) hold_v <= cam_frame ? cam_buf_frame : 2'd3;
    (* ASYNC_REG = "TRUE" *) logic [1:0] h1, h2; logic [1:0] h3, h_ok = 2'd3;
    always_ff @(posedge aclk) begin
        h1 <= hold_v; h2 <= h1; h3 <= h2;
        if (h2 == h3) h_ok <= h3;
    end
    assign cam_hold_ui = h_ok;

    // ---------------- line buffers ----------------
    logic [31:0] rq [3], lq [3];
    for (genvar k = 0; k < 3; k++) begin : lb
        (* ram_style = "block" *) logic [31:0] mem_r [0:319];
        (* ram_style = "block" *) logic [31:0] mem_l [0:319];
        always_ff @(posedge aclk) if (line_we && line_buf == 2'(k)) begin
            mem_r[line_waddr] <= line_wdata;
            mem_l[line_waddr] <= line_wdata;
        end
        always_ff @(posedge clk_vid) begin
            rq[k] <= mem_r[drawX[9:1]];
            lq[k] <= mem_l[drawX_n[9:1]];
        end
    end
    logic        rh_d, lh_d;
    logic [1:0]  rsel_d, lsel_d;
    always_ff @(posedge clk_vid) begin
        rh_d   <= drawX[0];
        lh_d   <= drawX_n[0];
        rsel_d <= 2'(drawY % 3);
        lsel_d <= 2'(drawY_n % 3);
    end
    wire [31:0] rword = (rsel_d == 2'd0) ? rq[0] : (rsel_d == 2'd1) ? rq[1] : rq[2];
    wire [31:0] lword = (lsel_d == 2'd0) ? lq[0] : (lsel_d == 2'd1) ? lq[1] : lq[2];
    assign pix   = rh_d ? rword[27:16] : rword[11:0];
    assign pix_w = lh_d ? lword[27:16] : lword[11:0];
endmodule