"""In-memory, offline editor for a constrained subset of Excel .xlsx files.

Neither entry point accepts a path or evaluates workbook expressions. Return a
new ZIP only after reopening it and checking each change and unaffected part.
"""
from __future__ import annotations

import io
import json
import math
import posixpath
import re
import stat
import unicodedata
import xml.etree.ElementTree as ET
import zipfile
import zlib
from copy import deepcopy
from decimal import Decimal, InvalidOperation

from .workflows import WorkflowError

_MIB = 1 << 20
_S = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
_R = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
_REL = "{http://schemas.openxmlformats.org/package/2006/relationships}"
_CT = "{http://schemas.openxmlformats.org/package/2006/content-types}"
_MIME = "application/vnd.openxmlformats-officedocument.spreadsheetml."
_BOOK = "xl/workbook.xml"
_STYLES = "xl/styles.xml"
_STRINGS = "xl/sharedStrings.xml"
_YELLOW = "FFFFEB80"
_ACTIVE = re.compile(
    r"vba|macroenabled|macrosheet|activex|externallink|oleobject|connections|"
    r"querytable|xmldsig|_xmlsignatures|embeddings/|webextension|attachedtemplate", re.I
)
_EXTERNAL_FORMULA = re.compile(
    r"\b(?:WEBSERVICE|HYPERLINK|RTD|DDE|CALL|REGISTER\.ID|EXEC|IMAGE)\s*\("
    r"|\||\[[^\]]+\][^!]*!|://|\\\\", re.I
)


def _require(ok, message="Unsupported or invalid Excel workbook."):
    if not ok:
        raise WorkflowError(message)


def _uint(raw: str, upper: int) -> int:
    _require(isinstance(raw, str) and re.fullmatch(r"[0-9]{1,9}", raw) and int(raw) <= upper)
    return int(raw)


def _point(address: str) -> tuple[int, int]:
    match = isinstance(address, str) and re.fullmatch(r"([A-Z]{1,3})([1-9][0-9]{0,6})", address)
    _require(match, "Use uppercase A1 cell references.")
    x = 0
    for char in match[1]:
        x = x * 26 + ord(char) - 64
    y = int(match[2])
    _require(x <= 16384 and y <= 1048576, "Cell outside the Excel grid.")
    return x, y


def _column(index: int) -> str:
    result = ""
    while index:
        index, rem = divmod(index - 1, 26)
        result = chr(65 + rem) + result
    return result


def _bounds(address: str) -> tuple[int, int, int, int]:
    first, sep, last = address.partition(":")
    x, y = _point(first)
    right, bottom = _point(last) if sep else (x, y)
    _require(x <= right and y <= bottom, "Use ranges in top-left to bottom-right order.")
    return x, y, right, bottom


def _one(parent: ET.Element, name: str) -> ET.Element:
    nodes = parent.findall(_S + name)
    _require(len(nodes) == 1)
    return nodes[0]


class _Part:
    """Retain prefix declarations, including those named only by mc:Ignorable."""

    def __init__(self, raw: bytes, budget: list[int]):
        text = raw.decode("utf-8-sig")
        _require("\0" not in text and "<!DOCTYPE" not in text and "<!ENTITY" not in text,
                 "Workbook XML must be UTF-8 and free of DTDs.")
        declaration = re.match(r"<\?xml\s+[^?]*?encoding=['\"]([^'\"]+)", text)
        _require(not declaration or declaration[1].lower() in ("utf-8", "utf8"))
        self.namespaces = {}
        depth = 0
        parser = ET.XMLParser(target=ET.TreeBuilder(insert_comments=True, insert_pis=True))
        events = ET.iterparse(io.StringIO(text), ("start", "end", "start-ns"), parser=parser)
        for event, item in events:
            if event == "start-ns":
                prefix, uri = item
                _require(len(uri) <= 1024 and len(prefix) <= 128 and
                         self.namespaces.setdefault(prefix, uri) == uri and len(self.namespaces) <= 96)
            elif event == "start":
                depth += 1
                budget[0] -= 1 + len(item.attrib)
                _require(depth <= 48 and budget[0] >= 0, "Workbook structure is too large or deep.")
            else:
                depth -= 1
                if item.tag in (_S + "f", _S + "definedName", _S + "formula", _S + "calculatedColumnFormula"):
                    expression = item.text or ""
                    _require(len(expression) <= 8192 and not _EXTERNAL_FORMULA.search(expression),
                             "Use a workbook without external formulas or linked data.")
        self.root = events.root

    def matches(self, other: _Part) -> bool:
        # Ordered preorder plus the child count at every node determines the
        # whole tree. Compare the reopened document without serializing both
        # trees again. Prefix declarations also matter for mc:Ignorable.
        if self.namespaces != other.namespaces:
            return False
        for a, b in zip(self.root.iter(), other.root.iter(), strict=True):
            if (a.tag != b.tag or len(a) != len(b) or a.attrib != b.attrib or
                    a.text != b.text or a.tail != b.tail):
                return False
        return True

    def encode(self) -> bytes:
        # ElementTree normally creates new prefixes and drops unused declarations.
        # Work on a copy so prefix restoration never changes the verification tree.
        prefixes = {uri: prefix for prefix, uri in self.namespaces.items()}
        prefixes["http://www.w3.org/XML/1998/namespace"] = "xml"

        short_names = {}

        def qualified(name):
            if name in short_names:
                return short_names[name]
            if not isinstance(name, str) or not name.startswith("{"):
                return name
            uri, local = name[1:].split("}", 1)
            prefix = prefixes[uri]
            short_names[name] = f"{prefix}:{local}" if prefix else local
            return short_names[name]

        root = deepcopy(self.root)
        for element in root.iter():
            element.tag = qualified(element.tag)
            if element.attrib and any(key.startswith("{") for key in element.attrib):
                element.attrib = {qualified(key): value for key, value in element.attrib.items()}
        for prefix, uri in self.namespaces.items():
            root.set("xmlns:" + prefix if prefix else "xmlns", uri)
        return ET.tostring(root, encoding="utf-8", xml_declaration=True)


