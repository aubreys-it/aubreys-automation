"""
US Foods order-detail CSV: detect the encoding, convert to UTF-8, check the header.

The only change made to the file is its encoding (and a byte order mark, if any,
is dropped). $ signs, parentheses and ="..." wrappers stay in the UTF-8 copy so it
still shows exactly what US Foods sent; usf.usp_load_history converts the values.

No Azure dependencies, so it can be unit tested anywhere.
"""
from __future__ import annotations

import csv
import io

# US Foods header -> column in stg.usf_history / usf.history
COLUMNS: dict[str, str] = {
    "Customer Name": "cust_name",
    "Customer Number": "cust_number",
    "Division": "division",
    "Address Line 1": "address_line_1",
    "City": "address_city",
    "State": "address_state",
    "Zip Code": "address_zip",
    "Invoice Number": "invoice_number",
    "Invoice Date": "invoice_date",
    "Credit Memo Number": "credit_memo_number",
    "Order Number": "order_number",
    "Order Date": "order_date",
    "Ship Date": "ship_date",
    "Trans. Type": "trans_type",
    "Class Number(s)": "class_number",
    "Class Description": "class_desc",
    "Category Number(s)": "cat_number",
    "Category Description": "cat_desc",
    "Group Number(s)": "group_number",
    "Group Description": "group_desc",
    "Purchase Order Number": "po_number",
    "Product Number": "product_number",
    "Product Description": "product_desc",
    "Brand": "brand",
    "Pack": "pack_size",
    "UPC Code": "upc_code",
    "GTIN": "gtin",
    "Manufacturer ID": "manufacturer_id",
    "Manufacturer Name": "manufacturer_name",
    "Manufacturer Product Number": "manufacturer_prod_number",
    "Contracted": "contracted",
    "Cases Ordered": "cases_ordered",
    "Cases Shipped": "cases_shipped",
    "Eaches Ordered": "eaches_ordered",
    "Eaches Shipped": "eaches_shipped",
    "Units Price": "units_price",
    "Extended Price": "ext_price",
    "Sales Tax": "sales_tax",
    "Product Allowance": "prod_allowance",
    "Product Allowance Desc": "prod_allowance_desc",
    "Non Product Allowance": "non_prod_allowance",
    "Non Product Allowance Desc": "non_prod_allowance_desc",
    "Product Charge": "product_charge",
    "Product Charge Desc": "product_charge_desc",
    "Non Product Charge": "non_product_charge",
    "Non Product Charge Desc": "non_product_charge_desc",
    "Brand Type": "brand_type",
    "Pricing UOM": "pricing_uom",
    "TMN (ID)": "tmn_id",
    "Catch Weight Ind": "catch_weight_ind",
    "Net Weight Shipped": "net_weight_shipped",
    "Proprietary Product": "proprietary_prod",
    "Local Product": "local_product",
    "Subbed Product Flag": "subbed_flag",
    "Multi-Unit Name (Code)": "multi_unit_name",
    "Customer Department Number": "cust_dpt_number",
    "Cust Prod # / GL Code": "cust_product_number",
    "Storage Location": "storage_location",
}


class UsfFileError(ValueError):
    """The file cannot be loaded; the message says why."""


def decode_any(data: bytes) -> tuple[str, str]:
    """Return (text, encoding name). Raises UsfFileError if the bytes are not text."""
    if not data.strip(b"\x00\r\n\t "):
        raise UsfFileError("file is empty")
    if data[:4] == b"PK\x03\x04":
        raise UsfFileError("this is an Excel workbook, not a CSV; download the CSV version")

    # utf-32-le must be tested before utf-16-le: their marks start with the same bytes
    for mark, codec, name in (
        (b"\xef\xbb\xbf", "utf-8-sig", "utf-8 (BOM)"),
        (b"\xff\xfe\x00\x00", "utf-32", "utf-32"),
        (b"\x00\x00\xfe\xff", "utf-32", "utf-32"),
        (b"\xff\xfe", "utf-16", "utf-16-le (BOM)"),
        (b"\xfe\xff", "utf-16", "utf-16-be (BOM)"),
    ):
        if data.startswith(mark):
            try:
                return data.decode(codec), name
            except UnicodeDecodeError as exc:
                raise UsfFileError(f"file is marked {name} but is damaged: {exc}") from None

    # UTF-16 without a mark: mostly-ASCII text has a zero in every other byte
    head = data[:4000]
    if b"\x00" in head:
        half = max(len(head) // 2, 1)
        if head[1::2].count(0) > 0.8 * half:
            codec = "utf-16-le"
        elif head[0::2].count(0) > 0.8 * half:
            codec = "utf-16-be"
        else:
            raise UsfFileError("could not work out the encoding (binary data)")
        try:
            return data.decode(codec), codec
        except UnicodeDecodeError as exc:
            raise UsfFileError(f"file looks like {codec} but is damaged: {exc}") from None

    if data.isascii():
        return data.decode("ascii"), "ascii"
    try:
        return data.decode("utf-8"), "utf-8"
    except UnicodeDecodeError:
        pass
    # Not valid UTF-8, no zero bytes: Windows "ANSI", what Excel and most US systems write
    try:
        return data.decode("cp1252"), "windows-1252"
    except UnicodeDecodeError as exc:
        raise UsfFileError(f"could not work out the encoding: {exc}") from None


def _key(name: str) -> str:
    return " ".join(name.split()).casefold()


def normalize(data: bytes) -> tuple[bytes, dict]:
    """Return (UTF-8 bytes, summary). The summary holds the ADF column mapping."""
    text, encoding = decode_any(data)
    # strict=True: a stray or unclosed quote is an error, not a silently merged row
    try:
        rows = [r for r in csv.reader(io.StringIO(text, newline=""), strict=True) if r]
    except csv.Error as exc:
        raise UsfFileError(f"not a readable CSV: {exc}") from None
    if not rows:
        raise UsfFileError("file is empty")

    header, body = rows[0], rows[1:]
    wanted = {_key(k): v for k, v in COLUMNS.items()}
    names = [_key(h) for h in header]
    dupes = sorted({h for h, n in zip(header, names) if n in wanted and names.count(n) > 1})
    missing = [k for k in COLUMNS if _key(k) not in names]
    if missing:
        raise UsfFileError("US Foods changed the layout; missing columns: " + ", ".join(missing))
    if dupes:
        raise UsfFileError("US Foods changed the layout; repeated columns: " + ", ".join(dupes))
    if not body:
        raise UsfFileError("file has a header but no rows")
    for n, r in enumerate(body, start=2):
        if len(r) != len(header):
            raise UsfFileError(f"row {n} has {len(r)} columns, expected {len(header)}")

    mapping = {
        "type": "TabularTranslator",
        "mappings": [
            {"source": {"type": "String", "ordinal": i}, "sink": {"name": wanted[n]}}
            for i, n in enumerate(names, start=1) if n in wanted
        ],
    }
    summary = {
        "encoding": encoding,
        "rowCount": len(body),
        "ignoredColumns": [h for h, n in zip(header, names) if n not in wanted],
        "columnMapping": mapping,
    }
    return text.encode("utf-8"), summary
