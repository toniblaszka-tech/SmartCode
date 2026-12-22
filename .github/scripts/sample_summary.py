"""Summary of a macOS `sample` file: where the main thread spends its time (inclusive), plus the heaviest path."""
import re
import sys

lines = open(sys.argv[1], errors="replace").read().split("\n")
top = int(sys.argv[2]) if len(sys.argv) > 2 else 70
threads = [i for i, l in enumerate(lines) if re.match(r"^\s+\d+ Thread_", l)]
if not threads:
    sys.exit("no threads in the sample:\n" + "\n".join(lines[:40]))
# A busy main thread belongs to several queues in the sample; it is always the first one.
start = next((i for i in threads if "main-thread" in lines[i] or "Main Thread" in lines[i]), threads[0])
print(lines[start].strip())
total = int(re.search(r"(\d+) Thread", lines[start]).group(1))
inclusive, stack, nodes = {}, [], []
for line in lines[start + 1:]:
    m = re.match(r"^([ +!:|]*)(\d+) (.*)$", line)
    if not m or " Thread_" in line:
        break
    depth, count = len(m.group(1)), int(m.group(2))
    name = re.sub(r"  \[0x.*", "", re.sub(r"\s+\(in ([^)]*)\).*", r" [\1]", m.group(3)))[:150]
    while stack and stack[-1][0] >= depth:
        stack.pop()
    if name not in (s[1] for s in stack):
        inclusive[name] = inclusive.get(name, 0) + count
    stack.append((depth, name))
    nodes.append((depth, count, name))
print(f"main thread: {total} samples")
idle = sum(v for k, v in inclusive.items() if k.startswith("mach_msg2_trap"))
print(f"busy: {100 - 100 * idle / total:.0f} %")
own = [(v, k) for k, v in inclusive.items() if "[SmartCode" in k]
print("-- app code")
for v, k in sorted(own, reverse=True)[:top]:
    print(f"{100 * v / total:5.1f} % {k}")
print("-- system")
for v, k in sorted(((v, k) for k, v in inclusive.items() if "[SmartCode" not in k), reverse=True)[:top + 40]:
    print(f"{100 * v / total:5.1f} % {k}")
print("-- heaviest path")
depth, i = -1, 0
while i < len(nodes):
    children, j = [], i
    level = None
    while j < len(nodes) and nodes[j][0] > depth:
        level = nodes[j][0] if level is None else level
        if nodes[j][0] == level:
            children.append(j)
        j += 1
    if not children:
        break
    best = max(children, key=lambda c: nodes[c][1])
    if nodes[best][1] < total * 0.04:
        break
    print(f"{nodes[best][1]:5d} {nodes[best][2]}")
    depth, i = nodes[best][0], best + 1
