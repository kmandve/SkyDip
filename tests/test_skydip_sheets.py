"""Build actual OOXML packages in memory without Office or third-party codecs."""
import io
import zipfile
from xml.etree import ElementTree as ET

import pytest

from skydive_agent.skydip.sheets import edit_workbook, inspect_workbook
from skydive_agent.skydip.workflows import WorkflowError

NS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
R = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
RELS = "http://schemas.openxmlformats.org/package/2006/relationships"
S = "{" + NS + "}"
SHEET = "xl/worksheets/sheet1.xml"
STYLES = "xl/styles.xml"


def _pack(files):
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for name, text in files.items():
            z.writestr(name, text)
    return out.getvalue()


def _unpack(data):
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        return {name: z.read(name) for name in z.namelist()}


def workbook():
    mime = "application/vnd.openxmlformats-officedocument.spreadsheetml."
    return _pack({
        "[Content_Types].xml": f"""<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/xl/workbook.xml" ContentType="{mime}sheet.main+xml"/>
          <Override PartName="/xl/worksheets/sheet1.xml" ContentType="{mime}worksheet+xml"/>
          <Override PartName="/xl/worksheets/sheet2.xml" ContentType="{mime}worksheet+xml"/>
          <Override PartName="/xl/sharedStrings.xml" ContentType="{mime}sharedStrings+xml"/>
          <Override PartName="/xl/styles.xml" ContentType="{mime}styles+xml"/>
        </Types>""",
        "_rels/.rels": f"""<Relationships xmlns="{RELS}">
          <Relationship Id="rId1" Type="{R}/officeDocument" Target="xl/workbook.xml"/>
        </Relationships>""",
        "xl/workbook.xml": f"""<workbook xmlns="{NS}" xmlns:r="{R}">
          <sheets><sheet name="Sales" sheetId="1" r:id="rId1"/>
          <sheet name="Archive" state="hidden" sheetId="2" r:id="rId2"/></sheets>
          <calcPr calcId="124519" fullCalcOnLoad="1"/>
        </workbook>""",
        "xl/_rels/workbook.xml.rels": f"""<Relationships xmlns="{RELS}">
          <Relationship Id="rId2" Type="{R}/worksheet" Target="/xl/worksheets/sheet2.xml"/>
          <Relationship Id="rId1" Type="{R}/worksheet" Target="worksheets/sheet1.xml"/>
          <Relationship Id="rId3" Type="{R}/styles" Target="styles.xml"/>
          <Relationship Id="rId4" Type="{R}/sharedStrings" Target="sharedStrings.xml"/>
        </Relationships>""",
        STYLES: f"""<styleSheet xmlns="{NS}">
          <fonts count="2"><font/><font><b/></font></fonts>
          <fills count="2"><fill><patternFill patternType="none"/></fill>
            <fill><patternFill patternType="gray125"/></fill></fills>
          <borders count="1"><border/></borders>
          <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
          <cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/>
            <xf fontId="1" numFmtId="4" fillId="0" borderId="0" xfId="0"><alignment horizontal="right"/></xf>
          </cellXfs>
          <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
        </styleSheet>""",
        "xl/sharedStrings.xml": f"""<sst xmlns="{NS}" count="2" uniqueCount="1">
           <si><r><t>Part</t></r><r><t xml:space="preserve"> A</t></r></si>
        </sst>""",
        SHEET: f"""<worksheet xmlns="{NS}" xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006"
          xmlns:x14ac="http://schemas.microsoft.com/office/spreadsheetml/2009/9/ac" mc:Ignorable="x14ac">
          <cols><col min="5" max="5" hidden="1"/></cols>
          <sheetData>
            <row r="1"><c r="A1" t="inlineStr"><is><t>Product</t></is></c><c r="B1" t="inlineStr"><is><t>Amount</t></is></c></row>
            <row r="2"><c r="A2" t="s"><v>0</v></c><c r="B2" s="1"><v>10.5</v></c>
              <c r="C2"><f>SUM(B2:B3)</f><v>30.5</v></c><c r="D2" t="b"><v>1</v></c><c r="E2"><v>9999</v></c></row>
            <row r="3"><c r="A3" t="s"><v>0</v></c><c r="B3" s="1"><v>20</v></c><c r="C3"/></row>
            <row r="4" hidden="1"><c r="A4" t="inlineStr"><is><t>Hidden</t></is></c></row>
          </sheetData>
        </worksheet>""",
        "xl/worksheets/sheet2.xml": f"""<worksheet xmlns="{NS}"><sheetData>
          <row r="1"><c r="A1" t="inlineStr"><is><t>Private</t></is></c></row>
        </sheetData></worksheet>""",
    })


