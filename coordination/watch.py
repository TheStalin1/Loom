#!/usr/bin/env python3
"""Read-only shared contribution status. No credentials, no remote code execution."""
import argparse
import hashlib
import json
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

BASE = "https://raw.githubusercontent.com/TheStalin1/Loom/dot-coordination/coordination/"
MAX_BYTES = 65536
ACTORS = ("loom", "telegram")


def fetch(actor):
    url = BASE + actor + ".json?ts=" + str(int(time.time()))
    req = Request(url, headers={"User-Agent": "Contribution-status-reader/1.0", "Cache-Control": "no-cache"})
    with urlopen(req, timeout=15) as response:
        data = response.read(MAX_BYTES+1)
    if len(data) > MAX_BYTES:
        raise ValueError("status file exceeds size limit")
    obj = json.loads(data)
    if not isinstance(obj, dict) or obj.get("actor") != actor or not isinstance(obj.get("tasks"), list):
        raise ValueError("invalid actor file")
    return hashlib.sha256(data).hexdigest(), obj


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--once", action="store_true")
    p.add_argument("--interval", type=int, default=60)
    args = p.parse_args()
    if args.interval < 30:
        p.error("interval must be at least 30 seconds")
    seen = {}
    while True:
        failed = False
        for actor in ACTORS:
            try:
                digest, obj = fetch(actor)
                if seen.get(actor) != digest:
                    print(json.dumps(obj, ensure_ascii=False, indent=2), flush=True)
                    seen[actor] = digest
            except (HTTPError, URLError, TimeoutError, ValueError, OSError) as exc:
                print(f"{actor}: status unavailable ({type(exc).__name__})", file=sys.stderr, flush=True)
                failed = True
        if args.once:
            return int(failed)
        time.sleep(args.interval)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(0)