def _archive(data: bytes, limit: int) -> dict[str, bytes]:
    _require(isinstance(data, bytes) and len(data) <= limit and data.startswith(b"PK\x03\x04"),
             "Choose a standard .xlsx workbook up to 2 MiB.")
    files = {}
    seen = set()
    with zipfile.ZipFile(io.BytesIO(data)) as package:
        items = package.infolist()
        _require(len(items) <= 256 and sum(i.file_size for i in items) <= 12 * _MIB,
                 "Workbook expands beyond the local safety limit.")
        for info in items:
            path = info.filename
            _require(info.orig_filename == path and 0 < len(path) <= 240
                     and not re.search(r"[\\:%\x00-\x1f]", path) and not path.startswith("/")
                     and posixpath.normpath(path) == path.rstrip("/") and ".." not in path.split("/")
                     and not stat.S_ISLNK(info.external_attr >> 16) and path.casefold() not in seen
                     and not (info.flag_bits & 1) and info.file_size <= 6 * _MIB
                     and info.compress_type in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED),
                     "Invalid, duplicate, encrypted or oversized workbook part.")
            seen.add(path.casefold())
            _require(not _ACTIVE.search(path) and (info.is_dir() or path.lower().endswith(
                (".xml", ".rels", ".png", ".jpg", ".jpeg", ".gif"))),
                "Use an ordinary workbook without macros, active content or data connections.")
            # Limit the inflater itself if metadata understates the expanded length.
            with package.open(info) as stream:
                content = stream.read(info.file_size + 1)
            _require(len(content) == info.file_size and (not info.is_dir() or not content))
            files[path] = content
    return files


def _links(name, root, files):
    _require(root.tag == _REL + "Relationships" and "/_rels/" in "/" + name)
    base = posixpath.dirname(posixpath.dirname(name))
    result = {}
    for rel in root:
        if not isinstance(rel.tag, str):
            continue
        kind, key, target = (rel.get(attr, "") for attr in ("Type", "Id", "Target"))
        _require(rel.tag == _REL + "Relationship" and kind and key and key not in result
                 and rel.get("TargetMode", "Internal") == "Internal" and target
                 and not _ACTIVE.search(kind) and not re.search(r"[:\\%?#]", target)
                 and not target.startswith("//"), "Remove external links or active connections first.")
        path = posixpath.normpath(posixpath.join(base, target)).removeprefix("/")
        _require(path in files)
        result[key] = (kind, path)
    return result


def _string(item):
    # Avoid phonetic hints or unrelated extensions in rich text.
    return "".join(text.text or "" for text in
                   item.findall(_S + "t") + item.findall(_S + "r/" + _S + "t"))


