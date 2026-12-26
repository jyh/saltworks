"""micropython start.py ROOT [NAME=VALUE...]: the board's own start-up file, then what a person types at the prompt.

ROOT is the board's file system as run.py makes it. NAME=VALUE sets a fault in net.py."""

import os
import sys
import vfs

root, faults = sys.argv[1], sys.argv[2:]
vfs.umount("/")
vfs.mount(vfs.VfsPosix(root), "/")
os.chdir("/")
sys.path[:] = ["", "/model", ".frozen", "/lib"]
from net import NET

for f in faults:
    name, value = f.split("=")
    setattr(NET, name, int(value))
import main

print("PROMPT")
try:
    import first_day

    print("ENDED", first_day.on_board())
except Exception as e:
    print("ENDED", type(e).__name__ + ":", e)
print("DRIVEN BY BOTH", NET.both)
print("X BEFORE THE RESET", NET.x_before, "AFTER", NET.x_after, "ASKS", NET.asks)
