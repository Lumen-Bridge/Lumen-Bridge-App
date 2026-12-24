"""Summarize LiteRtMetrics debug lines from a single process and model."""

import re
import sys
from statistics import median


def summarize(lines):
    timings = {}
    rss = []
    peak = []
    for line in lines:
        match = re.search(r"warm=(true|false) readyMs=(\d+) firstMs=(\d+) totalMs=(\d+)", line)
        if not match:
            continue
        backend = re.search(r"backend=(CPU|GPU)\b", line)
        group = (backend[1] if backend else "unknown", match[1])
        timings.setdefault(group, []).append(tuple(map(int, match.groups()[1:])))
        for field, values in (("VmRSS", rss), ("VmHWM", peak)):
            value = re.search(field + r":\s*(\d+) kB", line)
            if value:
                values.append(int(value[1]) / 1024)

    if not any(timings.values()):
        raise SystemExit("No completed LiteRtMetrics samples with a text response.")
    for (backend, warm), samples in sorted(timings.items()):
        if samples:
            ready, first, total = map(median, zip(*samples))
            print(f"backend={backend} warm={warm} n={len(samples)} median ready={ready:g} ms "
                  f"first={first:g} ms total={total:g} ms")
    if rss:
        print("Process RSS after each reply (MiB)", " ".join(f"{n:.1f}" for n in rss))
    if peak:
        print(f"Process lifetime peak RSS {max(peak):.1f} MiB")


if __name__ == "__main__":
    summarize(sys.stdin)
