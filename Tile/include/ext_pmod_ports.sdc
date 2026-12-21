# supertile_clk.sdc + set_load on all 104 EXT_PMOD
# output ports that drive a FLUT51PSDM input: FLUT input-net load (nom SPEF wire + slow pin C) x 1.2.
# LibreLane base.sdc, but with one clock UserCLK on all CLOCK_PORT entries.

set clk_ports [get_ports $::env(CLOCK_PORT)]
if { [llength $clk_ports] != [llength $::env(CLOCK_PORT)] } {
    error "supertile_clk.sdc: not all CLOCK_PORT entries ($::env(CLOCK_PORT)) exist"
}
puts "\[INFO] Using clock UserCLK on ports: $::env(CLOCK_PORT)"
create_clock $clk_ports -name UserCLK -period $::env(CLOCK_PERIOD)
set clocks [get_clocks UserCLK]

set input_delay_value [expr $::env(CLOCK_PERIOD) * $::env(IO_DELAY_CONSTRAINT) / 100]
set output_delay_value [expr $::env(CLOCK_PERIOD) * $::env(IO_DELAY_CONSTRAINT) / 100]

set_max_fanout $::env(MAX_FANOUT_CONSTRAINT) [current_design]
if { [info exists ::env(MAX_TRANSITION_CONSTRAINT)] } {
    set_max_transition $::env(MAX_TRANSITION_CONSTRAINT) [current_design]
}
if { [info exists ::env(MAX_CAPACITANCE_CONSTRAINT)] } {
    set_max_capacitance $::env(MAX_CAPACITANCE_CONSTRAINT) [current_design]
}

set all_inputs_wo_clk [list]
foreach p [all_inputs] {
    if { [lsearch -exact $::env(CLOCK_PORT) [get_full_name $p]] < 0 } {
        lappend all_inputs_wo_clk $p
    }
}

set_input_delay $input_delay_value -clock $clocks $all_inputs_wo_clk
set_output_delay $output_delay_value -clock $clocks [all_outputs]

if { ![info exists ::env(SYNTH_CLK_DRIVING_CELL)] } {
    set ::env(SYNTH_CLK_DRIVING_CELL) $::env(SYNTH_DRIVING_CELL)
}
set_driving_cell \
    -lib_cell [lindex [split $::env(SYNTH_DRIVING_CELL) "/"] 0] \
    -pin [lindex [split $::env(SYNTH_DRIVING_CELL) "/"] 1] \
    $all_inputs_wo_clk
set_driving_cell \
    -lib_cell [lindex [split $::env(SYNTH_CLK_DRIVING_CELL) "/"] 0] \
    -pin [lindex [split $::env(SYNTH_CLK_DRIVING_CELL) "/"] 1] \
    $clk_ports

# OUTPUT_CAP_LOAD models the neighbour tile's data-input load; clock pass-through outputs (FABulous.ClockPassThrough
# buffer) drive the next tile's clock pin instead and are checked with their real load at eFPGA level
set clock_pass_buffer_pattern "*clk_pass_buf"
set clock_pass_names [list]
set clock_pass_buffers [get_cells -quiet $clock_pass_buffer_pattern]
if { [llength $clock_pass_buffers] > 0 } {
    set clock_pass_nets [get_nets -quiet -of_objects [get_pins -of_objects $clock_pass_buffers -filter "direction == output"]]
    foreach p [get_ports -quiet -of_objects $clock_pass_nets] { lappend clock_pass_names [get_full_name $p] }
}
set data_outputs [list]
foreach p [all_outputs] {
    if { [get_full_name $p] ni $clock_pass_names } { lappend data_outputs [get_full_name $p] }
}
if { [llength $data_outputs] > 0 } {
    set_load [expr $::env(OUTPUT_CAP_LOAD) / 1000.0] [get_ports $data_outputs]
}
set_clock_uncertainty $::env(CLOCK_UNCERTAINTY_CONSTRAINT) $clocks
set_clock_transition $::env(CLOCK_TRANSITION_CONSTRAINT) $clocks
set_timing_derate -early [expr 1-[expr $::env(TIME_DERATING_CONSTRAINT) / 100.0]]
set_timing_derate -late [expr 1+[expr $::env(TIME_DERATING_CONSTRAINT) / 100.0]]

if { [info exists ::env(OPENLANE_SDC_IDEAL_CLOCKS)] && $::env(OPENLANE_SDC_IDEAL_CLOCKS) } {
    unset_propagated_clock [all_clocks]
} else {
    set_propagated_clock [all_clocks]
}