def test_inspect_address_labels_visibility_and_formula_redaction():
    assert inspect_workbook(workbook()) == {"sheets": [{"name": "Sales", "rows": [
        ["A1: Product", "B1: Amount"],
        ["A2: Part A", "B2: 10.5", "C2: [formula]", "D2: TRUE"],
        ["A3: Part A", "B3: 20", "C3: "],
    ]}]}


def test_mixed_edits_preserve_unrelated_parts_and_compatible_namespaces():
    original = workbook()
    result, lines = edit_workbook(original, "Sales", [
        {"cell": "A2", "value": " Oak & maple <木> "}, {"cell": "B2", "value": -12.25},
        {"cell": "A3:C3", "highlight": True},
    ])
    assert len(lines) == 5 and "Part A" in lines[0] and "-12.25" in lines[1]
    before, after = _unpack(original), _unpack(result)
    assert {key for key, content in before.items() if content != after[key]} == {SHEET, STYLES}
    assert b"xmlns:x14ac=" in after[SHEET] and b'mc:Ignorable="x14ac"' in after[SHEET]
    cells = {cell.get("r"): cell for cell in ET.fromstring(after[SHEET]).iter(S + "c")}
    assert cells["A2"].get("t") == "inlineStr"
    assert cells["A2"].find(S + "is/" + S + "t").text == " Oak & maple <木> "
    assert cells["A3"].findtext(S + "v") == "0"  # Shared string unchanged.
    assert cells["B2"].get("s") == "1" and cells["B2"].findtext(S + "v") == "-12.25"
    assert cells["C2"].findtext(S + "f") == "SUM(B2:B3)"
    assert cells["C2"].findtext(S + "v") == "30.5"
    styles = ET.fromstring(after[STYLES])
    xfs = styles.find(S + "cellXfs")
    assert len(xfs) == 4 and xfs.get("count") == "4"
    assert cells["A3"].get("s") == cells["C3"].get("s")  # Reuse one clone per base style.
    styled = xfs[int(cells["B3"].get("s"))]
    assert styled.get("numFmtId") == "4" and styled.get("fontId") == "1"
    assert styled.find(S + "alignment").get("horizontal") == "right"
    fill = styles.find(S + "fills")[int(styled.get("fillId"))]
    assert fill.find(S + "patternFill/" + S + "fgColor").get("rgb") == "FFFFEB80"
    assert inspect_workbook(result)["sheets"][0]["rows"][1][1] == "B2: -12.25"


def test_value_only_preserves_styles_and_supports_existing_blank():
    original = workbook()
    result, _ = edit_workbook(original, "Sales", [{"cell": "C3", "value": 0}])
    assert _unpack(result)[STYLES] == _unpack(original)[STYLES]
    assert inspect_workbook(result)["sheets"][0]["rows"][2][2] == "C3: 0"


@pytest.mark.parametrize("value", [
    True, False, None, {}, [], "", "   ", 1e-310, 2345678901234567, float("nan"), float("inf"),
    "=SUM(A2:A4)", "  +42", "-literal", "@test", "＝1+2", "\t=9", "abc\nxyz", "\u200b=1",
    "_x003D_SUM()", "x" * 513,
])
def test_unsafe_values_refused(value):
    with pytest.raises(WorkflowError):
        edit_workbook(workbook(), "Sales", [{"cell": "A2", "value": value}])


@pytest.mark.parametrize("edits", [
    [], [{}], [1], [{"cell": "A2", "highlight": 1}], [{"cell": "A2", "value": "ok", "highlight": True}],
    [{"cell": "A2:B2", "value": "same"}], [{"cell": "B2", "value": 1}, {"cell": "C2", "value": 2}],
    [{"cell": "A2:B3", "highlight": True}, {"cell": "B2", "value": 4}],
    [{"cell": "A2", "value": 1}] * 51, [{"cell": "A1:XFD1048576", "highlight": True}],
])
def test_request_is_atomic_and_bounded(edits):
    with pytest.raises(WorkflowError):
        edit_workbook(workbook(), "Sales", edits)


@pytest.mark.parametrize("ref", ["A4", "E2", "C2", "A2:C3", "D3", "$A$1", "A0", "Z00", "ABX1",
                                  "XFE1", "XFD1048577", "B2:A1", "A1:", ":A2", "a1", "A1:B1:C1", []])
def test_invalid_hidden_formula_and_missing_cells(ref):
    with pytest.raises(WorkflowError):
        edit_workbook(workbook(), "Sales", [{"cell": ref, "highlight": True}])


