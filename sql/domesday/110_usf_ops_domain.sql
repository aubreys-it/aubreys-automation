/*
  Registers US Foods orders with the ops log so failures are alerted. Safe to re-run.
  Alerts go to area 'ops' (#alert-ops-automation and the Automation Ops Admins group), which is
  already working. To move them to finance later: set up that area's Slack secret and email
  group first, then change areaCode here.
*/
MERGE ops.domain t
USING (VALUES
    ('usf_orders', 'ops', N'US Foods orders', N'US Foods order CSV -> UTF-8 copy in blob -> usf.history', N'docs/runbooks/usf-orders-setup.md')
) s (domainCode, areaCode, displayName, description, docPath)
ON t.domainCode = s.domainCode
WHEN MATCHED THEN UPDATE SET areaCode = s.areaCode, displayName = s.displayName, description = s.description, docPath = s.docPath
WHEN NOT MATCHED THEN INSERT (domainCode, areaCode, displayName, description, docPath)
                      VALUES (s.domainCode, s.areaCode, s.displayName, s.description, s.docPath);
GO
