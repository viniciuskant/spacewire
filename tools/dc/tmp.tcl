# todas as lib_cells de todas as libs carregadas
set all_lc [get_lib_cells */*]
puts "total lib_cells: [sizeof_collection $all_lc]"

set icgs {}
foreach_in_collection lc $all_lc {
    # procura pino de saída de clock gated
    set gclk [get_lib_pins -quiet -of_objects $lc \
        -filter "direction == out && (lib_pin_name =~ *GCLK* || lib_pin_name =~ *GCK* || lib_pin_name =~ *CLKOUT* || lib_pin_name =~ *Q*)"]
    if {[sizeof_collection $gclk] == 0} { continue }

    # confirma que tem clock de entrada
    set clk [get_lib_pins -quiet -of_objects $lc \
        -filter "direction == in && (lib_pin_name =~ *CLK* || lib_pin_name =~ *CK*)"]
    if {[sizeof_collection $clk] == 0} { continue }

    lappend icgs [get_object_name $lc]
}

puts "ICGs encontradas: [llength $icgs]"
foreach n $icgs {
    set lc [get_lib_cells $n]
    set te [get_lib_pins -quiet -of_objects $lc \
        -filter "lib_pin_name =~ *TE* || lib_pin_name =~ *SE* || lib_pin_name =~ *TEST*"]
    if {[sizeof_collection $te] > 0} {
        puts "SIM  $n -> [get_object_name $te]"
    } else {
        puts "NAO  $n (sem TE/SE)"
    }
}
