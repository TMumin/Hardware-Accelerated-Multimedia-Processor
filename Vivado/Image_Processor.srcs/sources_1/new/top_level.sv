`timescale 1ns / 1ps
// Module Name: top_level
//
// CONV_GPIO: uncomment the next line AFTER adding the dual-channel AXI GPIO (axi_gpio_conv) to the block
// design and making its two channels external as gpio_conv_data and gpio_conv_ctl.
`define CONV_GPIO

module top_level(
    input logic Clk,                    // 100 MHz board clock, used by clk_wiz for HDMI
    input logic reset_rtl_0,

    //MIG differential system clock
    input  logic SYS_CLK_clk_n,
    input  logic SYS_CLK_clk_p,

    //DDR3
    output logic [12:0] ddr3_addr,
    output logic [2:0]  ddr3_ba,
    output logic        ddr3_cas_n,
    output logic [0:0]  ddr3_ck_n,
    output logic [0:0]  ddr3_ck_p,
    output logic [0:0]  ddr3_cke,
    output logic [1:0]  ddr3_dm,
    inout  wire  [15:0] ddr3_dq,
    inout  wire  [1:0]  ddr3_dqs_n,
    inout  wire  [1:0]  ddr3_dqs_p,
    output logic [0:0]  ddr3_odt,
    output logic        ddr3_ras_n,
    output logic        ddr3_reset_n,
    output logic        ddr3_we_n,

    //USB signals
    input logic [0:0] gpio_usb_int_tri_i,
    output logic gpio_usb_rst_tri_o,
    input logic usb_spi_miso,
    output logic usb_spi_mosi,
    output logic usb_spi_sclk,
    output logic usb_spi_ss,
    
    //UART
    input logic uart_rtl_0_rxd,
    output logic uart_rtl_0_txd,
    
    //HDMI
    output logic hdmi_tmds_clk_n,
    output logic hdmi_tmds_clk_p,
    output logic [2:0]hdmi_tmds_data_n,
    output logic [2:0]hdmi_tmds_data_p,

    //SD card (SPI mode)
    output logic sd_cs_n,
    output logic sd_mosi,
    output logic sd_sclk,
    input  logic sd_miso,

    //Onboard potentiometer (XADC dedicated analog inputs)
    input  logic vp_in,
    input  logic vn_in,

    // OV7670 camera (Pmod A = cam_d, Pmod B = control)
    input  logic [7:0] cam_d,
    input  logic       cam_pclk,
    input  logic       cam_vsync,
    input  logic       cam_href,
    output logic       cam_xclk,
    output logic       cam_sioc,
    inout  wire        cam_siod
    );
    
    logic [31:0] keycode0_gpio, keycode1_gpio;  // keycode1_gpio unused
    logic [31:0] conv_data, conv_ctl;           // MicroBlaze -> convolution register file
