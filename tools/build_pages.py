#!/usr/bin/env python3
"""Build the GitHub Pages site: every example compiled for the web
(WebGPU via SDL_GPU) plus an index.html grouping them by category.

Usage:
    python3 tools/build_pages.py [output-dir] [--jobs N] [--only NAME ...]

Default output is build/pages/. Each example lands in
<output>/<category>/<name>.html (+ .js/.wasm and a .data preload
when it uses resources). Only the resource files an example
actually references are preloaded (parsed from its source, with
glsl%i expanded to the 100/330 variants and .fnt page images
followed), so every example fits in the 1 GB GitHub Pages limit
instead of duplicating whole category resources/ folders.

Examples that cannot work on the web are listed in EXCLUDED with
the reason; they still appear in the index, marked as not
available on web, so the index always lists every example.
A build failure of a non-excluded example fails the whole site
build: a silently missing example is worse than a red workflow.
"""
import argparse
import concurrent.futures
import html
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import queue
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EXAMPLES = ROOT / "examples"

# name -> why it is not built for the web. Keep this list short and
# honest: everything else must build.
EXCLUDED = {
    "core_loading_thread":
        "spawns a real OS thread; web builds are single-threaded "
        "(no SharedArrayBuffer on GitHub Pages)",
    "rlgl_compute_shader":
        "GLSL compute shader from file; web compute needs WGSL",
    "gpu_particles_showcase":
        "compute simulation in embedded SPIR-V, which WebGPU "
        "cannot run",
}

CATEGORY_TITLES = {
    "intro": "Intro",
    "core": "Core",
    "shapes": "Shapes",
    "textures": "Textures",
    "text": "Text",
    "models": "Models",
    "shaders": "Shaders",
    "audio": "Audio",
    "others": "Others",
    "lights": "Lights",
    "aseprite": "Aseprite",
    "tilemap": "Tilemap",
    "mobile": "Mobile",
}
CATEGORY_ORDER = list(CATEGORY_TITLES)


def discover():
    """[(category, name, source_path)] for every example, sorted."""
    found = []
    for src in sorted(EXAMPLES.glob("*.nim")) + \
            sorted(EXAMPLES.glob("*/*.nim")):
        if src.name == "config.nims":
            continue
        if src.name.endswith("_data.nim") and \
                src.name != "textures_raw_data.nim":
            continue
        cat = "intro" if src.parent == EXAMPLES else src.parent.name
        found.append((cat, src.stem, src))
    found.sort(key=lambda e: (CATEGORY_ORDER.index(e[0])
                              if e[0] in CATEGORY_ORDER else 99,
                              e[1]))
    return found


def referenced_resources(src):
    """Resource paths (relative to resources/) an example loads.

    Parses string literals starting with resources/ (or
    ../<cat>/resources/ for cross-category assets), expands the
    glsl%i / distortion%i pattern to both shipped variants, and
    follows .fnt files to their page image. Returns
    [(disk_path, preload_relpath)].
    """
    refs = set()
    skip_next = False
    for line in src.read_text(errors="replace").splitlines():
        if skip_next:
            skip_next = False
            continue
        if "staticRead" in line:
            # compile-time asset, already in the wasm; the path
            # may be on the next line
            skip_next = line.rstrip().endswith("(")
            continue
        for m in re.finditer(
                r'"((?:\.\./[\w-]+/)?resources/[^"]+)"', line):
            refs.add(m.group(1))
    out = {}
    for ref in sorted(refs):
        variants = [ref]
        if "%i" in ref:
            variants = [ref.replace("%i", "330")]  # GLSL_VERSION on web
        for v in variants:
            if v.startswith("../"):
                # ../aseprite/resources/medieval.json from tilemap:
                # virtual FS root mirrors it as aseprite/resources/...
                # so ../ resolves the same from the working dir.
                disk = (src.parent / v).resolve()
                rel = v[3:]
            else:
                disk = src.parent / v
                rel = v
            if disk.is_file():
                out[rel] = disk
                if disk.suffix == ".fnt":
                    for page in re.findall(
                            r'file="([^"]+)"',
                            disk.read_text(errors="replace")):
                        pdisk = disk.parent / page
                        prel = str(Path(rel).parent / page)
                        if pdisk.is_file():
                            out[prel] = pdisk
            elif "%i" not in ref:
                # glsl%i variants: only the version the example
                # actually selects needs to exist (some shaders
                # ship 330 only).
                print(f"  warning: {src.name}: referenced {v} "
                      f"not on disk (resources fetched?)",
                      file=sys.stderr)
    return sorted(out.items())