class _Workbook:
    def __init__(self, data: bytes, limit: int):
        self.files = _archive(data, limit)
        self.xml = {}
        links = {}
        budget = [350_000]
        for path, raw in self.files.items():
            if path.lower().endswith((".xml", ".rels")):
                part = self.xml[path] = _Part(raw, budget)
                if path.lower().endswith(".rels"):
                    links[path] = _links(path, part.root, self.files)
        types = self.xml["[Content_Types].xml"].root
        _require(types.tag == _CT + "Types")
        overrides = {}
        for element in types:
            if not isinstance(element.tag, str):
                continue
            content = element.get("ContentType", "")
            _require(content and not _ACTIVE.search(content), "Workbook contains active content.")
            if element.tag == _CT + "Override":
                path = element.get("PartName", "").removeprefix("/")
                _require(path in self.files and path not in overrides)
                overrides[path] = content
        _require(overrides.get(_BOOK) == _MIME + "sheet.main+xml"
                 and (_R + "/officeDocument", _BOOK) in links["_rels/.rels"].values())
        book = self.xml[_BOOK].root
        rels = links["xl/_rels/workbook.xml.rels"]
        _require(book.tag == _S + "workbook" and book.find(_S + "externalReferences") is None)
        protection = book.find(_S + "workbookProtection")
        _require(protection is None or not protection.attrib, "Choose an unprotected workbook.")
        self.sheets = {}
        names, paths = set(), set()
        for sheet in _one(book, "sheets").findall(_S + "sheet"):
            name = sheet.get("name", "")
            kind, path = rels[sheet.get(f"{{{_R}}}id", "")]
            _require(name and len(name) <= 31 and name.isprintable() and not re.search(r"[\\/:?*\[\]]", name)
                     and name.casefold() not in names and path not in paths
                     and kind == _R + "/worksheet" and overrides.get(path) == _MIME + "worksheet+xml"
                     and self.xml[path].root.tag == _S + "worksheet")
            names.add(name.casefold())
            paths.add(path)
            if sheet.get("state", "visible") == "visible":
                self.sheets[name] = path
        _require(0 < len(self.sheets) <= 12, "Choose a workbook with 1–12 visible worksheets.")
        self.strings = []
        if _STRINGS in self.xml:
            _require((_R + "/sharedStrings", _STRINGS) in rels.values())
            self.strings = [_string(si) for si in self.xml[_STRINGS].root.findall(_S + "si")]
        self.xfs = self.fills = None
        if _STYLES in self.xml:
            _require((_R + "/styles", _STYLES) in rels.values())
            styles = self.xml[_STYLES].root
            _require(styles.tag == _S + "styleSheet")
            self.xfs = _one(styles, "cellXfs")
            self.fills = _one(styles, "fills")
            _require(len(self.xfs) and len(self.fills) and
                     all(x.tag == _S + "xf" for x in self.xfs) and all(f.tag == _S + "fill" for f in self.fills))

    def display(self, cell):
        if cell.find(_S + "f") is not None:
            return "[formula]"
        kind = cell.get("t", "n")
        raw = cell.findtext(_S + "v", "")
        if kind == "s":
            return self.strings[_uint(raw, len(self.strings) - 1)]
        if kind == "inlineStr":
            return _string(_one(cell, "is"))
        if kind == "b":
            _require(raw in ("0", "1"))
            return "TRUE" if raw == "1" else "FALSE"
        _require(kind in ("str", "n", "d", "e"))
        if kind == "n" and raw:
            _require(len(raw) <= 64 and re.fullmatch(r"[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[Ee][+-]?[0-9]+)?", raw)
                     and math.isfinite(float(raw)))
        return raw

    def cells(self, path):
        root = self.xml[path].root
        hidden = bytearray(16385)
        for col in root.iter(_S + "col"):
            if col.get("hidden", "0") not in ("0", "false") or col.get("width") == "0":
                a, b = (_uint(col.get(key), 16384) for key in ("min", "max"))
                _require(1 <= a <= b)
                hidden[a:b+1] = b"\1" * (b - a + 1)
        default_hidden = root.find(_S + "sheetFormatPr")
        _require(default_hidden is None or default_hidden.get("zeroHeight", "0") in ("0", "false"),
                 "Choose a worksheet without hidden default rows.")
        cells = {}
        last_row = 0
        for row in _one(root, "sheetData").findall(_S + "row"):
            number = _uint(row.get("r"), 1048576)
            _require(number > last_row)
            last_row = number
            if row.get("hidden", "0") not in ("0", "false") or row.get("ht") == "0":
                continue
            last_col = 0
            for cell in row.findall(_S + "c"):
                ref = cell.get("r")
                x, y = _point(ref)
                _require(x > last_col and y == number)
                last_col = x
                if not hidden[x]:
                    cells[ref] = cell
        return cells

    def add_highlights(self, indexes):
        _require(self.fills is not None and self.xfs is not None, "Highlighting requires existing workbook styles.")
        _require(len(self.xfs) + len(indexes) <= 64000 and len(self.fills) < 256,
                 "This workbook already has too many styles.")
        fill_id = str(len(self.fills))
        pattern = ET.SubElement(ET.SubElement(self.fills, _S + "fill"), _S + "patternFill", patternType="solid")
        ET.SubElement(pattern, _S + "fgColor", rgb=_YELLOW)
        ET.SubElement(pattern, _S + "bgColor", indexed="64")
        self.fills.set("count", str(len(self.fills)))
        replacements = {}
        for i in sorted(indexes):
            xf = deepcopy(self.xfs[i])
            xf.set("fillId", fill_id)
            xf.set("applyFill", "1")
            replacements[i] = str(len(self.xfs))
            self.xfs.append(xf)
        self.xfs.set("count", str(len(self.xfs)))
        return replacements

    def verified_copy(self, modified):
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED, compresslevel=3) as output:
            for path, content in self.files.items():
                output.writestr(path, self.xml[path].encode() if path in modified else content)
        data = buffer.getvalue()
        _require(len(data) <= 4 * _MIB, "Edited workbook exceeds 4 MiB.")
        copy = _Workbook(data, 4 * _MIB)
        _require(self.files.keys() == copy.files.keys() and self.sheets == copy.sheets)
        for path, original in self.files.items():
            if path in modified:
                # Compare the entire logical XML tree with namespaces resolved,
                # including all untouched rows, formulas and style definitions.
                _require(self.xml[path].matches(copy.xml[path]),
                         "Could not verify worksheet or style data.")
            else:
                _require(original == copy.files[path], "A separate workbook part changed.")
        return data, copy


