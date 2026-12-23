"""
aub-usf-etl: US Foods file preparation, called by Azure Data Factory.

Auth model (no keys, no SAS), same as aub-ig-etl:
  * Inbound: App Service Authentication (Microsoft Entra). Only the ADF
    managed identity (adf-aub-ops) is an allowed client application.
    The function itself uses AuthLevel.ANONYMOUS because Easy Auth sits in front.
  * Outbound: the function app's system-assigned managed identity, with
    Storage Blob Data Contributor on the aubdatain/usfoods container.

The function never writes to SQL.
"""
from __future__ import annotations

import json
import logging

import azure.functions as func
from azure.core.exceptions import ResourceNotFoundError
from azure.identity import DefaultAzureCredential
from azure.storage.blob import BlobServiceClient, ContentSettings

from usfetl.orders import UsfFileError, normalize

app = func.FunctionApp(http_auth_level=func.AuthLevel.ANONYMOUS)

_credential = DefaultAzureCredential()
_clients: dict[str, BlobServiceClient] = {}


def _blob_service(account: str) -> BlobServiceClient:
    if account not in _clients:
        _clients[account] = BlobServiceClient(f"https://{account}.blob.core.windows.net", credential=_credential)
    return _clients[account]


def _reply(body: dict, status: int = 200) -> func.HttpResponse:
    return func.HttpResponse(json.dumps(body), status_code=status, mimetype="application/json")


@app.route(route="orders/normalize", methods=["POST"])
def normalize_orders(req: func.HttpRequest) -> func.HttpResponse:
    """
    Request body: {"storageAccount", "container", "rawBlob", "utf8Blob"}
    Reads a US Foods CSV in any common encoding and writes a UTF-8 copy to utf8Blob.
    The original blob is not changed.

    Response 200: {"ok": true, utf8Blob, encoding, rowCount, ignoredColumns, columnMapping}
              or: {"ok": false, "error"} when the file cannot be used (no copy is written).
    Response 400: malformed request (a pipeline bug).
    """
    try:
        body = req.get_json()
        account, container = body["storageAccount"], body["container"]
        raw_blob, utf8_blob = body["rawBlob"], body["utf8Blob"]
    except (ValueError, KeyError, TypeError) as exc:
        return _reply({"ok": False, "error": f"bad request body: {exc}"}, 400)
    if raw_blob == utf8_blob:
        return _reply({"ok": False, "error": "utf8Blob must differ from rawBlob"}, 400)

    cc = _blob_service(account).get_container_client(container)
    try:
        utf8, summary = normalize(cc.get_blob_client(raw_blob).download_blob().readall())
    except ResourceNotFoundError:
        error = f"{container}/{raw_blob} not found"
    except UsfFileError as exc:
        error = f"{raw_blob}: {exc}"
    else:
        cc.get_blob_client(utf8_blob).upload_blob(
            utf8, overwrite=True,
            content_settings=ContentSettings(content_type="text/csv; charset=utf-8"),
        )
        return _reply({"ok": True, "utf8Blob": utf8_blob, **summary})
    logging.error(error)
    return _reply({"ok": False, "error": error})
