#!/bin/sh
# silent_arm_test.sh -- a simulation that dies without a word is not a green arm.
#
# Three scripts here compare a shipped arm with a mutated one. Each took the shipped arm for green when it held no FAIL line, and
# an arm whose simulator or program crashed holds none. Here `vvp`, or the C compiler, is replaced on the PATH by a program that
# leaves ONE named arm silent; the script must then not say PASS. Each script is run untouched first, and must say PASS.
#
#   sh SaltWorks/Silicon/Sim/silent_arm_test.sh        (iverilog, vvp and cc on the PATH; about 4 s; no CI job runs it)
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
RV=$(command -v vvp) && RC=$(command -v cc) && command -v iverilog >/dev/null || { echo "vvp, iverilog and cc are needed: nothing was run"; exit 2; }
W=$(mktemp -d) && [ -d "$W" ] || { echo "no scratch folder: nothing was run"; exit 2; }; trap 'rm -rf -- "${W:?}"' EXIT
mkdir "$W/bin"
cat > "$W/bin/vvp" <<END
#!/bin/sh
case "\$1" in */"\$SILENT") exit 134;; esac
exec "$RV" "\$@"
END
cat > "$W/bin/cc" <<END
#!/bin/sh
o=; p=; for a in "\$@"; do [ "\$p" = -o ] && o=\$a; p=\$a; done
case "\$o" in */"\$SILENT") printf '#!/bin/sh\nexit 139\n' > "\$o"; chmod +x "\$o"; exit 0;; esac
exec "$RC" "\$@"
END
chmod +x "$W/bin/vvp" "$W/bin/cc"
bad=0
# arm NAME WANT SILENT SCRIPT PATTERN : with that arm silent, the exit code is 0 or not as WANT says, and PATTERN is or is not a line
arm() {
  SILENT=$3 PATH="$W/bin:$PATH" sh "$HERE/$4" > "$W/out" 2>&1; rc=$?
  grep -qE "$5" "$W/out" && said=yes || said=no
  case "$2:$rc:$said" in pass:0:yes|refuse:[1-9]*:no) r=ok;; *) r=FAIL; bad=1;; esac
  echo "$r  $1 (rc $rc, the good word: $said)"
}
L=wordonly/run_lwsw_bypass_control.sh; F=../Firmware/rp2040/run_firmware_replay.sh; P=reghost/run_reghost_plus4.sh
arm "lw/sw bypass, untouched"                 pass   none      $L '^BYPASS_CONTROL=PASS'
arm "lw/sw bypass, the shipped arm silent"    refuse a.vvp     $L '^BYPASS_CONTROL=PASS'
arm "lw/sw bypass, the mutated arm silent"    refuse b.vvp     $L '^BYPASS_CONTROL=PASS'
arm "firmware replay, untouched"              pass   none      $F '^FIRMWARE_REPLAY=PASS'
arm "firmware replay, the bench silent"       refuse trace.vvp $F '^FIRMWARE_REPLAY=PASS'
arm "firmware replay, the shipped arm silent" refuse green     $F '^FIRMWARE_REPLAY=PASS'
arm "firmware replay, the mutated arm silent" refuse red       $F '^FIRMWARE_REPLAY=PASS'
arm "the +4 loop, untouched"                  pass   none      $P '^REGHOST_PLUS4=PASS'
arm "the +4 loop, the shipped arm silent"     refuse green.vvp $P '^REGHOST_PLUS4=PASS'
arm "the +4 loop, the mutated arm silent"     refuse red.vvp   $P '^REGHOST_PLUS4=PASS'
arm "the +4 loop, the gap arm silent"         refuse gap.vvp   $P 'ARM GAP IS GREEN|^REGHOST_PLUS4=PASS'
[ $bad = 0 ] && echo "no silent arm passed" || echo "A SILENT ARM PASSED"
exit $bad
