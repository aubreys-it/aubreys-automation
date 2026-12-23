# US Foods orders: setup and cutover

`pl_usf_ingest_orders` (in `adf-aub-ops`) loads the CSV downloaded from US Foods, in any encoding, with no Excel step and no Python script. Everything US Foods is separate from InfoGenesis: its own function app `aub-usf-etl`, its own container `usfoods`. The current pipeline, its view and `usf.history` are not changed until you do a real load.

Downloading from US Foods and uploading to blob stay manual.

```
usfoods/orders/incoming/<file>.csv   what you upload; never changed
  -> aub-usf-etl orders/normalize      detects encoding, checks the header
usfoods/orders/utf8/<file>.csv       UTF-8 copy, kept
  -> stg.usf_history -> usf.usp_load_history -> usf.history
```

## Setup

### 1. Function app `aub-usf-etl`

Same shape as `aub-ig-etl`: Flex Consumption, Python 3.11, system-assigned identity, resource group `DMCP-functions`. `$hostStorage` is the storage account the app uses for its own files; no US Foods data goes there.

```powershell
az functionapp list -g DMCP-functions --query "[].name" -o tsv      # check the name is free
$hostStorage = 'aubfuncusfetl'
az storage account create -g DMCP-functions -n $hostStorage -l eastus --sku Standard_LRS --kind StorageV2 `
  --min-tls-version TLS1_2 --allow-blob-public-access false
az functionapp create -g DMCP-functions -n aub-usf-etl --storage-account $hostStorage `
  --flexconsumption-location eastus --runtime python --runtime-version 3.11 --assign-identity '[system]'
```

From `functions/usf-etl`: `func azure functionapp publish aub-usf-etl --python`. Note the invoke URL it prints.

Lock it to the factory (portal, Authentication, Microsoft provider), as for `aub-ig-etl`:
1. Create a new app registration and keep the default App ID URI (`api://<app id>`).
2. Require authentication; unauthenticated requests get HTTP 401.
3. Allowed token audiences: that App ID URI.
4. Allowed client applications: only the `adf-aub-ops` application ID:

   ```powershell
   $adfObjectId = az datafactory show -g rg-ops-automation -n adf-aub-ops --query identity.principalId -o tsv
   az ad sp show --id $adfObjectId --query appId -o tsv
   ```

### 2. Storage

Uses `$adfObjectId` from step 1.

```powershell
az storage container create --account-name aubdatain -n usfoods --auth-mode login
$fnObjectId = az functionapp identity show -g DMCP-functions -n aub-usf-etl --query principalId -o tsv
$scope = "$(az storage account show -n aubdatain --query id -o tsv)/blobServices/default/containers/usfoods"
foreach ($id in $adfObjectId, $fnObjectId) {
  az role assignment create --assignee-object-id $id --assignee-principal-type ServicePrincipal `
    --role 'Storage Blob Data Contributor' --scope $scope
}
```

### 3. SQL

Run `sql/domesday/100_usf_history_load.sql` in domesday.

### 4. Data factory

1. In `adf/adf-aub-ops/linkedService/ls_fn_usf_etl.json`, replace the two `REPLACE-WITH` values: the host part of the invoke URL, and the App ID URI.
2. Commit to `main`, refresh ADF Studio, then Publish.

## Test

Upload a CSV to `usfoods/orders/incoming` for a week that is **already loaded**, then run the pipeline with `fileName` set and `dryRun` = true. Open the output of `load_history`:

| Value | Expect |
|---|---|
| `stagedRows` | rows in the file |
| `alreadyLoadedRows` | same as `stagedRows` |
| `identicalRows` | same as `stagedRows`: every column matches the old load |
| `insertedRows` | 0 |

If `identicalRows` is lower, stop and compare a few rows before cutting over.

## Automatic loading

`tr_usf_orders_incoming` (storage event: blob created in container `usfoods`, path begins with `orders/incoming/`, ends with `.csv`) starts `pl_usf_orders_auto` with `fileName` = `@triggerBody().fileName`. That pipeline does a real load, logs the run to `ops` as domain `usf_orders`, and alerts on failure. Files dropped together load one at a time.

```sql
SELECT TOP (20) * FROM ops.pipeline_run WHERE domainCode = 'usf_orders' ORDER BY startedUtc DESC;
```

## Manual use

Run `pl_usf_ingest_orders`. `dryRun` defaults to true, which loads nothing. If any line is already in `usf.history` a real load stops; set `allowDuplicates` = true only when that is intended. Stop the trigger first if you want to upload a file without loading it.