@pytest.mark.parametrize("name", ["Archive", "sales", "Not a sheet", "", None, 1])
def test_sheet_is_exact_and_visible(name):
    with pytest.raises(WorkflowError):
        edit_workbook(workbook(), name, [{"cell": "A1", "value": "test"}])


@pytest.mark.parametrize("key,content", [
    ("xl/vbaProject.bin", b"dummy"), ("../other.xml", b"<x/>"), ("xl/externallinks/link.xml", "<x/>"),
    ("xl/huge.xml", b"0" * (6 * 1024 * 1024 + 1)), ("xl/unknown.xml", b"<x>" * 50 + b"</x>" * 50),
    ("misc.xml", b'<!DOCTYPE bad [<!ENTITY a "oops">]><x>&a;</x>'),
    ("test.xml", '<!DOCTYPE bad [<!ENTITY a "oops">]><x>&a;</x>'.encode("utf-16")),
    ("xl/worksheets/_rels/sheet1.xml.rels", f'<Relationships xmlns="{RELS}"><Relationship Id="x" Type="link" TargetMode="External" Target="https://example.invalid"/></Relationships>'),
])
def test_bad_packages_refused_even_during_inspection(key, content):
    files = _unpack(workbook())
    files[key] = content
    with pytest.raises(WorkflowError):
        inspect_workbook(_pack(files))


@pytest.mark.parametrize("tag", [
    b'<sheetProtection sheet="1"/>',
    b'<mergeCells count="1"><mergeCell ref="A2:B2"/></mergeCells>',
])
def test_do_not_touch_protected_or_merged_cells(tag):
    files = _unpack(workbook())
    files[SHEET] = files[SHEET].replace(b"</worksheet>", tag + b"</worksheet>")
    with pytest.raises(WorkflowError):
        edit_workbook(_pack(files), "Sales", [{"cell": "A2", "highlight": True}])


def test_reject_bad_content_types_and_duplicate_references():
    files = _unpack(workbook())
    files[SHEET] = files[SHEET].replace(b'r="B2"', b'r="A2"')
    with pytest.raises(WorkflowError):
        inspect_workbook(_pack(files))
    files = _unpack(workbook())
    files["[Content_Types].xml"] = files["[Content_Types].xml"].replace(b"sheet.main+xml", b"macroEnabled.main+xml")
    with pytest.raises(WorkflowError):
        inspect_workbook(_pack(files))


@pytest.mark.parametrize("data", [None, b"", b"PK\x03\x04", b"PK\x03\x04" + b"x" * (2 << 20)])
def test_invalid_archive(data):
    with pytest.raises(WorkflowError):
        inspect_workbook(data)


def test_external_formula_rejected_even_outside_planned_edits():
    files = _unpack(workbook())
    files[SHEET] = files[SHEET].replace(b"SUM(B2:B3)", b"'[Other.xlsx]Source'!B1")
    with pytest.raises(WorkflowError):
        edit_workbook(_pack(files), "Sales", [{"cell": "A2", "value": "Updated"}])


def test_duplicate_zip_part_and_bad_xml_reference():
    files = _unpack(workbook())
    files[SHEET.upper()] = files[SHEET]
    with pytest.raises(WorkflowError):
        inspect_workbook(_pack(files))
    files = _unpack(workbook())
    files[SHEET] = files[SHEET].replace(b't="s"><v>0', b't="s"><v>999')
    with pytest.raises(WorkflowError):
        inspect_workbook(_pack(files))


def test_readback_detects_changes_outside_target(monkeypatch):
    from skydive_agent.skydip.sheets import _Part

    encode = _Part.encode

    def corrupt(self):
        return encode(self).replace(b"SUM(B2:B3)", b"SUM(A1:B3)")

    monkeypatch.setattr(_Part, "encode", corrupt)
    with pytest.raises(WorkflowError, match="verify worksheet"):
        edit_workbook(workbook(), "Sales", [{"cell": "B2", "value": 12}])


def test_capped_sample_and_exact_edit_beyond_sample():
    files = _unpack(workbook())
    rows = "".join(f'<row r="{i}"><c r="A{i}"><v>{i}</v></c></row>' for i in range(5, 105))
    files[SHEET] = files[SHEET].replace(b"</sheetData>", rows.encode() + b"</sheetData>")
    source = _pack(files)
    assert len(inspect_workbook(source)["sheets"][0]["rows"]) == 30
    result, changes = edit_workbook(source, "Sales", [{"cell": "A104", "value": 99}])
    assert len(changes) == 1 and "104" in changes[0]
    assert b'r="A104" t="n"><v>99</v>' in _unpack(result)[SHEET]


