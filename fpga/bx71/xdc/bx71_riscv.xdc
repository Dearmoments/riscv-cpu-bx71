# ==============================================================================
# BX71 (XC7Z010-1CLG400) Pin Constraints for RV32I Hybrid SoC
# All pins verified on Bank 34 (fixed 3.3V) against BX71_V4-YT8531_8211F.pdf
# ==============================================================================
set_property BITSTREAM.CONFIG.UNUSEDPIN Pullnone [current_design]

# Onboard PL Green LED D9 (Bank 34)
set_property PACKAGE_PIN T10 [get_ports FPGA_LED0]
set_property IOSTANDARD LVCMOS33 [get_ports FPGA_LED0]

# Onboard PL User Key S3 (Active-low, Bank 34)
set_property PACKAGE_PIN T19 [get_ports FPGA_KEY0]
set_property IOSTANDARD LVCMOS33 [get_ports FPGA_KEY0]

# Physical RISC-V UART TX on GPIO1_0 (P3 Pin 1, Bank 34, 3.3V)
set_property PACKAGE_PIN P15 [get_ports RISCV_UART_TX]
set_property IOSTANDARD LVCMOS33 [get_ports RISCV_UART_TX]

# Physical RISC-V GPIO[3:0] on GPIO1_1..4 (P3, Bank 34, 3.3V)
set_property PACKAGE_PIN P14 [get_ports {RISCV_GPIO[0]}]
set_property PACKAGE_PIN N17 [get_ports {RISCV_GPIO[1]}]
set_property PACKAGE_PIN P16 [get_ports {RISCV_GPIO[2]}]
set_property PACKAGE_PIN R18 [get_ports {RISCV_GPIO[3]}]
set_property IOSTANDARD LVCMOS33 [get_ports {RISCV_GPIO[*]}]
set_property PULLDOWN TRUE [get_ports {RISCV_GPIO[*]}]

# Optional external 3.3 V RX on P3/GPIO1_35. Keep idle high without a plug.
set_property -dict {PACKAGE_PIN U12 IOSTANDARD LVCMOS33 PULLUP TRUE} [get_ports RISCV_UART_RX]
