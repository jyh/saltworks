import SaltWorks.Silicon.Refine.PortPrint
-- Writes the design of HostPort.lean as Verilog, for link.py. Run through saltbuild's file form; OUT_DIR names the destination.
#eval show IO Unit from do
  let d := (← IO.getEnv "OUT_DIR").getD "."
  IO.FS.writeFile s!"{d}/port_lean.v" SaltWorks.Silicon.Refine.Low.Port.Print.module
  IO.println s!"emitted {d}/port_lean.v"
