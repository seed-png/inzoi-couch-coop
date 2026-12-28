"""Builds the zip for the Releases page: python tools/release.py

Takes the mod folder as it is, switches the step-by-step log off and leaves everything else alone.
The version comes from mod_manifest.json. The zip lands in dist/."""
import json, re, zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
NAME = "CouchProbe_C0C0C001"
MOD = ROOT / "mod" / NAME

manifest = json.loads((MOD / "mod_manifest.json").read_text(encoding="utf-8"))
listed = {p.lstrip("/") for p in manifest["NonAssets"]}
present = {p.relative_to(MOD).as_posix() for p in MOD.rglob("*") if p.is_file()} - {"mod_manifest.json", NAME + ".uplugin"}
if listed != present:
    raise SystemExit(f"mod_manifest.json does not match the folder.\nonly listed: {sorted(listed - present)}\nonly there: {sorted(present - listed)}")

(ROOT / "dist").mkdir(exist_ok=True)
out = ROOT / "dist" / f"inzoi-couch-coop-{manifest['Version']}.zip"
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for p in sorted(MOD.rglob("*")):
        if not p.is_file():
            continue
        data = p.read_bytes()
        if p.name == "Game.lua":
            data, n = re.subn(rb"log = true,", b"log = false,", data)
            if n != 1:
                raise SystemExit("Game.lua: the log switch was not found")
        z.writestr(f"{NAME}/{p.relative_to(MOD).as_posix()}", data)
    for extra in ("README.md", "LICENSE"):
        z.write(ROOT / extra, f"{NAME}/{extra}" if extra == "LICENSE" else extra)
print(out, out.stat().st_size, "bytes")