def test_workbook_service_protocol_and_no_paths(tmp_path):
    import asyncio
    import base64
    from skydive_agent.skydip.server import Session, Invalid

    async def round_trip():
        session = Session(tmp_path / "no-cloud.db")
        data = {"book": base64.b64encode(workbook()).decode()}
        result = await session.handle("workbook.inspect", data)
        assert result["sheets"][0]["name"] == "Sales"
        proposed = dict(data, sheet="Sales", edits=[{"cell": "B2", "value": 15}])
        preview = await session.handle("workbook.preview", proposed)
        assert len(preview["changes"]) == 1 and "B2" in preview["changes"][0]
        updated = base64.b64decode(preview["book"], validate=True)
        assert updated != workbook()
        after = inspect_workbook(updated)["sheets"][0]["rows"]
        assert any("B2: 15" in row for row in after)
        assert not (tmp_path / "no-cloud.db").exists()
        for invalid in [dict(proposed, path="private.xlsx"), dict(proposed, book="not base64"),
                        dict(proposed, edits=[]), dict(proposed, edits=[{"cell": "C2", "value": 20}])]:
            with pytest.raises(Invalid):
                await session.handle("workbook.preview", invalid)
        await session.close()
    asyncio.run(round_trip())


@pytest.mark.parametrize("change", [
    ("<a><b /></a><c />", "<a /><b><c /></b>"),  # same preorder, different parent
    ("<b />", '<b ref="C2" />'),
    ("<b />", "<b>text</b>"),
    ("<b />", "<b />tail"),
    ('xmlns:unused="urn:old"', 'xmlns:unused="urn:new"'),
    ("<!--note-->", "<!--different-->"),
])
def test_structural_readback_detects_changes(change):
    from skydive_agent.skydip.sheets import _Part
    original = b'<r xmlns:unused="urn:old"><a><b /></a><c /><!--note--></r>'
    part = _Part(original, [100])
    assert part.matches(_Part(part.encode(), [100]))
    assert not part.matches(_Part(original.replace(*[s.encode() for s in change]), [100]))


def test_filter_checks_every_row_and_keeps_formula_outside_range():
    files = _unpack(workbook())
    rows = "".join(f'<row r="{i}"><c r="A{i}"><v>{i}</v></c></row>' for i in range(5, 1005))
    files[SHEET] = files[SHEET].replace(b"</sheetData>", rows.encode() + b"</sheetData>")
    book = _pack(files)
    result, changes = edit_workbook(book, "Sales", [{"cell": "A5:A1004", "above": "504"}])
    assert [line.split()[0] for line in changes] == [f"A{i}" for i in range(505, 1005)]
    cells = {c.get("r"): c for c in ET.fromstring(_unpack(result)[SHEET]).iter(S + "c")}
    assert {i for i in range(5, 1005) if cells[f"A{i}"].get("s")} == set(range(505, 1005))
    assert cells["C2"].findtext(S + "f") == "SUM(B2:B3)"
    with pytest.raises(WorkflowError, match="500"):
        edit_workbook(book, "Sales", [{"cell": "A5:A1004", "above": "503"}])


@pytest.mark.parametrize("key,limit,expected", [
    ("above", "10.5", ["B3"]), ("below", "20", ["B2"]), ("above", "-1", ["B2", "B3"]),
    ("above", "10.4999999999999", ["B2", "B3"]),
])
def test_strict_numeric_conditions(key, limit, expected):
    _, changes = edit_workbook(workbook(), "Sales", [{"cell": "B2:B3", key: limit}])
    assert [line.split()[0] for line in changes] == expected


@pytest.mark.parametrize("edit", [
    {"cell": "A2:A3", "above": "0"}, {"cell": "B2:C2", "above": "0"},
    {"cell": "B2:B4", "below": "100"}, {"cell": "B2:B3", "above": "20"},
    {"cell": "B2:B3", "above": "NaN"}, {"cell": "B2:B3", "below": "1e100"},
    {"cell": "B2:B3", "below": True}, {"cell": "B2:B3", "below": "2", "above": "1"},
    {"cell": "B2:B100000", "above": "1"}, {"cell": "D2:D2", "below": "2"},
    {"cell": "B2:C3", "above": "0"}, {"cell": "E2:E2", "above": "0"},
])
def test_incomplete_or_unsafe_filter_never_returns_partial_workbook(edit):
    with pytest.raises(WorkflowError):
        edit_workbook(workbook(), "Sales", [edit])