def build_one(job):
    cat, name, src, outdir = job
    start = time.time()
    env = dict(os.environ)
    # emcc.py imports its own `tools` package; keep this repo's
    # tools/ and any caller PYTHONPATH from shadowing it.
    env["PYTHONSAFEPATH"] = "1"
    env.pop("PYTHONPATH", None)
    env["RAYNDL_WEB_SIZE_OPT"] = "1"
    tmp = None
    refs = referenced_resources(src)
    if refs:
        tmp = Path(tempfile.mkdtemp(prefix=f"rayndl-res-{name}-"))
        for rel, disk in refs:
            dest = tmp / rel
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(disk, dest)
        env["RAYNDL_WEB_RESOURCES_DIR"] = str(tmp)
        env["RAYNDL_WEB_RESOURCES_DST"] = "."
    else:
        env["RAYNDL_WEB_PRELOAD"] = "0"
    # One nimcache per worker slot: library modules compile once
    # per slot and later examples on that slot reuse them, with no
    # cache races between parallel builds.
    slot = _slot()
    env["RAYNDL_WEB_NIMCACHE"] = str(outdir.parent / f"nimcache-{slot}")
    try:
        proc = subprocess.run(
            ["bash", str(ROOT / "tools/build_web.sh"),
             str(src.relative_to(ROOT)), str(outdir)],
            cwd=ROOT, env=env, capture_output=True, text=True)
        ok = proc.returncode == 0 and (outdir / f"{name}.html").is_file()
        return cat, name, ok, time.time() - start, \
            "" if ok else (proc.stdout + proc.stderr)[-4000:]
    finally:
        if tmp:
            shutil.rmtree(tmp, ignore_errors=True)


_slots = queue.Queue()
_local = threading.local()


def _slot():
    if not hasattr(_local, "slot"):
        _local.slot = _slots.get()
    return _local.slot


def write_index(out, examples, built, failed):
    by_cat = {}
    for cat, name, _ in examples:
        by_cat.setdefault(cat, []).append(name)
    total = len(examples)
    sections = []
    for cat in CATEGORY_ORDER:
        if cat not in by_cat:
            continue
        items = []
        for name in by_cat[cat]:
            if name in EXCLUDED:
                items.append(
                    f'<li class="excluded" data-name="{name}">'
                    f'<span>{name}</span>'
                    f'<small>not on web: '
                    f'{html.escape(EXCLUDED[name])}</small></li>')
            elif (cat, name) in built:
                items.append(
                    f'<li data-name="{name}">'
                    f'<a href="{cat}/{name}.html">{name}</a></li>')
            else:
                items.append(
                    f'<li class="excluded" data-name="{name}">'
                    f'<span>{name}</span>'
                    f'<small>build failed</small></li>')
        sections.append(
            f'<section><h2>{CATEGORY_TITLES[cat]} '
            f'<small>({len(by_cat[cat])})</small></h2>'
            f'<ul>{"".join(items)}</ul></section>')
    page = f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>rayndl examples (WebGPU)</title>
