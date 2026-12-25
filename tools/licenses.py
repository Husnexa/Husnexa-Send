"""Collects the licences of the libraries inside our engine for the licence page.   py -3.11 tools/licenses.py"""
import collections, json, os, pathlib, re, shutil, subprocess

root = pathlib.Path(__file__).resolve().parent.parent
cargo = shutil.which("cargo", path=str(pathlib.Path.home() / ".cargo/bin") + os.pathsep + os.environ["PATH"])
names = set()
for target in ("x86_64-pc-windows-msvc", "aarch64-linux-android"):
    tree = subprocess.run([cargo, "tree", "-p", "husnexa_engine", "-e", "normal", "--prefix", "none", "--format", "{p}",
                           "--target", target], cwd=root, capture_output=True, text=True, check=True).stdout
    names |= {tuple(line.split()[:2]) for line in tree.splitlines() if line}
packages = json.loads(subprocess.run([cargo, "metadata", "--format-version", "1"], cwd=root, capture_output=True,
                                     check=True).stdout)["packages"]
texts, missing = collections.defaultdict(list), []
for p in packages:
    if (p["name"], "v" + p["version"]) not in names or p["name"] == "husnexa_engine":
        continue
    folder = pathlib.Path(p["manifest_path"]).parent
    files = [f for f in folder.iterdir() if f.is_file() and f.name.upper().startswith(("LICENSE", "LICENCE", "COPYING", "NOTICE"))]
    # One licence is enough where the author lets us choose. MIT is the shortest.
    mit = [f for f in files if "MIT" in f.name.upper()]
    if "OR" in (p["license"] or "").replace("/", " OR ") and mit:
        files = mit
    text = "\n\n".join(f.read_text(encoding="utf-8", errors="replace").strip() for f in sorted(files))
    if not text:
        missing.append(p["name"])
        text = f"License: {p['license']}\nAuthors: {', '.join(a.split(' <')[0] for a in p['authors']) or 'see the project'}\n{p['repository'] or ''}"
    # Names stay, private addresses do not belong here.
    text = re.sub(r" *[<(]?[\w.+-]+@[\w-]+\.[\w.]+[>)]?", "", text)
    texts[text].append(p["name"])
out = [{"packages": sorted(set(n)), "text": t} for t, n in sorted(texts.items(), key=lambda x: x[1])]
(root / "husnexa/assets/licenses.json").write_text(json.dumps(out, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
print(sum(len(o["packages"]) for o in out), "libraries,", len(missing), "without a text of their own:", *missing)