def _value(value):
    if isinstance(value, str):
        normalized = unicodedata.normalize("NFKC", value).lstrip()
        _require(normalized and len(value) <= 512 and normalized[0] not in "=+-@"
                 and not re.search(r"_x[0-9a-f]{4}_", value, re.I)
                 and all(ch.isprintable() for ch in value),
                 "Use plain, single-line text up to 512 characters. Formulas are disabled.")
        return "inlineStr", value
    _require(type(value) in (float, int) and -1e308 <= value <= 1e308 and
             (value == 0 or abs(value) >= 2.23e-308) and len(Decimal(str(value)).as_tuple().digits) <= 15,
             "Use a finite number with at most 15 significant digits or plain text.")
    return "n", str(value)


def _plan(edits, wb, cells):
    _require(isinstance(edits, list) and 1 <= len(edits) <= 50, "Request 1–50 workbook operations.")
    pending = {}
    scanned = 0
    for edit in edits:
        _require(isinstance(edit, dict) and isinstance(edit.get("cell"), str) and len(edit["cell"]) <= 21,
                 "Each edit needs an A1 cell reference.")
        address = edit["cell"]
        condition = None
        if edit.keys() in ({"cell", "above"}, {"cell", "below"}):
            condition = "above" if "above" in edit else "below"
            bound = edit[condition]
            _require(isinstance(bound, str) and len(bound) <= 32 and
                     re.fullmatch(r"-?[0-9]+(?:\.[0-9]+)?", bound),
                     "Use a plain decimal threshold.")
            threshold = Decimal(bound)
            change = None
        elif edit.keys() == {"cell", "value"}:
            _require(":" not in address, "Set one cell at a time.")
            change = _value(edit["value"])
        else:
            _require(edit.keys() == {"cell", "highlight"} and edit["highlight"] is True,
                     "Only literal values and yellow highlights are supported.")
            change = None
        x, y, right, bottom = _bounds(address)
        scanned += (right-x+1) * (bottom-y+1)
        _require(scanned <= 20_000, "Choose at most 20,000 cells to check.")
        before_count = len(pending)
        for row in range(y, bottom + 1):
            for col in range(x, right + 1):
                ref = _column(col) + str(row)
                if condition:
                    cell = cells.get(ref)
                    _require(cell is not None and cell.get("t", "n") == "n" and len(cell) == 1
                             and cell[0].tag == _S + "v" and cell[0].text,
                             "Choose a complete range of visible, stored numbers without formulas.")
                    number = Decimal(wb.display(cell))
                    if not (number > threshold if condition == "above" else number < threshold):
                        continue
                _require(len(pending) < 500, "Choose at most 500 cells to change.")
                _require(ref not in pending, "Do not edit a cell more than once in one request.")
                pending[ref] = change
        _require(len(pending) > before_count, "No numbers matched the condition.")
    return pending


