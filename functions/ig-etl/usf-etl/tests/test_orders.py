"""Run with:  python -m pytest functions/usf-etl/tests -q
Optional real-file test: set USF_SAMPLE to a CSV downloaded from US Foods.
"""
import csv
import io
import os
import pathlib
import sys

import pytest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from usfetl.orders import COLUMNS, UsfFileError, decode_any, normalize  # noqa: E402


def make(desc="Jalape\u00f1o, Cr\u00e8me \u2013 5\u2122", header=None):
    header = list(header or COLUMNS)
    row = ["1"] * len(header)
    row[header.index("Product Description")] = desc
    row[header.index("GTIN")] = '="00025000136795"'
    out = io.StringIO()
    w = csv.writer(out, lineterminator="\n")
    w.writerow(header)
    w.writerow(row)
    return out.getvalue()


@pytest.mark.parametrize("codec", ["utf-8", "utf-8-sig", "utf-16", "utf-16-le", "utf-16-be", "utf-32", "cp1252"])
def test_every_encoding_gives_the_same_utf8(codec):
    text = make()
    out, info = normalize(text.encode(codec))
    assert out == text.encode("utf-8")
    assert info["rowCount"] == 1


def test_reordered_and_extra_columns_follow_the_header():
    header = list(reversed(COLUMNS)) + ["Brand New Column"]
    _, info = normalize(make(header=header).encode())
    m = {x["sink"]["name"]: x["source"]["ordinal"] for x in info["columnMapping"]["mappings"]}
    assert m["storage_location"] == 1 and m["cust_name"] == len(COLUMNS)
    assert info["ignoredColumns"] == ["Brand New Column"]


def test_bad_files_are_refused():
    good = make()
    bad = {
        "missing columns": good.replace("Extended Price", "Ext Price").encode(),
        "Excel workbook": b"PK\x03\x04rest",
        "empty": b"",
        "no rows": (good.splitlines()[0] + "\n").encode(),
        "row 3 has 1": (good + "oops\n").encode(),
    }
    for expected, data in bad.items():
        with pytest.raises(UsfFileError, match=expected):
            normalize(data)


@pytest.mark.skipif(not os.environ.get("USF_SAMPLE"), reason="USF_SAMPLE not set")
def test_real_file_round_trips():
    data = pathlib.Path(os.environ["USF_SAMPLE"]).read_bytes()
    text, _ = decode_any(data)
    expected = None
    for codec in ("utf-8", "utf-16", "utf-16-le", "cp1252"):
        out, info = normalize(text.encode(codec))
        expected = expected or out
        assert out == expected and info["rowCount"] > 0
        assert len(info["columnMapping"]["mappings"]) == len(COLUMNS)
