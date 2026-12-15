"""Build the portable classroom reader with Python and markdown-it-py."""
import argparse
import base64
import csv
from html import escape
from pathlib import Path
import re

from markdown_it import MarkdownIt

ROOT = Path(__file__).resolve().parent
MD = MarkdownIt("commonmark", {"html": False}).enable("table")
TYPES = {".svg": "image/svg+xml", ".png": "image/png", ".jpg": "image/jpeg"}


def embed(match):
    path = (ROOT / match[1]).resolve()
    path.relative_to(ROOT)
    data = base64.b64encode(path.read_bytes()).decode("ascii")
    return f'src="data:{TYPES[path.suffix]};base64,{data}"'


def ip_browser():
    with (ROOT / "vivado/ip-index.csv").open(encoding="utf-8") as file:
        cells = list(csv.DictReader(file))
    items = []
    for cell in cells:
        diagram = escape(cell["diagram"])
        name = escape(cell["instance"])
        block = escape(cell["vlnv"].removeprefix("xilinx.com:ip:"))
        values = escape(cell["settings"]).split()
        items.append(f"<details><summary>{diagram} / <b>{name}</b> · {block}</summary>"
                     + "".join(f"<code>{v}</code> " for v in values) + "</details>")
    return ('<div class="index"><h3>IP settings</h3><label>Filter the '
            f'{len(items)} instances <input id="filter" type="search" placeholder="Try FIFO or writer"></label>'
            '<span id="count" aria-live="polite"></span>' + "".join(items) + "</div>")


def render():
    source = (ROOT / "GUIDE.md").read_text(encoding="utf-8")
    intro, *parts = source.split("\n## ")
    nav = []
    body = []
    for num, part in enumerate(parts, 1):
        title, content = part.split("\n", 1)
        nav.append(f'<a href="#ch{num}">{escape(title)}</a>')
        section = f'<section id="ch{num}"><h2>{escape(title)}</h2>' + MD.render(content)
        if "vivado/ip-index.csv" in content:
            section += ip_browser()
        if "replay/packet-viewer.html" in content:
            viewer = (ROOT / "replay/packet-viewer.html").read_text(encoding="utf-8")
            section += ('<iframe title="Interactive packet viewer" sandbox="allow-scripts" '
                        f'srcdoc="{escape(viewer)}"></iframe>')
        section += (f'<label class="done"><input type="checkbox" name="complete{num}">'
                    ' I finished this exercise</label></section>')
        body.append(section)
    doc = (HEAD + '<aside><nav><strong>Classroom guide</strong>' + "".join(nav) +
           '<p id="progress" aria-live="polite"></p><button onclick="print()">Print guide</button>'
           '</nav></aside><main><header><small>FPGA LAB &nbsp; / &nbsp; I420</small>' +
           MD.render(intro) + '</header>' + "".join(body) + END)
    return re.sub(r'src="([^"]+)"', embed, doc)