def _edit(wb, name, edits):
    _require(isinstance(name, str) and name in wb.sheets, "Choose a visible sheet by its exact name.")
    path = wb.sheets[name]
    root = wb.xml[path].root
    _require(root.find(_S + "sheetProtection") is None, "Choose an unprotected sheet.")
    cells = wb.cells(path)
    pending = _plan(edits, wb, cells)
    _require(pending.keys() <= cells.keys(), "Choose existing cells in visible rows and columns.")
    points = [_point(ref) for ref in pending]
    spans = [node.get("ref", "") for node in root.iter(_S + "mergeCell")]
    spans.extend(node.get("ref") for node in root.iter(_S + "f") if node.get("ref"))
    _require(len(spans) <= 2048, "Too many merged or array ranges.")
    for span in spans:
        x, y, right, bottom = _bounds(span)
        _require(not any(x <= a <= right and y <= b <= bottom for a, b in points),
                 "Merged or formula range cells cannot be edited.")
    styles = {}
    old = {}
    for ref, change in pending.items():
        cell = cells[ref]
        _require(all(node.tag in (_S + "v", _S + "is") for node in cell)
                 and len(cell) <= 1 and not {"cm", "vm"}.intersection(cell.attrib),
                 "Formula cells and complex cells cannot be edited.")
        old[ref] = wb.display(cell)
        _require(len(old[ref]) <= 512 and all(c.isprintable() or c in "\n\t\r" for c in old[ref]),
                 "Choose cells with at most 512 printable characters for a complete preview.")
        style = _uint(cell.get("s", "0"), len(wb.xfs) - 1 if wb.xfs is not None else 0)
        if change is None:
            styles[ref] = style
    modified = {path}
    if styles:
        highlights = wb.add_highlights(set(styles.values()))
        modified.add(_STYLES)

    lines = []
    for ref, change in pending.items():
        cell = cells[ref]
        before = (old[ref] if old[ref] and cell.get("t", "n") == "n"
                  else json.dumps(old[ref], ensure_ascii=False))
        if change is None:
            cell.set("s", highlights[styles[ref]])
            lines.append(f"{ref}   {before} → yellow highlight")
            continue
        kind, literal = change
        cell[:] = []
        cell.set("t", kind)
        if kind == "n":
            ET.SubElement(cell, _S + "v").text = literal
            after = literal
        else:
            text = ET.SubElement(ET.SubElement(cell, _S + "is"), _S + "t")
            text.set("{http://www.w3.org/XML/1998/namespace}space", "preserve")
            text.text = literal
            after = json.dumps(literal, ensure_ascii=False)
        lines.append(f"{ref}   {before} → {after}")

    data, verified = wb.verified_copy(modified)
    actual = verified.cells(path)
    for ref, change in pending.items():
        cell = actual[ref]
        if change is None:
            xf = verified.xfs[int(cell.get("s"))]
            fill = verified.fills[int(xf.get("fillId"))]
            pattern = _one(fill, "patternFill")
            _require(_one(pattern, "fgColor").get("rgb") == _YELLOW and pattern.get("patternType") == "solid"
                     and verified.display(cell) == old[ref])
        else:
            _require((cell.get("t"), verified.display(cell)) == change, "Cell readback failed.")
    return data, lines


def _preview(wb):
    sheets = []
    budget = 10240
    for name, path in wb.sheets.items():
        rows = {}
        for ref, cell in wb.cells(path).items():
            if budget <= 0:
                break
            _, y = _point(ref)
            if y not in rows and len(rows) >= 30:
                break
            if len(rows.get(y, ())) >= 16:
                continue
            value = wb.display(cell)
            entry = ref + ": " + (value if len(value) <= 96 else value[:95] + "…")
            budget -= len(entry.encode("utf-8")) + 4
            if budget >= 0:
                rows.setdefault(y, []).append(entry)
        sheets.append({"name": name, "rows": list(rows.values())})
    return {"sheets": sheets}


_INVALID = (InvalidOperation, ValueError, TypeError, OverflowError, LookupError,
            ET.ParseError, zipfile.BadZipFile, zlib.error, OSError, EOFError, RuntimeError)


def inspect_workbook(data: bytes) -> dict:
    """Return a bounded preview of existing visible cells with explicit addresses."""
    try:
        return _preview(_Workbook(data, 2 * _MIB))
    except WorkflowError:
        raise
    except _INVALID:
        raise WorkflowError("Unable to read this .xlsx workbook.") from None


def edit_workbook(data: bytes, sheet: str, edits: list[dict]) -> tuple[bytes, list[str]]:
    """Produce a verified new workbook and an exact per-cell change list."""
    try:
        return _edit(_Workbook(data, 2 * _MIB), sheet, edits)
    except WorkflowError:
        raise
    except _INVALID:
        raise WorkflowError("Unable to verify this .xlsx workbook.") from None
