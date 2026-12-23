"""usage: rule.py <workdir> <rtl|gates>, after score.py has run the submitted files with both bit orders.
What does a load leave in the register? The rule: the first bit received at bit 31, the second at 30, down to the eighth at 24, and
24 copies of the eighth below. Exit code 0 if every load in both runs left exactly that, 3 if one did not. Any other: it broke."""
import sys
from model import CYCLES, FIRST_USE, PER_NET, nets, read_log

work, subject = sys.argv[1:3]
bad = 0
for order in ('low', 'high'):
    rows = read_log(f"{work}/{subject}-ship-mode0-{order}.log")
    right = total = 0
    for i, net in enumerate(nets()):
        for k, (f, c) in FIRST_USE.items():
            bits = [(net[k] >> j) & 1 for j in range(8)]
            if order == 'high':
                bits.reverse()
            want = sum(v << (31 - j) for j, v in enumerate(bits)) | (0xffffff if bits[7] else 0)
            right += rows[3 + i*PER_NET + 1 + f*CYCLES + c][3 + int(k[1])] == f"{want:08x}"
            total += 1
    bad += right != total
    print(f"{subject}, value bits {order} bit first: the register follows the rule in {right}/{total} loads")
sys.exit(3 if bad else 0)