HEAD = """<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Seven cameras on two FPGAs · I420 classroom guide</title>
<style>
*{box-sizing:border-box}
html{background:#f4f6f6;color:#152e3b;font:17px/1.6 system-ui,sans-serif}
body{margin:auto;max-width:1400px;display:grid;grid-template-columns:17rem minmax(0,1fr)}
main{min-width:0;background:white}
aside{background:#0d2536;color:#deefef}
nav{position:sticky;top:0;padding:1.5rem 1.25rem;max-height:100vh;overflow:auto}
nav strong,small{display:block;letter-spacing:.13em;text-transform:uppercase;font-size:.78em}
nav strong{color:#7ee4c8;margin:0 0 1.2rem .4rem}
nav a{display:block;color:inherit;text-decoration:none;font-size:.89rem;padding:.48rem;border-radius:6px}
nav a:hover,nav a.current{background:#215164;color:white}
nav p{font-size:.88rem}
header,section{padding:clamp(1.3rem,4vw,3.8rem)}
header{background:#e0f3ee;padding-bottom:1.7rem}
header small{color:#126252;font-weight:750}
h1,h2,h3{line-height:1.12;letter-spacing:-.035em}
h1{font-size:clamp(2.2rem,4.5vw,4.4rem);margin:.65rem 0 1rem}
h2{font-size:clamp(1.6rem,3vw,2.55rem);margin-top:0}
section{border-bottom:1px solid #cddad9}
a{color:#066056;text-underline-offset:3px}
p,li,td{overflow-wrap:anywhere}
li{padding:.25em}
code{font:.89em/1.55 monospace;background:#edf3f5;padding:.13em .3em;border-radius:4px}
pre{background:#0d2536;color:#b6f2dd;overflow:auto;padding:1rem;border-radius:9px}
pre code{background:none;padding:0}
img{max-width:100%;height:auto;display:block;margin:1.4rem auto;cursor:zoom-in}
img:focus-visible{outline:3px solid teal}
table{width:100%;border-collapse:collapse;font-size:.91rem}
td,th{border-bottom:1px solid #d8e0e2;text-align:left;padding:.48em}
td img{margin:0}
th{color:#0c534c;background:#eff6f3}
button,input{font:inherit;padding:.3em .65em;border-radius:5px;border:1px solid #a9c5c4;background:white}
button,.done,summary{cursor:pointer}
.done{display:block;width:fit-content;color:#0c534c;background:#e0f3ee;padding:.65em 1em;font-weight:600;border-radius:6px}
input[type=checkbox]{width:1.1em;height:1.1em;accent-color:#18695c}
.index,iframe{margin:1.5rem 0;border:1px solid #a9c5c4;border-radius:10px}
iframe{width:100%;height:65rem;display:block}
.index{padding:1.15rem}
.index h3{margin:0 0 .8rem}
.index label{display:block}
input[type=search]{max-width:100%;margin-bottom:.65rem}
#count{font-size:.85em}
details{font-size:.9rem;padding:.45em 0;overflow-wrap:anywhere;border-top:1px solid #d8e0e2}
details code{display:inline-block;margin:.2em}
dialog{width:96vw;max-height:95vh;border:none;border-radius:12px}
dialog img{cursor:zoom-out;max-height:80vh;margin:0}
dialog::backdrop{background:#06171ecf}
@media(max-width:880px){body{display:block}nav{position:static;padding:1rem}nav a{display:inline-block}
nav p{display:inline;margin-right:1em}table{font-size:.82rem}td,th{padding:.25em}iframe{height:80rem}}
@media print{body{display:block}aside,.index,.done,iframe,dialog{display:none}
header,section{padding:0}section{break-before:page}pre{white-space:pre-wrap;color:black}
img,table{break-inside:avoid;max-height:45vh}}
</style>
<body>
"""

END = """</main>
<dialog><form method="dialog"><button>Close</button></form><img alt=""></dialog>
<script>
const boxes = [...document.querySelectorAll('.done input')];
function progress() {
  const total = boxes.filter(box => box.checked).length;
  document.querySelector('#progress').textContent = total + ' of ' + boxes.length + ' complete';
}
boxes.forEach(box => box.addEventListener('change',progress));
progress();
const cells = [...document.querySelectorAll('details')];
const filter = document.querySelector('#filter');
filter.addEventListener('input', () => {
  const query = filter.value.toLowerCase().trim();
  cells.forEach(d => d.hidden = !d.textContent.toLowerCase().includes(query));
  document.querySelector('#count').textContent = cells.filter(d => !d.hidden).length + ' matches';
});
const zoom = document.querySelector('dialog');
document.querySelectorAll('main img').forEach(img => {
  img.tabIndex = 0;
  img.setAttribute('role','button');
  img.onclick = () => {
    const target = zoom.querySelector('img');
    target.src = img.src;
    target.alt = img.alt;
    zoom.showModal();
  };
  img.onkeydown = e => {
    if(e.key === 'Enter' || e.key === ' ') {e.preventDefault(); img.click()}
  };
});
zoom.querySelector('img').onclick = () => zoom.close();
const links = [...document.querySelectorAll('nav a')];
function highlight() {
  const here = links.filter(a => document.querySelector(a.hash).getBoundingClientRect().top <= 100).pop();
  links.forEach(a => a.classList.toggle('current',a === here));
}
document.addEventListener('scroll',highlight,{passive:true});
highlight();
</script>
</body></html>
"""


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    output = ROOT / "guide.html"
    html = render()
    if args.check:
        if html != output.read_text(encoding="utf-8"):
            raise SystemExit("Run python3 render_guide.py to refresh guide.html")
        print("GUIDE_PASS")
    else:
        output.write_text(html, encoding="utf-8")
