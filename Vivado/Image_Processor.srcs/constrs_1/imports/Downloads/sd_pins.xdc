# microSD slot (SPI mode). Pins taken from the Urbana schematic netlist: VERIFY against the board's XDC/schematic.
set_property -dict {PACKAGE_PIN N18 IOSTANDARD LVCMOS33} [get_ports sd_cs_n]   ;# SD_DQ3 = CS
set_property -dict {PACKAGE_PIN P17 IOSTANDARD LVCMOS33} [get_ports sd_mosi]   ;# SD_CMD = MOSI
set_property -dict {PACKAGE_PIN P18 IOSTANDARD LVCMOS33} [get_ports sd_sclk]   ;# SD_CLK
set_property -dict {PACKAGE_PIN M16 IOSTANDARD LVCMOS33} [get_ports sd_miso]   ;# SD_DQ0 = MISO
set_property PULLUP true [get_ports sd_miso]