<style>
body{{font-family:system-ui,sans-serif;margin:2rem auto;max-width:60rem;
padding:0 1rem;line-height:1.45}}
input{{width:100%;padding:.5rem;font-size:1rem;box-sizing:border-box}}
ul{{list-style:none;padding:0;display:grid;
grid-template-columns:repeat(auto-fill,minmax(16rem,1fr));gap:.25rem}}
li a{{display:block;padding:.35rem .5rem;border-radius:.35rem;
text-decoration:none}}
li a:hover{{background:#8883}}
li.excluded{{padding:.35rem .5rem;opacity:.55}}
li.excluded small{{display:block}}
.warn{{border:1px solid #c90;padding:.75rem 1rem;border-radius:.5rem}}
</style>
</head>
<body>
<h1>rayndl examples</h1>
<p>All {total} examples of
<a href="https://github.com/vaguinerg/rayndl">rayndl</a>, compiled
for the web: Nim to WebAssembly, rendering through
<strong>WebGPU via SDL_GPU</strong> (never WebGL).</p>
<p class="warn"><strong>WebGPU required.</strong> Use a current
Chrome or Edge (Firefox/Safari support is rolling out). If an
example shows a black canvas, check the browser console for the
<code>SDL_GPU driver: webgpu</code> startup log. Audio starts
after the first click/keypress, per browser policy.</p>
<input id="q" type="search" placeholder="Filter examples..."
aria-label="Filter examples">
{"".join(sections)}
<p><small>Example resources are from the raylib 5.5 release;
see <a href="LICENSES/raylib-LICENSE.txt">raylib license</a> and
<a href="LICENSES/OFL-1.1.txt">embedded font license</a>.</small></p>
<script>
const q=document.getElementById('q');
q.addEventListener('input',()=>{{
  const needle=q.value.toLowerCase();
  document.querySelectorAll('li[data-name]').forEach(li=>{{
    li.style.display=li.dataset.name.includes(needle)?'':'none';
  }});
  document.querySelectorAll('section').forEach(s=>{{
    const any=[...s.querySelectorAll('li')]
      .some(li=>li.style.display!=='none');
    s.style.display=any?'':'none';
  }});
}});
</script>
</body>
</html>
"""
    (out / "index.html").write_text(page)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("output", nargs="?", default="build/pages")
    ap.add_argument("--jobs", type=int,
                    default=min(4, os.cpu_count() or 1))
    ap.add_argument("--only", nargs="*", default=None,
                    help="build only these example names (index "
                         "still lists all)")
    args = ap.parse_args()
    out = (ROOT / args.output).resolve() \
        if not Path(args.output).is_absolute() else Path(args.output)
    out.mkdir(parents=True, exist_ok=True)

    examples = discover()
    todo = [(c, n, s) for c, n, s in examples
            if n not in EXCLUDED
            and (args.only is None or n in args.only)]
    excluded = sum(1 for _, n, _ in examples if n in EXCLUDED)
    print(f"{len(examples)} examples, {excluded} excluded, "
          f"building {len(todo)} with {args.jobs} workers")

    for i in range(args.jobs):
        _slots.put(i)
    built, failed = set(), []
    start = time.time()

    def record(result):
        cat, name, ok, secs, log = result
        print(f"{'OK  ' if ok else 'FAIL'} {cat}/{name} "
              f"({secs:.0f}s)", flush=True)
        if ok:
            built.add((cat, name))
        else:
            failed.append((cat, name, log))

    # Warm up serially: the first build installs emsdk + SDL into
    # the shared cache. Parallel workers racing that install see a
    # half-extracted emcc and die with ImportError in emscripten's
    # tools package (build_web.sh also flocks the setup).
    total_todo = len(todo)
    if todo:
        cat, name, src = todo[0]
        record(build_one((cat, name, src, out / cat)))
        todo = todo[1:]
    with concurrent.futures.ThreadPoolExecutor(
            max_workers=args.jobs) as pool:
        futures = [pool.submit(build_one, (cat, name, src, out / cat))
                   for cat, name, src in todo]
        for fut in concurrent.futures.as_completed(futures):
            record(fut.result())
    # nimcaches are build state, not site content
    for cache in out.glob("nimcache-*"):
        shutil.rmtree(cache, ignore_errors=True)

    lic = out / "LICENSES"
    lic.mkdir(exist_ok=True)
    raylib_lic = EXAMPLES / "raylib-LICENSE.txt"
    if raylib_lic.is_file():
        shutil.copyfile(raylib_lic, lic / "raylib-LICENSE.txt")
    ofl = ROOT / "LICENSES/OFL-1.1.txt"
    if ofl.is_file():
        shutil.copyfile(ofl, lic / "OFL-1.1.txt")

    write_index(out, examples, built, failed)
    size = sum(p.stat().st_size for p in out.rglob("*") if p.is_file())
    print(f"built {len(built)}/{total_todo} in "
          f"{time.time() - start:.0f}s; site {size / 1e6:.0f} MB "
          f"in {out}")
    if failed:
        for cat, name, log in failed:
            print(f"\n===== FAIL {cat}/{name} =====\n{log}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
