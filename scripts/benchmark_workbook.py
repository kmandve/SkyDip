"""Measure verified previews in memory, with an independent OOXML readback."""
import io
import json
from pathlib import Path
import statistics
import sys
import time
import zipfile
from xml.etree import ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
if __name__ == "__main__":
    sys.path.insert(0, str(ROOT / "src"))
from skydive_agent.skydip.sheets import edit_workbook

NS = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
SHEET = "xl/worksheets/sheet1.xml"


def fixture():
    rows = []
    for r in range(1, 1001):
        cells = "".join(f'<c r="{column}{r}" t="n"><v>{r * n}</v></c>'
                        for n, column in enumerate("ABCDEFGHI", 1))
        cells += f'<c r="J{r}"><f>SUM(A{r}:I{r})</f><v>{45 * r}</v></c>'
        rows.append(f'<row r="{r}">{cells}</row>')
    sheet = (f'<worksheet xmlns="{NS[1:-1]}"><sheetData>' +
             "".join(rows) + "</sheetData></worksheet>").encode()
    buf = io.BytesIO()
    with zipfile.ZipFile(ROOT / "examples/skydip/Sales.xlsx") as source, \
         zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as out:
        for name in source.namelist():
            out.writestr(name, sheet if name == SHEET else source.read(name))
    return buf.getvalue()


def check(data, changes):
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        root = ET.fromstring(archive.read(SHEET))
        styles = ET.fromstring(archive.read("xl/styles.xml"))
    xfs, fills = styles.find(NS + "cellXfs"), styles.find(NS + "fills")
    selected = set()
    formulas = []
    for cell in root.iter(NS + "c"):
        if cell.find(NS + "f") is not None:
            formulas.append((cell.get("r"), cell.findtext(NS + "f"), cell.findtext(NS + "v")))
        xf = xfs[int(cell.get("s", 0))]
        fill = fills[int(xf.get("fillId"))]
        yellow = fill.find(f"{NS}patternFill/{NS}fgColor")
        if yellow is not None and yellow.get("rgb") == "FFFFEB80":
            selected.add(cell.get("r"))
    if len(changes) != 500 or selected != {f"B{r}" for r in range(251, 751)} or \
            formulas != [(f"J{r}", f"SUM(A{r}:I{r})", str(45 * r)) for r in range(1, 1001)]:
        raise ValueError("Unexpected highlight range, change count or formula")


def run():
    book = fixture()
    times = []
    for trial in range(32):
        start = time.perf_counter_ns()
        output, changes = edit_workbook(book, "Sales", [{"cell": "B251:B750", "highlight": True}])
        elapsed = (time.perf_counter_ns() - start) / 1_000_000
        check(output, changes)
        if trial >= 2:
            times.append(elapsed)
    return {"verified_previews": len(times), "median_ms": round(statistics.median(times), 2),
            "p95_ms": round(sorted(times)[28], 2)}


if __name__ == "__main__":
    print(json.dumps(run()))
