# magic: the shapes of $env(GDS) to a netlist of transistors, $env(SPICE). No LEF, no DEF and no library view is read.
puts "magic [magic::version]"
drc off
crashbackups disable
locking disable
gds read $::env(GDS)
load $::env(TOP)
select top cell
puts "cells read: [llength [cellname list allcells]]"
cd $::env(WORK)
extract do local
extract no capacitance
extract no coupling
extract no resistance
extract no adjust
extract unique all
extract
ext2spice lvs
ext2spice -o $::env(SPICE) $::env(TOP).ext
feedback save $::env(WORK)/feedback.txt
quit -noprompt
