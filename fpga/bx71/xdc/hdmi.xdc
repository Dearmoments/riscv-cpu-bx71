# BX71 J2, Bank 34. Pin order matches the BX71 HDMI colour-bar reference.
set_property -dict {PACKAGE_PIN U18 IOSTANDARD LVCMOS33} [get_ports clk50]
create_clock -name bx71_osc -period 20.000 [get_ports clk50]
# Blue (+ H/V control), green, red, forwarded pixel clock.
set_property PACKAGE_PIN V20 [get_ports {hdmi_p[0]}]
set_property PACKAGE_PIN W20 [get_ports {hdmi_n[0]}]
set_property PACKAGE_PIN T20 [get_ports {hdmi_p[1]}]
set_property PACKAGE_PIN U20 [get_ports {hdmi_n[1]}]
set_property PACKAGE_PIN N20 [get_ports {hdmi_p[2]}]
set_property PACKAGE_PIN P20 [get_ports {hdmi_n[2]}]
set_property PACKAGE_PIN N18 [get_ports {hdmi_p[3]}]
set_property PACKAGE_PIN P19 [get_ports {hdmi_n[3]}]
set_property IOSTANDARD TMDS_33 [get_ports {hdmi_p[*] hdmi_n[*]}]
