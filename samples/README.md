# Samples

Original code, MIT licensed ([LICENSE-CODE](../LICENSE-CODE)). Tested on macOS with Swift 6 and Python 3.12.

- `fx/Lighting.metal` was written against the Metal Shading Language but **not compile-checked** in the environment that produced this repo (the Metal toolchain component was not installed). Run `xcrun -sdk macosx metal -c Lighting.metal -o /tmp/L.air` and open an issue if it fails.
- `image-jobs/run_jobs.py` has a dry-run mode. For real calls adapt `call_api()` to your provider.
- `asc/asc_client.py` needs your own App Store Connect API key in environment variables. `--selftest` uses a throwaway key.
