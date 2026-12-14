# VGA pixel clock. Host bus timing requires the actual board/level-shifter delays.
create_clock -name clk -period 40.000 [get_ports {clk}]
derive_clock_uncertainty