`ifndef CONV_GPIO
    assign conv_data = 32'd0;
    assign conv_ctl  = 32'd0;
`endif
    logic [9:0]  drawX_2, drawY_2;              // pixel coordinates aligned with the t=2 output pixel
    logic clk_25MHz, clk_125MHz;
    logic locked;
    logic [9:0] drawX, drawY;

    logic hsync, vsync, vde;
    logic [3:0] red_raw, green_raw, blue_raw;
    logic reset_ah;
    
    logic hsync_1, vsync_1, vde_1, hsync_2, vsync_2, vde_2;
    logic [9:0] drawX_d, drawY_d;
    logic [3:0] red_filtered, green_filtered, blue_filtered;   // final pixel (after HUD overlay)
    logic [3:0] red_mux, green_mux, blue_mux;                  // filter mux output
    
    assign reset_ah = reset_rtl_0;
    
    always_ff @ (posedge clk_25MHz) begin
        hsync_1 <= hsync;
        vsync_1 <= vsync;
        vde_1 <= vde;
        hsync_2 <= hsync_1;
        vsync_2 <= vsync_1;
        vde_2 <= vde_1;
        drawX_d <= drawX;
        drawY_d <= drawY;
        drawX_2 <= drawX_d;
        drawY_2 <= drawY_d;
    end
    
    //To prevent trailing window
    logic [9:0]  drawX_n, drawY_n;
    logic [11:0] pix_w;
    
    logic en_w, shift_w;                        // window enables, aligned with the look-ahead pixel (t=1)
    window_feed window_feed_i(.clk(clk_25MHz), .drawX(drawX), .drawY(drawY),
                              .drawX_n(drawX_n), .drawY_n(drawY_n), .en_w(en_w), .shift_w(shift_w));
    
    // AXI master to DDR3 (through the block design interconnect)
    logic        ui_clk, ui_aresetn;
    logic [11:0] device_temp;                   // XADC temperature for the MIG (its own XADC is disabled)
    logic [31:0] img_axi_awaddr, img_axi_wdata, img_axi_araddr, img_axi_rdata;
    logic [7:0]  img_axi_awlen, img_axi_arlen;
    logic [2:0]  img_axi_awsize, img_axi_awprot, img_axi_arsize, img_axi_arprot;
    logic [1:0]  img_axi_awburst, img_axi_arburst, img_axi_bresp, img_axi_rresp;
    logic [0:0]  img_axi_awlock, img_axi_arlock;
    logic [3:0]  img_axi_awcache, img_axi_awqos, img_axi_wstrb, img_axi_arcache, img_axi_arqos;
    logic        img_axi_awvalid, img_axi_awready, img_axi_wlast, img_axi_wvalid, img_axi_wready;
    logic        img_axi_bvalid, img_axi_bready, img_axi_arvalid, img_axi_arready;
    logic        img_axi_rlast, img_axi_rvalid, img_axi_rready;

    mb_block mb_block_i (
        .SYS_CLK_clk_n(SYS_CLK_clk_n),
        .SYS_CLK_clk_p(SYS_CLK_clk_p),
        .ui_clk(ui_clk),
        .device_temp_i(device_temp),
        .ui_aresetn(ui_aresetn),
        .img_axi_awaddr(img_axi_awaddr), .img_axi_awlen(img_axi_awlen), .img_axi_awsize(img_axi_awsize),
        .img_axi_awburst(img_axi_awburst), .img_axi_awlock(img_axi_awlock), .img_axi_awcache(img_axi_awcache),
        .img_axi_awprot(img_axi_awprot), .img_axi_awqos(img_axi_awqos),
        .img_axi_awvalid(img_axi_awvalid), .img_axi_awready(img_axi_awready),
        .img_axi_wdata(img_axi_wdata), .img_axi_wstrb(img_axi_wstrb), .img_axi_wlast(img_axi_wlast),
        .img_axi_wvalid(img_axi_wvalid), .img_axi_wready(img_axi_wready),
        .img_axi_bresp(img_axi_bresp), .img_axi_bvalid(img_axi_bvalid), .img_axi_bready(img_axi_bready),
        .img_axi_araddr(img_axi_araddr), .img_axi_arlen(img_axi_arlen), .img_axi_arsize(img_axi_arsize),
        .img_axi_arburst(img_axi_arburst), .img_axi_arlock(img_axi_arlock), .img_axi_arcache(img_axi_arcache),
        .img_axi_arprot(img_axi_arprot), .img_axi_arqos(img_axi_arqos),
        .img_axi_arvalid(img_axi_arvalid), .img_axi_arready(img_axi_arready),
        .img_axi_rdata(img_axi_rdata), .img_axi_rresp(img_axi_rresp), .img_axi_rlast(img_axi_rlast),
        .img_axi_rvalid(img_axi_rvalid), .img_axi_rready(img_axi_rready),
        .ddr3_addr(ddr3_addr),
        .ddr3_ba(ddr3_ba),
        .ddr3_cas_n(ddr3_cas_n),
        .ddr3_ck_n(ddr3_ck_n),
        .ddr3_ck_p(ddr3_ck_p),
        .ddr3_cke(ddr3_cke),
        .ddr3_dm(ddr3_dm),
        .ddr3_dq(ddr3_dq),
        .ddr3_dqs_n(ddr3_dqs_n),
        .ddr3_dqs_p(ddr3_dqs_p),
        .ddr3_odt(ddr3_odt),
        .ddr3_ras_n(ddr3_ras_n),
        .ddr3_reset_n(ddr3_reset_n),
        .ddr3_we_n(ddr3_we_n),
        .gpio_usb_int_tri_i(gpio_usb_int_tri_i),
        .gpio_usb_keycode_0_tri_o(keycode0_gpio),
        .gpio_usb_keycode_1_tri_i(32'b0),
        .gpio_usb_keycode_1_tri_o(keycode1_gpio),
        .gpio_usb_keycode_1_tri_t(),
`ifdef CONV_GPIO
        .gpio_conv_data_tri_o(conv_data),
        .gpio_conv_ctl_tri_o(conv_ctl),
`endif
        .gpio_usb_rst_tri_o(gpio_usb_rst_tri_o),
        .reset_rtl_0(~reset_ah), //Block designs expect active low reset, all other modules are active high
        .uart_rxd(uart_rtl_0_rxd),
        .uart_txd(uart_rtl_0_txd),
        .usb_spi_miso(usb_spi_miso),
        .usb_spi_mosi(usb_spi_mosi),
        .usb_spi_sclk(usb_spi_sclk),
        .usb_spi_ss(usb_spi_ss)
    );
        
    //clock wizard configured with a 1x and 5x clock for HDMI
    clk_wiz_0 clk_wiz (
        .clk_out1(clk_25MHz),
        .clk_out2(clk_125MHz),
        .reset(reset_ah),
        .locked(locked),
        .clk_in1(Clk)
    );
    
    //VGA Sync signal generator
    vga_controller vga (
        .pixel_clk(clk_25MHz),
        .reset(reset_ah),
        .hs(hsync),
        .vs(vsync),
        .active_nblank(vde),
        .drawX(drawX),
        .drawY(drawY)
    );    

    //Real Digital VGA to HDMI converter
    hdmi_tx_0 vga_to_hdmi (
    
        //Clocking and Reset
        .pix_clk(clk_25MHz),
        .pix_clkx5(clk_125MHz),
        .pix_clk_locked(locked),
        .rst(reset_ah),
        
        //Color and Sync Signals
        .red(red_filtered),
        .green(green_filtered),
        .blue(blue_filtered),
        .hsync(hsync_2),
        .vsync(vsync_2),
        .vde(vde_2),
        
        //aux Data (unused)
        .aux0_din(4'b0),
        .aux1_din(4'b0),
        .aux2_din(4'b0),
        .ade(1'b0),
        
        //Differential outputs
        .TMDS_CLK_P(hdmi_tmds_clk_p),          
        .TMDS_CLK_N(hdmi_tmds_clk_n),          
        .TMDS_DATA_P(hdmi_tmds_data_p),         
        .TMDS_DATA_N(hdmi_tmds_data_n)          
    );
    
    logic [11:0] pix, pix_d;
    
    always_ff @ (posedge clk_25MHz) begin
        pix_d <= pix;
    end

    
    assign red_raw = pix_d[11:8];
    assign green_raw = pix_d[7:4];
    assign blue_raw = pix_d[3:0];
    
    logic [7:0] keycode, keycode_meta, keycode_last, keycode_prev;
    // ---- SD gallery: 10 images (keys 1..9,0), 640x480, loaded from the SD card into DDR3 at boot ----
    logic        sd_push_en, sd_push_full, sd_done, sd_error, img_ready, img_restart;
    logic [31:0] sd_push_data;
    logic [3:0]  img_sel = 4'd0;                 // default: image 1

    sd_image_loader #(.NIMG(10), .SECT_PER_IMG(1200), .BASE_SECTOR(32'd0), .SDHC(1'b1)) sd_loader_i (
        .clk(clk_25MHz), .rst(reset_ah | ~locked | img_restart),    // restart the load if the DDR side was reset
        .push_en(sd_push_en), .push_data(sd_push_data), .full(sd_push_full),
        .done(sd_done), .error(sd_error),
        .sd_cs_n(sd_cs_n), .sd_sclk(sd_sclk), .sd_mosi(sd_mosi), .sd_miso(sd_miso)
    );

    // ---- OV7670 camera: XCLK = 25 MHz, SCCB register setup, RGB565 capture -> DDR3 frame buffers ----
    logic cam_mode = 1'b0;                       // 0 = image mode (default), 1 = camera mode ('\\' key)
    logic cam_sda_low, cam_cfg_done;
    logic        cam_wr_en, cam_full;
    logic [33:0] cam_wr_data;
    wire         cam_pclk_g;
    BUFG cam_pclk_bufg (.I(cam_pclk), .O(cam_pclk_g));
    ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b0), .SRTYPE("SYNC")) cam_xclk_oddr (
        .Q(cam_xclk), .C(clk_25MHz), .CE(1'b1), .D1(1'b1), .D2(1'b0), .R(1'b0), .S(1'b0));
    ov7670_cfg cam_cfg_i (.clk(clk_25MHz), .rst(reset_ah | ~locked), .sioc(cam_sioc), .sda_low(cam_sda_low), .done(cam_cfg_done));
    assign cam_siod = cam_sda_low ? 1'b0 : 1'bz;
    ov7670_capture cam_cap_i (
        .pclk(cam_pclk_g), .rst_async(reset_ah | ~locked | img_restart),
        .cam_vsync(cam_vsync), .cam_href(cam_href), .cam_d(cam_d),
        .fifo_full(cam_full), .wr_en(cam_wr_en), .wr_data(cam_wr_data)
    );

    ddr_image_src #(.NIMG(10), .IMG_BASE(32'h8700_0000)) img_src_i (
        .clk_vid(clk_25MHz), .rst_vid(reset_ah | ~locked),
        .drawX(drawX), .drawX_n(drawX_n), .drawY(drawY), .drawY_n(drawY_n),
        .img_sel(img_sel), .cam_mode(cam_mode), .cam_pclk(cam_pclk_g),
        .cam_wr_en(cam_wr_en), .cam_wr_data(cam_wr_data), .cam_full(cam_full), .pix(pix), .pix_w(pix_w), .ready(img_ready), .restart(img_restart),
        .push_en(sd_push_en), .push_data(sd_push_data), .push_full(sd_push_full),
        .aclk(ui_clk), .aresetn(ui_aresetn),
        .m_axi_awaddr(img_axi_awaddr), .m_axi_awlen(img_axi_awlen), .m_axi_awsize(img_axi_awsize), .m_axi_awburst(img_axi_awburst),
        .m_axi_awlock(img_axi_awlock), .m_axi_awcache(img_axi_awcache), .m_axi_awprot(img_axi_awprot), .m_axi_awqos(img_axi_awqos),
        .m_axi_awvalid(img_axi_awvalid), .m_axi_awready(img_axi_awready),
        .m_axi_wdata(img_axi_wdata), .m_axi_wstrb(img_axi_wstrb), .m_axi_wlast(img_axi_wlast),
        .m_axi_wvalid(img_axi_wvalid), .m_axi_wready(img_axi_wready),
        .m_axi_bresp(img_axi_bresp), .m_axi_bvalid(img_axi_bvalid), .m_axi_bready(img_axi_bready),
        .m_axi_araddr(img_axi_araddr), .m_axi_arlen(img_axi_arlen), .m_axi_arsize(img_axi_arsize), .m_axi_arburst(img_axi_arburst),
        .m_axi_arlock(img_axi_arlock), .m_axi_arcache(img_axi_arcache), .m_axi_arprot(img_axi_arprot), .m_axi_arqos(img_axi_arqos),
        .m_axi_arvalid(img_axi_arvalid), .m_axi_arready(img_axi_arready),
        .m_axi_rdata(img_axi_rdata), .m_axi_rresp(img_axi_rresp), .m_axi_rlast(img_axi_rlast),
        .m_axi_rvalid(img_axi_rvalid), .m_axi_rready(img_axi_rready)
    );

    // key '1'..'9' = 0x1e..0x26 -> image 0..8, key '0' = 0x27 -> image 9 (takes effect at the next frame)
    always_ff @(posedge clk_25MHz) begin
        if (keycode >= 8'h1e && keycode <= 8'h27) img_sel <= 4'(keycode - 8'h1e);
    end

    // Black until the selected image is in DDR3; red if the SD card failed.
    logic loading_s2, error_s1, error_s2;
    always_ff @(posedge clk_25MHz) begin
        loading_s2 <= ~img_ready;
        error_s1   <= sd_error;   error_s2 <= error_s1;
    end

    // ---- onboard potentiometer: gain of the R/G/B filters (key R/T/Y) and Sobel threshold (key U) ----
    logic [11:0] pot_raw;
    logic [6:0]  pot7;
    pot_adc pot_adc_i(.clk_ui(ui_clk), .rst_ui(~ui_aresetn), .clk_vid(clk_25MHz), .vp_in(vp_in), .vn_in(vn_in),
                      .device_temp(device_temp), .pot(pot_raw), .pot7(pot7));

    // gain = pot7 / 64 : mid position = 1x, full = about 2x, zero = off (saturates at 15)
    logic [10:0] r_g, g_g, b_g;
    logic [3:0]  red_gain, green_gain, blue_gain;
    always_comb begin
        r_g = red_raw   * pot7;   red_gain   = (r_g[10:6] > 5'd15) ? 4'hF : r_g[9:6];
        g_g = green_raw * pot7;   green_gain = (g_g[10:6] > 5'd15) ? 4'hF : g_g[9:6];
        b_g = blue_raw  * pot7;   blue_gain  = (b_g[10:6] > 5'd15) ? 4'hF : b_g[9:6];
    end

    logic [3:0] gray;
    
    //Grayscale Module for regular filter
    grayscale grayscale_i(
        .r(red_raw),
        .g(green_raw),
        .b(blue_raw),
        .z(gray)
    );
    
    logic [3:0] gray_d;
    
    //Grayscale Module for Window Generator 
    grayscale grayscale_w_i(
        .r(pix_w[11:8]),
        .g(pix_w[7:4]),
        .b(pix_w[3:0]),
        .z(gray_d)
    );
    
    logic [3:0] p0_s, p1_s, p2_s, p3_s, p4_s, p5_s, p6_s, p7_s, p8_s;
    
    //Window Generator Module
    window_generator window_generator_i(
        .clk(clk_25MHz),
        .rst(reset_ah),
        .en(en_w), .shift_en(shift_w),
        .din(gray_d),
        .p0(p0_s),
        .p1(p1_s),
        .p2(p2_s),
        .p3(p3_s),
        .p4(p4_s),
        .p5(p5_s),
        .p6(p6_s),
        .p7(p7_s),
        .p8(p8_s)
    );
    
    logic edge_out;
    
    //Sobel Module (threshold set by the potentiometer)
    sobel sobel_i(
        .p0(p0_s), .p1(p1_s), .p2(p2_s), .p3(p3_s), .p4(p4_s), .p5(p5_s), .p6(p6_s), .p7(p7_s), .p8(p8_s),
        .thr(pot7),
        .edge_out(edge_out)
    );
    
    logic border;
    logic edge_actual;
    logic [3:0] sobel_color;
    
    //Final edge processing for Sobel
    always_ff @(posedge clk_25MHz) begin
        border <= 1'b0;                                  // edges are replicated now, no pass-through border
    end
    
    assign edge_actual = border ? 0 : edge_out;
    assign sobel_color = edge_actual ? 4'hf : 4'h0;
    
    //RGB Gaussian
    logic [3:0] p0_r, p1_r, p2_r, p3_r, p4_r, p5_r, p6_r, p7_r, p8_r;
    logic [3:0] p0_g, p1_g, p2_g, p3_g, p4_g, p5_g, p6_g, p7_g, p8_g;
    logic [3:0] p0_b, p1_b, p2_b, p3_b, p4_b, p5_b, p6_b, p7_b, p8_b;
    
    window_generator window_generator_r(
        .clk(clk_25MHz),
        .rst(reset_ah),
        .en(en_w), .shift_en(shift_w),
        .din(pix_w[11:8]),
        .p0(p0_r),
        .p1(p1_r),
        .p2(p2_r),
        .p3(p3_r),
        .p4(p4_r),
        .p5(p5_r),
        .p6(p6_r),
        .p7(p7_r),
        .p8(p8_r)
    );
    window_generator window_generator_g(
        .clk(clk_25MHz),
        .rst(reset_ah),
        .en(en_w), .shift_en(shift_w),
        .din(pix_w[7:4]),
        .p0(p0_g),
        .p1(p1_g),
        .p2(p2_g),
        .p3(p3_g),
        .p4(p4_g),
        .p5(p5_g),
        .p6(p6_g),
        .p7(p7_g),
        .p8(p8_g)
    );
    window_generator window_generator_b(
        .clk(clk_25MHz),
        .rst(reset_ah),
        .en(en_w), .shift_en(shift_w),
        .din(pix_w[3:0]),
        .p0(p0_b),
        .p1(p1_b),
        .p2(p2_b),
        .p3(p3_b),
        .p4(p4_b),
        .p5(p5_b),
        .p6(p6_b),
        .p7(p7_b),
        .p8(p8_b)
    );
    
    logic [3:0] red_blur, green_blur, blue_blur;
    
    gaussian gaussian_r(
        .p0(p0_r),
        .p1(p1_r),
        .p2(p2_r),
        .p3(p3_r),
        .p4(p4_r),
        .p5(p5_r),
        .p6(p6_r),
        .p7(p7_r),
        .p8(p8_r),
        .weight(red_blur)
    );
    gaussian gaussian_g(
        .p0(p0_g),
        .p1(p1_g),
        .p2(p2_g),
        .p3(p3_g),
        .p4(p4_g),
        .p5(p5_g),
        .p6(p6_g),
        .p7(p7_g),
        .p8(p8_g),
        .weight(green_blur)
    );
    gaussian gaussian_b(
        .p0(p0_b),
        .p1(p1_b),
        .p2(p2_b),
        .p3(p3_b),
        .p4(p4_b),
        .p5(p5_b),
        .p6(p6_b),
        .p7(p7_b),
        .p8(p8_b),
        .weight(blue_blur)
    );
    
    //Sharpen    
    logic [3:0] red_sharp, green_sharp, blue_sharp;
    
    sharpen sharpen_r(
        .p0(p0_r),
        .p1(p1_r),
        .p2(p2_r),
        .p3(p3_r),
        .p4(p4_r),
        .p5(p5_r),
        .p6(p6_r),
        .p7(p7_r),
        .p8(p8_r),
        .weight(red_sharp)
    );
    sharpen sharpen_g(
        .p0(p0_g),
        .p1(p1_g),
        .p2(p2_g),
        .p3(p3_g),
        .p4(p4_g),
        .p5(p5_g),
        .p6(p6_g),
        .p7(p7_g),
        .p8(p8_g),
        .weight(green_sharp)
    );
    sharpen sharpen_b(
        .p0(p0_b),
        .p1(p1_b),
        .p2(p2_b),
        .p3(p3_b),
        .p4(p4_b),
        .p5(p5_b),
        .p6(p6_b),
        .p7(p7_b),
        .p8(p8_b),
        .weight(blue_sharp)
    );
    
    //Emboss    
    logic [3:0] gray_emboss;
    
    emboss emboss_i(
        .p0(p0_s),
        .p1(p1_s),
        .p2(p2_s),
        .p3(p3_s),
        .p4(p4_s),
        .p5(p5_s),
        .p6(p6_s),
        .p7(p7_s),
        .p8(p8_s),
        .weight(gray_emboss)
    );
    
    //RGB Emboss    
    logic [3:0] red_emboss, green_emboss, blue_emboss;
    
    emboss emboss_r(
        .p0(p0_r),
        .p1(p1_r),
        .p2(p2_r),
        .p3(p3_r),
        .p4(p4_r),
        .p5(p5_r),
        .p6(p6_r),
        .p7(p7_r),
        .p8(p8_r),
        .weight(red_emboss)
    );
    emboss emboss_g(
        .p0(p0_g),
        .p1(p1_g),
        .p2(p2_g),
        .p3(p3_g),
        .p4(p4_g),
        .p5(p5_g),
        .p6(p6_g),
        .p7(p7_g),
        .p8(p8_g),
        .weight(green_emboss)
    );
    emboss emboss_b(
        .p0(p0_b),
        .p1(p1_b),
        .p2(p2_b),
        .p3(p3_b),
        .p4(p4_b),
        .p5(p5_b),
        .p6(p6_b),
        .p7(p7_b),
        .p8(p8_b),
        .weight(blue_emboss)
    );
    
    //Programmable 3x3 convolution: one register file (written by the MicroBlaze) feeds three engines (R, G, B).
    //K selects the custom kernel; ] selects a fixed Laplacian through the same engines.

    logic [71:0]       conv_kernel;
    logic [3:0]        conv_shift, conv_cursor;
    logic signed [7:0] conv_bias;
    logic              conv_edit;
    logic [3:0]        red_conv, green_conv, blue_conv;

    conv_regs conv_regs_i(
        .clk(clk_25MHz),
        .rst(reset_ah),
        .gpio_data(conv_data),
        .gpio_ctl(conv_ctl),
        .kernel(conv_kernel),
        .shift(conv_shift),
        .bias(conv_bias),
        .edit_en(conv_edit),
        .cursor(conv_cursor)
    );

    localparam logic [71:0] LAP_KERNEL = 72'hff_ff_ff_ff_08_ff_ff_ff_ff;   // -1 -1 -1 / -1 8 -1 / -1 -1 -1
    logic              lap_sel;
    logic [71:0]       eff_kernel;
    logic [3:0]        eff_shift;
    logic signed [7:0] eff_bias;
    assign lap_sel    = (keycode_last == 8'h30);
    assign eff_kernel = lap_sel ? LAP_KERNEL : conv_kernel;
    assign eff_shift  = lap_sel ? 4'd0 : conv_shift;
    assign eff_bias   = lap_sel ? 8'sd0 : conv_bias;

    conv_engine conv_r(
        .p0(p0_r), .p1(p1_r), .p2(p2_r), .p3(p3_r), .p4(p4_r), .p5(p5_r), .p6(p6_r), .p7(p7_r), .p8(p8_r),
        .kernel(eff_kernel), .shift(eff_shift), .bias(eff_bias), .out(red_conv)
    );
    conv_engine conv_g(
        .p0(p0_g), .p1(p1_g), .p2(p2_g), .p3(p3_g), .p4(p4_g), .p5(p5_g), .p6(p6_g), .p7(p7_g), .p8(p8_g),
        .kernel(eff_kernel), .shift(eff_shift), .bias(eff_bias), .out(green_conv)
    );
    conv_engine conv_b(
        .p0(p0_b), .p1(p1_b), .p2(p2_b), .p3(p3_b), .p4(p4_b), .p5(p5_b), .p6(p6_b), .p7(p7_b), .p8(p8_b),
        .kernel(eff_kernel), .shift(eff_shift), .bias(eff_bias), .out(blue_conv)
    );

    //On-screen display: filter name, plus the kernel editor while the K filter is active. Toggle with the H key.
    logic       hud_en = 1'b1;
    logic [4:0] hud_name;
    logic [2:0] hud_kind;

    always_comb begin
        case (keycode_last)
            8'h14: hud_name = 5'd0;    // Q raw
            8'h1a: hud_name = 5'd1;    // W grayscale
            8'h08: hud_name = 5'd2;    // E invert
            8'h15: hud_name = 5'd3;    // R red
            8'h17: hud_name = 5'd4;    // T green
            8'h1c: hud_name = 5'd5;    // Y blue
            8'h18: hud_name = 5'd6;    // U sobel
            8'h0c: hud_name = 5'd7;    // I gaussian
            8'h12: hud_name = 5'd8;    // O sharpen
            8'h13: hud_name = 5'd9;    // P emboss gray
            8'h2f: hud_name = 5'd10;   // [ emboss colour
            8'h0e: hud_name = 5'd11;   // K custom kernel
            8'h30: hud_name = 5'd12;   // ] laplacian
            default: hud_name = 5'd0;
        endcase
    end

    hud hud_i(
        .drawX_d(drawX_2),
        .drawY_d(drawY_2),
        .name_idx(hud_name),
        .kview(keycode_last == 8'h0e),
        .edit(conv_edit),
        .cursor(conv_cursor),
        .kernel(conv_kernel),
        .shift(conv_shift),
        .bias(conv_bias),
        .kind(hud_kind)
    );

    // Overlay colours. Panel background dims the video behind it.
    always_comb begin
        {red_filtered, green_filtered, blue_filtered} = {red_mux, green_mux, blue_mux};
        if (error_s2)        {red_filtered, green_filtered, blue_filtered} = 12'hF00;   // SD init/read failed
        else if (loading_s2) {red_filtered, green_filtered, blue_filtered} = 12'h000;   // loading
        if (hud_en && !loading_s2 && !error_s2) begin
            case (hud_kind)
                3'd1: {red_filtered, green_filtered, blue_filtered} = {2'b00, red_mux[3:2], 2'b00, green_mux[3:2], 2'b00, blue_mux[3:2]};
                3'd2: {red_filtered, green_filtered, blue_filtered} = 12'h888;   // border
                3'd3: {red_filtered, green_filtered, blue_filtered} = 12'hFFF;   // text
                3'd4: {red_filtered, green_filtered, blue_filtered} = 12'h999;   // labels, divider, hint
                3'd5: {red_filtered, green_filtered, blue_filtered} = 12'hFB0;   // cursor background
                3'd6: {red_filtered, green_filtered, blue_filtered} = 12'h000;   // text on the cursor
                default: ;
            endcase
        end
    end

    //Filter selection MUX
    
    always_comb begin
        unique case (keycode_last)
            8'h14: {red_mux, green_mux, blue_mux} = {red_raw, green_raw, blue_raw};
            8'h1a: {red_mux, green_mux, blue_mux} = {gray, gray, gray};
            8'h08: {red_mux, green_mux, blue_mux} = {~red_raw, ~green_raw, ~blue_raw};
            8'h15: {red_mux, green_mux, blue_mux} = {red_gain, 4'h0, 4'h0};
            8'h17: {red_mux, green_mux, blue_mux} = {4'h0, green_gain, 4'h0};
            8'h1c: {red_mux, green_mux, blue_mux} = {4'h0, 4'h0, blue_gain};
            8'h18: {red_mux, green_mux, blue_mux} = {sobel_color, sobel_color, sobel_color};
            8'h0c: {red_mux, green_mux, blue_mux} = border ? {red_raw, green_raw, blue_raw} : {red_blur, green_blur, blue_blur};
            8'h12: {red_mux, green_mux, blue_mux} = border ? {red_raw, green_raw, blue_raw} : {red_sharp, green_sharp, blue_sharp};
            8'h13: {red_mux, green_mux, blue_mux} = border ? {gray, gray, gray} : {gray_emboss, gray_emboss, gray_emboss};
            8'h2f: {red_mux, green_mux, blue_mux} = border ? {red_raw, green_raw, blue_raw} : {red_emboss, green_emboss, blue_emboss};
            8'h0e, 8'h30:   // K = custom kernel, ] = Laplacian (both use the convolution engines)
                {red_mux, green_mux, blue_mux} = border ? {red_raw, green_raw, blue_raw} : {red_conv, green_conv, blue_conv};
            default: {red_mux, green_mux, blue_mux} = {red_raw, green_raw, blue_raw};
        endcase
    end
    
    always_ff @(posedge clk_25MHz) begin
        keycode_meta <= keycode0_gpio[7:0];
        keycode <= keycode_meta;
        keycode_prev <= keycode;
        if (keycode == 8'h0b && keycode_prev != 8'h0b)   // 'H'
            hud_en <= ~hud_en;
        if (keycode == 8'h31 && keycode_prev != 8'h31)   // '\' / '|' : image <-> camera
            cam_mode <= ~cam_mode;
    
        if (reset_ah)
            keycode_last <= 8'h14;
        else if (keycode == 8'h14 || keycode == 8'h1a || keycode == 8'h08 || 
                 keycode == 8'h15 || keycode == 8'h17 || keycode == 8'h1c ||
                 keycode == 8'h18 || keycode == 8'h0c || keycode == 8'h12 ||
                 keycode == 8'h13 || keycode == 8'h2f ||
                 keycode == 8'h0e || keycode == 8'h30)    // K (custom kernel), ] (Laplacian)
            keycode_last <= keycode;
    end
    
endmodule