#!/usr/bin/env python3
"""Launch Release views via Launch Services and check first-second CPU/gap budgets.

These are draw-callback measurements, not GPU or actual presentation timings.
No caches are deleted: first-run and repeat-run evidence is kept separately.
"""
import argparse
import json
import pathlib
import subprocess
import time

ROOT = pathlib.Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--budget-ms", type=float, default=100)
    parser.add_argument("--views", nargs="+", default=["galaxy", "system:sol", "planet:sol/earth", "surface:sol/earth", "star:sol"])
    args = parser.parse_args()
    app = ROOT / "builds/DerivedData/Build/Products/Release/Galaxy Simulator.app"
    output = ROOT / "builds/startup-frames"
    output.mkdir(parents=True, exist_ok=True)
    failures = []
    try:
        for view in args.views:
            for run in range(2):
                subprocess.run(["pkill", "-x", "Galaxy Simulator"], check=False, capture_output=True)
                time.sleep(1)
                path = output / f"{view.replace(':', '-').replace('/', '-')}-{run}.json"
                path.unlink(missing_ok=True)
                subprocess.run(["open", "-n", str(app), "--args", "-GSInitialView", view,
                                "-GSFrameProbe", str(path), "-GSCatalogDirectory", str(ROOT / "mac/Catalog"),
                                "-GSCatalogNoCheck", "YES", "-GSPaused", "YES"], check=True)
                deadline = time.monotonic() + 45
                while not path.exists() and time.monotonic() < deadline:
                    time.sleep(0.25)
                if not path.exists():
                    raise RuntimeError(f"No frame evidence for {view}; app/window may not have started")
                samples = json.loads(path.read_text())
                early = [s for s in samples if s["elapsed_ms"] < 1000]
                late = [s for s in samples if s["elapsed_ms"] >= 4000]
                cpu = max(s["cpu_ms"] for s in early)
                gap = max(s["gap_ms"] for s in early)
                warm_cpu = max(s["cpu_ms"] for s in late)
                actual = {s["view"] for s in samples}
                expected = view.split(':', 1)[0]
                if not all(v == expected or v.startswith(expected + '(') for v in actual):
                    raise RuntimeError(f"Wrong rendered view: requested {view}, got {actual}")
                print(f"{view} run {run}: first CPU {cpu:.1f} ms, gap {gap:.1f} ms; warm CPU {warm_cpu:.1f} ms; rendered {actual}", flush=True)
                if max(cpu, gap) > args.budget_ms:
                    failures.append(f"{view} run {run}")
    finally:
        subprocess.run(["pkill", "-x", "Galaxy Simulator"], check=False, capture_output=True)
    if failures:
        raise SystemExit(f"First-second budget {args.budget_ms} ms exceeded: {', '.join(failures)}")


if __name__ == "__main__":
    main()
