"""Regenerate the pulse-only subset from an unmodified rtl_433 checkout."""
import re, shutil, subprocess, sys
from pathlib import Path

pin = "aff30156f48c5216af516bf19109d8c1672408fc"
src = Path(sys.argv[1])
assert subprocess.check_output(["git", "-C", src, "rev-parse", "HEAD"], text=True).strip() == pin
vendor = Path(__file__).resolve().parent / "rtl433"
if vendor.exists():
    shutil.rmtree(vendor)
vendor.mkdir()
for name in ["AUTHORS", "COPYING"]:
    shutil.copy(src / name, vendor)
shutil.copytree(src / "include", vendor / "include")
for name in "abuf bit_util bitbuffer data decoder_util logger pulse_slicer compat_time".split():
    shutil.copy(src / "src" / (name + ".c"), vendor)
devices = {}
for file in sorted((src / "src/devices").glob("*.c")):
    # No process-wide message caches, external keys, CLI or IQ-only decoders.
    if file.stem in {"secplus_v1", "secplus_v2", "ikea_sparsnas", "flex"}:
        continue
    for name, body in re.findall(r"^r_device const (\w+)\s*=\s*\{(.*?)^\};", file.read_text(), re.M | re.S):
        if re.search(r"\.disabled\s*=\s*[123]|\.create_fn", body):
            continue
        if re.search(r"\.modulation\s*=\s*(OOK|FSK)_PULSE_", body):
            devices[name] = file
registry = (src / "include/rtl_433_devices.h").read_text()
lines = []
for number, name in enumerate(re.findall(r"^    DECL\((\w+)\)", registry, re.M), 1):
    if name in devices:
        shutil.copy(devices[name], vendor)
        lines.append(f"    {{ &{name}, {number} }},\n")
(vendor / "registry.inc").write_text("".join(lines))
print(len(lines), "pulse decoders")

# Keep only headers referenced by this subset, including transitive includes.
include = vendor / "include"
pending = list(vendor.glob("*.c")) + [vendor.parent / "decoder_bridge.c"]
needed = set()
while pending:
    for header in re.findall(r'^\s*#\s*include\s*[<"]([^">]+)', pending.pop().read_text(), re.M):
        path = include / header
        if path.is_file() and path not in needed:
            needed.add(path)
            pending.append(path)
for header in include.glob("*"):
    if header not in needed:
        header.unlink()