# per-port FLUT input load (fF / 1000), overrides OUTPUT_CAP_LOAD on these ports
set_load 0.100 [get_ports {Tile_X0Y0_S1BEG[0]}]
set_load 0.160 [get_ports {Tile_X0Y0_S1BEG[1]}]
set_load 0.160 [get_ports {Tile_X0Y0_S1BEG[2]}]
set_load 0.200 [get_ports {Tile_X0Y0_S1BEG[3]}]
set_load 0.180 [get_ports {Tile_X0Y0_S2BEG[0]}]
set_load 0.170 [get_ports {Tile_X0Y0_S2BEG[1]}]
set_load 0.130 [get_ports {Tile_X0Y0_S2BEG[2]}]
set_load 0.110 [get_ports {Tile_X0Y0_S2BEG[3]}]
set_load 0.150 [get_ports {Tile_X0Y0_S2BEG[4]}]
set_load 0.140 [get_ports {Tile_X0Y0_S2BEG[5]}]
set_load 0.150 [get_ports {Tile_X0Y0_S2BEG[6]}]
set_load 0.170 [get_ports {Tile_X0Y0_S2BEG[7]}]
set_load 0.130 [get_ports {Tile_X0Y0_S2BEGb[0]}]
set_load 0.150 [get_ports {Tile_X0Y0_S2BEGb[1]}]
set_load 0.150 [get_ports {Tile_X0Y0_S2BEGb[2]}]
set_load 0.140 [get_ports {Tile_X0Y0_S2BEGb[3]}]
set_load 0.150 [get_ports {Tile_X0Y0_S2BEGb[4]}]
set_load 0.110 [get_ports {Tile_X0Y0_S2BEGb[5]}]
set_load 0.120 [get_ports {Tile_X0Y0_S2BEGb[6]}]
set_load 0.140 [get_ports {Tile_X0Y0_S2BEGb[7]}]
set_load 0.160 [get_ports {Tile_X0Y0_S4BEG[0]}]
set_load 0.010 [get_ports {Tile_X0Y0_S4BEG[10]}]
set_load 0.020 [get_ports {Tile_X0Y0_S4BEG[11]}]
set_load 0.010 [get_ports {Tile_X0Y0_S4BEG[12]}]
set_load 0.010 [get_ports {Tile_X0Y0_S4BEG[13]}]
set_load 0.010 [get_ports {Tile_X0Y0_S4BEG[14]}]
set_load 0.010 [get_ports {Tile_X0Y0_S4BEG[15]}]
set_load 0.150 [get_ports {Tile_X0Y0_S4BEG[1]}]
set_load 0.120 [get_ports {Tile_X0Y0_S4BEG[2]}]
set_load 0.110 [get_ports {Tile_X0Y0_S4BEG[3]}]
set_load 0.020 [get_ports {Tile_X0Y0_S4BEG[4]}]
set_load 0.010 [get_ports {Tile_X0Y0_S4BEG[5]}]
set_load 0.020 [get_ports {Tile_X0Y0_S4BEG[6]}]
set_load 0.020 [get_ports {Tile_X0Y0_S4BEG[7]}]
set_load 0.010 [get_ports {Tile_X0Y0_S4BEG[8]}]
set_load 0.020 [get_ports {Tile_X0Y0_S4BEG[9]}]
set_load 0.170 [get_ports {Tile_X0Y0_SS4BEG[0]}]
set_load 0.010 [get_ports {Tile_X0Y0_SS4BEG[10]}]
set_load 0.010 [get_ports {Tile_X0Y0_SS4BEG[11]}]
set_load 0.010 [get_ports {Tile_X0Y0_SS4BEG[12]}]
set_load 0.010 [get_ports {Tile_X0Y0_SS4BEG[13]}]
set_load 0.010 [get_ports {Tile_X0Y0_SS4BEG[14]}]
set_load 0.010 [get_ports {Tile_X0Y0_SS4BEG[15]}]
set_load 0.140 [get_ports {Tile_X0Y0_SS4BEG[1]}]
set_load 0.150 [get_ports {Tile_X0Y0_SS4BEG[2]}]
set_load 0.140 [get_ports {Tile_X0Y0_SS4BEG[3]}]
set_load 0.010 [get_ports {Tile_X0Y0_SS4BEG[4]}]
set_load 0.020 [get_ports {Tile_X0Y0_SS4BEG[5]}]
set_load 0.020 [get_ports {Tile_X0Y0_SS4BEG[6]}]
set_load 0.010 [get_ports {Tile_X0Y0_SS4BEG[7]}]
set_load 0.030 [get_ports {Tile_X0Y0_SS4BEG[8]}]
set_load 0.010 [get_ports {Tile_X0Y0_SS4BEG[9]}]
set_load 0.100 [get_ports {Tile_X1Y0_S1BEG[0]}]
set_load 0.140 [get_ports {Tile_X1Y0_S1BEG[1]}]
set_load 0.160 [get_ports {Tile_X1Y0_S1BEG[2]}]
set_load 0.240 [get_ports {Tile_X1Y0_S1BEG[3]}]
set_load 0.190 [get_ports {Tile_X1Y0_S2BEG[0]}]
set_load 0.130 [get_ports {Tile_X1Y0_S2BEG[1]}]
set_load 0.130 [get_ports {Tile_X1Y0_S2BEG[2]}]
set_load 0.110 [get_ports {Tile_X1Y0_S2BEG[3]}]
set_load 0.150 [get_ports {Tile_X1Y0_S2BEG[4]}]
set_load 0.140 [get_ports {Tile_X1Y0_S2BEG[5]}]
set_load 0.170 [get_ports {Tile_X1Y0_S2BEG[6]}]
set_load 0.200 [get_ports {Tile_X1Y0_S2BEG[7]}]
set_load 0.130 [get_ports {Tile_X1Y0_S2BEGb[0]}]
set_load 0.150 [get_ports {Tile_X1Y0_S2BEGb[1]}]
set_load 0.170 [get_ports {Tile_X1Y0_S2BEGb[2]}]
set_load 0.200 [get_ports {Tile_X1Y0_S2BEGb[3]}]
set_load 0.200 [get_ports {Tile_X1Y0_S2BEGb[4]}]
set_load 0.110 [get_ports {Tile_X1Y0_S2BEGb[5]}]
set_load 0.120 [get_ports {Tile_X1Y0_S2BEGb[6]}]
set_load 0.140 [get_ports {Tile_X1Y0_S2BEGb[7]}]
set_load 0.160 [get_ports {Tile_X1Y0_S4BEG[0]}]
set_load 0.010 [get_ports {Tile_X1Y0_S4BEG[10]}]
set_load 0.020 [get_ports {Tile_X1Y0_S4BEG[11]}]
set_load 0.010 [get_ports {Tile_X1Y0_S4BEG[12]}]
set_load 0.010 [get_ports {Tile_X1Y0_S4BEG[13]}]
set_load 0.010 [get_ports {Tile_X1Y0_S4BEG[14]}]
set_load 0.010 [get_ports {Tile_X1Y0_S4BEG[15]}]
set_load 0.150 [get_ports {Tile_X1Y0_S4BEG[1]}]
set_load 0.120 [get_ports {Tile_X1Y0_S4BEG[2]}]
set_load 0.110 [get_ports {Tile_X1Y0_S4BEG[3]}]
set_load 0.020 [get_ports {Tile_X1Y0_S4BEG[4]}]
set_load 0.010 [get_ports {Tile_X1Y0_S4BEG[5]}]
set_load 0.020 [get_ports {Tile_X1Y0_S4BEG[6]}]
set_load 0.020 [get_ports {Tile_X1Y0_S4BEG[7]}]
set_load 0.010 [get_ports {Tile_X1Y0_S4BEG[8]}]
set_load 0.020 [get_ports {Tile_X1Y0_S4BEG[9]}]
set_load 0.190 [get_ports {Tile_X1Y0_SS4BEG[0]}]
set_load 0.010 [get_ports {Tile_X1Y0_SS4BEG[10]}]
set_load 0.010 [get_ports {Tile_X1Y0_SS4BEG[11]}]
set_load 0.010 [get_ports {Tile_X1Y0_SS4BEG[12]}]
set_load 0.010 [get_ports {Tile_X1Y0_SS4BEG[13]}]
set_load 0.010 [get_ports {Tile_X1Y0_SS4BEG[14]}]
set_load 0.010 [get_ports {Tile_X1Y0_SS4BEG[15]}]
set_load 0.140 [get_ports {Tile_X1Y0_SS4BEG[1]}]
set_load 0.160 [get_ports {Tile_X1Y0_SS4BEG[2]}]
set_load 0.140 [get_ports {Tile_X1Y0_SS4BEG[3]}]
set_load 0.010 [get_ports {Tile_X1Y0_SS4BEG[4]}]
set_load 0.020 [get_ports {Tile_X1Y0_SS4BEG[5]}]
set_load 0.020 [get_ports {Tile_X1Y0_SS4BEG[6]}]
set_load 0.010 [get_ports {Tile_X1Y0_SS4BEG[7]}]
set_load 0.030 [get_ports {Tile_X1Y0_SS4BEG[8]}]
set_load 0.010 [get_ports {Tile_X1Y0_SS4BEG[9]}]
