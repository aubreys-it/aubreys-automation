/*
  US Foods order detail: text staging -> usf.history.
  Re-runnable. Adds new objects only; usf.history, its view and the current pipeline are not changed.

  stg.usf_history         raw text, filled by pl_usf_ingest_orders
  usf.fn_clean_text       ="000123" -> 000123, blank -> NULL
  usf.fn_clean_number     $1,234.56 -> 1234.56, ($10.23) -> -10.23, blank -> NULL
  usf.usp_load_history    checks every value, then inserts all rows or none

  usf.history columns class, category and product_group are not in the US Foods file; they stay NULL.
*/
IF OBJECT_ID(N'stg.usf_history') IS NULL
    CREATE TABLE stg.usf_history (
        division                  nvarchar(500) NULL,
        cust_name                 nvarchar(500) NULL,
        cust_number               nvarchar(500) NULL,
        address_line_1            nvarchar(500) NULL,
        address_city              nvarchar(500) NULL,
        address_state             nvarchar(500) NULL,
        address_zip               nvarchar(500) NULL,
        invoice_number            nvarchar(500) NULL,
        invoice_date              nvarchar(500) NULL,
        credit_memo_number        nvarchar(500) NULL,
        order_date                nvarchar(500) NULL,
        ship_date                 nvarchar(500) NULL,
        trans_type                nvarchar(500) NULL,
        order_number              nvarchar(500) NULL,
        po_number                 nvarchar(500) NULL,
        upc_code                  nvarchar(500) NULL,
        gtin                      nvarchar(500) NULL,
        class_number              nvarchar(500) NULL,
        class_desc                nvarchar(500) NULL,
        cat_number                nvarchar(500) NULL,
        cat_desc                  nvarchar(500) NULL,
        group_number              nvarchar(500) NULL,
        group_desc                nvarchar(500) NULL,
        product_number            nvarchar(500) NULL,
        product_desc              nvarchar(500) NULL,
        brand                     nvarchar(500) NULL,
        pack_size                 nvarchar(500) NULL,
        manufacturer_id           nvarchar(500) NULL,
        manufacturer_name         nvarchar(500) NULL,
        manufacturer_prod_number  nvarchar(500) NULL,
        contracted                nvarchar(500) NULL,
        cases_ordered             nvarchar(500) NULL,
        cases_shipped             nvarchar(500) NULL,
        eaches_ordered            nvarchar(500) NULL,
        eaches_shipped            nvarchar(500) NULL,
        units_price               nvarchar(500) NULL,
        subbed_flag               nvarchar(500) NULL,
        ext_price                 nvarchar(500) NULL,
        sales_tax                 nvarchar(500) NULL,
        prod_allowance            nvarchar(500) NULL,
        prod_allowance_desc       nvarchar(500) NULL,
        non_prod_allowance        nvarchar(500) NULL,
        non_prod_allowance_desc   nvarchar(500) NULL,
        product_charge            nvarchar(500) NULL,
        product_charge_desc       nvarchar(500) NULL,
        non_product_charge        nvarchar(500) NULL,
        non_product_charge_desc   nvarchar(500) NULL,
        brand_type                nvarchar(500) NULL,
        pricing_uom               nvarchar(500) NULL,
        tmn_id                    nvarchar(500) NULL,
        catch_weight_ind          nvarchar(500) NULL,
        net_weight_shipped        nvarchar(500) NULL,
        proprietary_prod          nvarchar(500) NULL,
        multi_unit_name           nvarchar(500) NULL,
        local_product             nvarchar(500) NULL,
        cust_dpt_number           nvarchar(500) NULL,
        cust_product_number       nvarchar(500) NULL,
        storage_location          nvarchar(500) NULL
    );
GO

CREATE OR ALTER FUNCTION usf.fn_clean_text (@v nvarchar(500))
RETURNS nvarchar(500)
AS
BEGIN
    IF @v LIKE N'="%"'
        SET @v = SUBSTRING(@v, 3, LEN(@v) - 3);
    IF LTRIM(@v) = N''
        SET @v = NULL;
    RETURN @v;
END
GO

/* Returns text that TRY_CONVERT can read. Anything unclear comes back as '?', which never converts. */
CREATE OR ALTER FUNCTION usf.fn_clean_number (@v nvarchar(500))
RETURNS nvarchar(500)
AS
BEGIN
    SET @v = LTRIM(RTRIM(usf.fn_clean_text(@v)));
    IF @v IS NULL
        RETURN NULL;
    IF @v NOT LIKE N'%[0-9]%'
        RETURN N'?';
    IF @v LIKE N'(%)'
        SET @v = N'-' + SUBSTRING(@v, 2, LEN(@v) - 2);
    RETURN REPLACE(REPLACE(@v, N'$', N''), N',', N'');
END
GO

/*
  Always returns one row: stagedRows, alreadyLoadedRows, identicalRows, insertedRows, totals.
    @dryRun = 1           check and report only
    @expectedRows         row count from the file; the load stops if staging has a different count
    @allowDuplicates = 1  load even if some lines are already in usf.history
*/
CREATE OR ALTER PROCEDURE usf.usp_load_history
    @dryRun bit = 1,
    @expectedRows int = NULL,
    @allowDuplicates bit = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @staged int, @already int, @identical int, @inserted int = 0, @msg nvarchar(2000);

    SELECT @staged = COUNT(*) FROM stg.usf_history;
    IF @staged = 0
        THROW 50001, 'stg.usf_history is empty; nothing to load.', 1;
    IF @staged <> @expectedRows
    BEGIN
        SET @msg = CONCAT('Staging has ', @staged, ' rows but the file has ', @expectedRows, '.');
        THROW 50002, @msg, 1;
    END;

    /* Any value that is present but will not convert (or fit) stops the whole load. */
    SELECT @msg = LEFT(STRING_AGG(CAST(CONCAT(b.col, ' (', b.n, ' rows, e.g. "', b.example, '")') AS nvarchar(max)), '; '), 1900)
    FROM (
        SELECT v.col, COUNT(*) AS n, LEFT(MIN(v.raw), 60) AS example
        FROM stg.usf_history s
        CROSS APPLY (VALUES
        ('division', s.division, CASE WHEN LEN(usf.fn_clean_text(s.division)) > 100 THEN 1 ELSE 0 END),
        ('cust_name', s.cust_name, CASE WHEN LEN(usf.fn_clean_text(s.cust_name)) > 255 THEN 1 ELSE 0 END),
        ('cust_number', s.cust_number, CASE WHEN TRY_CONVERT(int, usf.fn_clean_number(s.cust_number)) IS NULL THEN 1 ELSE 0 END),
        ('address_line_1', s.address_line_1, CASE WHEN LEN(usf.fn_clean_text(s.address_line_1)) > 255 THEN 1 ELSE 0 END),
        ('address_city', s.address_city, CASE WHEN LEN(usf.fn_clean_text(s.address_city)) > 100 THEN 1 ELSE 0 END),
        ('address_state', s.address_state, CASE WHEN LEN(usf.fn_clean_text(s.address_state)) > 2 THEN 1 ELSE 0 END),
        ('address_zip', s.address_zip, CASE WHEN LEN(usf.fn_clean_text(s.address_zip)) > 10 THEN 1 ELSE 0 END),
        ('invoice_number', s.invoice_number, CASE WHEN TRY_CONVERT(int, usf.fn_clean_number(s.invoice_number)) IS NULL THEN 1 ELSE 0 END),
        ('invoice_date', s.invoice_date, CASE WHEN TRY_CONVERT(date, usf.fn_clean_text(s.invoice_date), 101) IS NULL THEN 1 ELSE 0 END),
        ('credit_memo_number', s.credit_memo_number, CASE WHEN TRY_CONVERT(int, usf.fn_clean_number(s.credit_memo_number)) IS NULL THEN 1 ELSE 0 END),
        ('order_date', s.order_date, CASE WHEN TRY_CONVERT(date, usf.fn_clean_text(s.order_date), 101) IS NULL THEN 1 ELSE 0 END),
        ('ship_date', s.ship_date, CASE WHEN TRY_CONVERT(date, usf.fn_clean_text(s.ship_date), 101) IS NULL THEN 1 ELSE 0 END),
        ('trans_type', s.trans_type, CASE WHEN LEN(usf.fn_clean_text(s.trans_type)) > 255 THEN 1 ELSE 0 END),
        ('order_number', s.order_number, CASE WHEN TRY_CONVERT(int, usf.fn_clean_number(s.order_number)) IS NULL THEN 1 ELSE 0 END),
        ('po_number', s.po_number, CASE WHEN LEN(usf.fn_clean_text(s.po_number)) > 40 THEN 1 ELSE 0 END),
        ('upc_code', s.upc_code, CASE WHEN TRY_CONVERT(decimal(20,2), usf.fn_clean_number(s.upc_code)) IS NULL THEN 1 ELSE 0 END),
        ('gtin', s.gtin, CASE WHEN TRY_CONVERT(decimal(20,2), usf.fn_clean_number(s.gtin)) IS NULL THEN 1 ELSE 0 END),
        ('class_number', s.class_number, CASE WHEN TRY_CONVERT(int, usf.fn_clean_number(s.class_number)) IS NULL THEN 1 ELSE 0 END),
        ('class_desc', s.class_desc, CASE WHEN LEN(usf.fn_clean_text(s.class_desc)) > 255 THEN 1 ELSE 0 END),
        ('cat_number', s.cat_number, CASE WHEN TRY_CONVERT(int, usf.fn_clean_number(s.cat_number)) IS NULL THEN 1 ELSE 0 END),
        ('cat_desc', s.cat_desc, CASE WHEN LEN(usf.fn_clean_text(s.cat_desc)) > 255 THEN 1 ELSE 0 END),
        ('group_number', s.group_number, CASE WHEN TRY_CONVERT(int, usf.fn_clean_number(s.group_number)) IS NULL THEN 1 ELSE 0 END),
        ('group_desc', s.group_desc, CASE WHEN LEN(usf.fn_clean_text(s.group_desc)) > 255 THEN 1 ELSE 0 END),
        ('product_number', s.product_number, CASE WHEN LEN(usf.fn_clean_text(s.product_number)) > 50 THEN 1 ELSE 0 END),
        ('product_desc', s.product_desc, CASE WHEN LEN(usf.fn_clean_text(s.product_desc)) > 255 THEN 1 ELSE 0 END),
        ('brand', s.brand, CASE WHEN LEN(usf.fn_clean_text(s.brand)) > 255 THEN 1 ELSE 0 END),
        ('pack_size', s.pack_size, CASE WHEN LEN(usf.fn_clean_text(s.pack_size)) > 255 THEN 1 ELSE 0 END),
        ('manufacturer_id', s.manufacturer_id, CASE WHEN TRY_CONVERT(int, usf.fn_clean_number(s.manufacturer_id)) IS NULL THEN 1 ELSE 0 END),
        ('manufacturer_name', s.manufacturer_name, CASE WHEN LEN(usf.fn_clean_text(s.manufacturer_name)) > 255 THEN 1 ELSE 0 END),
        ('manufacturer_prod_number', s.manufacturer_prod_number, CASE WHEN LEN(usf.fn_clean_text(s.manufacturer_prod_number)) > 100 THEN 1 ELSE 0 END),
        ('contracted', s.contracted, CASE WHEN LEN(usf.fn_clean_text(s.contracted)) > 100 THEN 1 ELSE 0 END),
        ('cases_ordered', s.cases_ordered, CASE WHEN TRY_CONVERT(float, usf.fn_clean_number(s.cases_ordered)) IS NULL THEN 1 ELSE 0 END),
        ('cases_shipped', s.cases_shipped, CASE WHEN TRY_CONVERT(float, usf.fn_clean_number(s.cases_shipped)) IS NULL THEN 1 ELSE 0 END),
        ('eaches_ordered', s.eaches_ordered, CASE WHEN TRY_CONVERT(float, usf.fn_clean_number(s.eaches_ordered)) IS NULL THEN 1 ELSE 0 END),
        ('eaches_shipped', s.eaches_shipped, CASE WHEN TRY_CONVERT(float, usf.fn_clean_number(s.eaches_shipped)) IS NULL THEN 1 ELSE 0 END),
        ('units_price', s.units_price, CASE WHEN TRY_CONVERT(money, usf.fn_clean_number(s.units_price)) IS NULL THEN 1 ELSE 0 END),
        ('subbed_flag', s.subbed_flag, CASE WHEN LEN(usf.fn_clean_text(s.subbed_flag)) > 10 THEN 1 ELSE 0 END),
        ('ext_price', s.ext_price, CASE WHEN TRY_CONVERT(money, usf.fn_clean_number(s.ext_price)) IS NULL THEN 1 ELSE 0 END),
        ('sales_tax', s.sales_tax, CASE WHEN TRY_CONVERT(money, usf.fn_clean_number(s.sales_tax)) IS NULL THEN 1 ELSE 0 END),
        ('prod_allowance', s.prod_allowance, CASE WHEN TRY_CONVERT(money, usf.fn_clean_number(s.prod_allowance)) IS NULL THEN 1 ELSE 0 END),
        ('prod_allowance_desc', s.prod_allowance_desc, CASE WHEN LEN(usf.fn_clean_text(s.prod_allowance_desc)) > 255 THEN 1 ELSE 0 END),
        ('non_prod_allowance', s.non_prod_allowance, CASE WHEN TRY_CONVERT(money, usf.fn_clean_number(s.non_prod_allowance)) IS NULL THEN 1 ELSE 0 END),
        ('non_prod_allowance_desc', s.non_prod_allowance_desc, CASE WHEN LEN(usf.fn_clean_text(s.non_prod_allowance_desc)) > 255 THEN 1 ELSE 0 END),
        ('product_charge', s.product_charge, CASE WHEN TRY_CONVERT(money, usf.fn_clean_number(s.product_charge)) IS NULL THEN 1 ELSE 0 END),
        ('product_charge_desc', s.product_charge_desc, CASE WHEN LEN(usf.fn_clean_text(s.product_charge_desc)) > 255 THEN 1 ELSE 0 END),
        ('non_product_charge', s.non_product_charge, CASE WHEN TRY_CONVERT(money, usf.fn_clean_number(s.non_product_charge)) IS NULL THEN 1 ELSE 0 END),
        ('non_product_charge_desc', s.non_product_charge_desc, CASE WHEN LEN(usf.fn_clean_text(s.non_product_charge_desc)) > 255 THEN 1 ELSE 0 END),
        ('brand_type', s.brand_type, CASE WHEN LEN(usf.fn_clean_text(s.brand_type)) > 10 THEN 1 ELSE 0 END),
        ('pricing_uom', s.pricing_uom, CASE WHEN LEN(usf.fn_clean_text(s.pricing_uom)) > 10 THEN 1 ELSE 0 END),
        ('tmn_id', s.tmn_id, CASE WHEN LEN(usf.fn_clean_text(s.tmn_id)) > 255 THEN 1 ELSE 0 END),
        ('catch_weight_ind', s.catch_weight_ind, CASE WHEN LEN(usf.fn_clean_text(s.catch_weight_ind)) > 1 THEN 1 ELSE 0 END),
        ('net_weight_shipped', s.net_weight_shipped, CASE WHEN TRY_CONVERT(float, usf.fn_clean_number(s.net_weight_shipped)) IS NULL THEN 1 ELSE 0 END),
        ('proprietary_prod', s.proprietary_prod, CASE WHEN LEN(usf.fn_clean_text(s.proprietary_prod)) > 1 THEN 1 ELSE 0 END),
        ('multi_unit_name', s.multi_unit_name, CASE WHEN LEN(usf.fn_clean_text(s.multi_unit_name)) > 255 THEN 1 ELSE 0 END),
        ('local_product', s.local_product, CASE WHEN LEN(usf.fn_clean_text(s.local_product)) > 1 THEN 1 ELSE 0 END),
        ('cust_dpt_number', s.cust_dpt_number, CASE WHEN TRY_CONVERT(int, usf.fn_clean_number(s.cust_dpt_number)) IS NULL THEN 1 ELSE 0 END),
        ('cust_product_number', s.cust_product_number, CASE WHEN TRY_CONVERT(int, usf.fn_clean_number(s.cust_product_number)) IS NULL THEN 1 ELSE 0 END),
        ('storage_location', s.storage_location, CASE WHEN LEN(usf.fn_clean_text(s.storage_location)) > 255 THEN 1 ELSE 0 END)
        ) v (col, raw, bad)
        WHERE v.bad = 1 AND usf.fn_clean_text(v.raw) IS NOT NULL
        GROUP BY v.col
    ) b;
    IF @msg IS NOT NULL
    BEGIN
        SET @msg = LEFT(CONCAT('Values that do not fit usf.history: ', @msg), 2000);
        THROW 50003, @msg, 1;
    END;

    SELECT
        division = usf.fn_clean_text(s.division),
        cust_name = usf.fn_clean_text(s.cust_name),
        cust_number = TRY_CONVERT(int, usf.fn_clean_number(s.cust_number)),
        address_line_1 = usf.fn_clean_text(s.address_line_1),
        address_city = usf.fn_clean_text(s.address_city),
        address_state = usf.fn_clean_text(s.address_state),
        address_zip = usf.fn_clean_text(s.address_zip),
        invoice_number = TRY_CONVERT(int, usf.fn_clean_number(s.invoice_number)),
        invoice_date = TRY_CONVERT(date, usf.fn_clean_text(s.invoice_date), 101),
        credit_memo_number = TRY_CONVERT(int, usf.fn_clean_number(s.credit_memo_number)),
        order_date = TRY_CONVERT(date, usf.fn_clean_text(s.order_date), 101),
        ship_date = TRY_CONVERT(date, usf.fn_clean_text(s.ship_date), 101),
        trans_type = usf.fn_clean_text(s.trans_type),
        order_number = TRY_CONVERT(int, usf.fn_clean_number(s.order_number)),
        po_number = usf.fn_clean_text(s.po_number),
        upc_code = TRY_CONVERT(decimal(20,2), usf.fn_clean_number(s.upc_code)),
        gtin = TRY_CONVERT(decimal(20,2), usf.fn_clean_number(s.gtin)),
        class_number = TRY_CONVERT(int, usf.fn_clean_number(s.class_number)),
        class_desc = usf.fn_clean_text(s.class_desc),
        cat_number = TRY_CONVERT(int, usf.fn_clean_number(s.cat_number)),
        cat_desc = usf.fn_clean_text(s.cat_desc),
        group_number = TRY_CONVERT(int, usf.fn_clean_number(s.group_number)),
        group_desc = usf.fn_clean_text(s.group_desc),
        product_number = usf.fn_clean_text(s.product_number),
        product_desc = usf.fn_clean_text(s.product_desc),
        brand = usf.fn_clean_text(s.brand),
        pack_size = usf.fn_clean_text(s.pack_size),
        manufacturer_id = TRY_CONVERT(int, usf.fn_clean_number(s.manufacturer_id)),
        manufacturer_name = usf.fn_clean_text(s.manufacturer_name),
        manufacturer_prod_number = usf.fn_clean_text(s.manufacturer_prod_number),
        contracted = usf.fn_clean_text(s.contracted),
        cases_ordered = TRY_CONVERT(float, usf.fn_clean_number(s.cases_ordered)),
        cases_shipped = TRY_CONVERT(float, usf.fn_clean_number(s.cases_shipped)),
        eaches_ordered = TRY_CONVERT(float, usf.fn_clean_number(s.eaches_ordered)),
        eaches_shipped = TRY_CONVERT(float, usf.fn_clean_number(s.eaches_shipped)),
        units_price = TRY_CONVERT(money, usf.fn_clean_number(s.units_price)),
        subbed_flag = usf.fn_clean_text(s.subbed_flag),
        ext_price = TRY_CONVERT(money, usf.fn_clean_number(s.ext_price)),
        sales_tax = TRY_CONVERT(money, usf.fn_clean_number(s.sales_tax)),
        prod_allowance = TRY_CONVERT(money, usf.fn_clean_number(s.prod_allowance)),
        prod_allowance_desc = usf.fn_clean_text(s.prod_allowance_desc),
        non_prod_allowance = TRY_CONVERT(money, usf.fn_clean_number(s.non_prod_allowance)),
        non_prod_allowance_desc = usf.fn_clean_text(s.non_prod_allowance_desc),
        product_charge = TRY_CONVERT(money, usf.fn_clean_number(s.product_charge)),
        product_charge_desc = usf.fn_clean_text(s.product_charge_desc),
        non_product_charge = TRY_CONVERT(money, usf.fn_clean_number(s.non_product_charge)),
        non_product_charge_desc = usf.fn_clean_text(s.non_product_charge_desc),
        brand_type = usf.fn_clean_text(s.brand_type),
        pricing_uom = usf.fn_clean_text(s.pricing_uom),
        tmn_id = usf.fn_clean_text(s.tmn_id),
        catch_weight_ind = usf.fn_clean_text(s.catch_weight_ind),
        net_weight_shipped = TRY_CONVERT(float, usf.fn_clean_number(s.net_weight_shipped)),
        proprietary_prod = usf.fn_clean_text(s.proprietary_prod),
        multi_unit_name = usf.fn_clean_text(s.multi_unit_name),
        local_product = usf.fn_clean_text(s.local_product),
        cust_dpt_number = TRY_CONVERT(int, usf.fn_clean_number(s.cust_dpt_number)),
        cust_product_number = TRY_CONVERT(int, usf.fn_clean_number(s.cust_product_number)),
        storage_location = usf.fn_clean_text(s.storage_location)
    INTO #t
    FROM stg.usf_history s;

    /* Same invoice line already in usf.history? US Foods reuses invoice numbers, so the dates must match too. */
    SELECT @already = COUNT(*)
    FROM #t t
    WHERE EXISTS (
        SELECT 1 FROM usf.history h
        WHERE h.invoice_number = t.invoice_number
          AND EXISTS (SELECT t.invoice_number, t.invoice_date, t.order_date, t.credit_memo_number, t.order_number, t.product_number,
                      t.trans_type, t.cases_shipped, t.eaches_shipped, t.ext_price, t.prod_allowance,
                      t.non_prod_allowance, t.product_charge, t.non_product_charge
                      INTERSECT
                      SELECT h.invoice_number, h.invoice_date, h.order_date, h.credit_memo_number, h.order_number, h.product_number,
                      h.trans_type, h.cases_shipped, h.eaches_shipped, h.ext_price, h.prod_allowance,
                      h.non_prod_allowance, h.product_charge, h.non_product_charge));

    /* ...and equal in every column? Shows that this load gives the same result as the old one. */
    SELECT @identical = COUNT(*)
    FROM #t t
    WHERE EXISTS (
        SELECT 1 FROM usf.history h
        WHERE h.invoice_number = t.invoice_number
          AND EXISTS (SELECT t.division, t.cust_name, t.cust_number, t.address_line_1, t.address_city, t.address_state, t.address_zip,
                      t.invoice_number, t.invoice_date, t.credit_memo_number, t.order_date, t.ship_date,
                      t.trans_type, t.order_number, t.po_number, t.upc_code, t.gtin, t.class_number,
                      t.class_desc, t.cat_number, t.cat_desc, t.group_number, t.group_desc, t.product_number,
                      t.product_desc, t.brand, t.pack_size, t.manufacturer_id, t.manufacturer_name,
                      t.manufacturer_prod_number, t.contracted, t.cases_ordered, t.cases_shipped,
                      t.eaches_ordered, t.eaches_shipped, t.units_price, t.subbed_flag, t.ext_price,
                      t.sales_tax, t.prod_allowance, t.prod_allowance_desc, t.non_prod_allowance,
                      t.non_prod_allowance_desc, t.product_charge, t.product_charge_desc,
                      t.non_product_charge, t.non_product_charge_desc, t.brand_type, t.pricing_uom, t.tmn_id,
                      t.catch_weight_ind, t.net_weight_shipped, t.proprietary_prod, t.multi_unit_name,
                      t.local_product, t.cust_dpt_number, t.cust_product_number, t.storage_location
                      INTERSECT
                      SELECT h.division, h.cust_name, h.cust_number, h.address_line_1, h.address_city, h.address_state, h.address_zip,
                      h.invoice_number, h.invoice_date, h.credit_memo_number, h.order_date, h.ship_date,
                      h.trans_type, h.order_number, h.po_number, h.upc_code, h.gtin, h.class_number,
                      h.class_desc, h.cat_number, h.cat_desc, h.group_number, h.group_desc, h.product_number,
                      h.product_desc, h.brand, h.pack_size, h.manufacturer_id, h.manufacturer_name,
                      h.manufacturer_prod_number, h.contracted, h.cases_ordered, h.cases_shipped,
                      h.eaches_ordered, h.eaches_shipped, h.units_price, h.subbed_flag, h.ext_price,
                      h.sales_tax, h.prod_allowance, h.prod_allowance_desc, h.non_prod_allowance,
                      h.non_prod_allowance_desc, h.product_charge, h.product_charge_desc,
                      h.non_product_charge, h.non_product_charge_desc, h.brand_type, h.pricing_uom, h.tmn_id,
                      h.catch_weight_ind, h.net_weight_shipped, h.proprietary_prod, h.multi_unit_name,
                      h.local_product, h.cust_dpt_number, h.cust_product_number, h.storage_location));

    IF @dryRun = 0
    BEGIN
        IF @already > 0 AND @allowDuplicates = 0
        BEGIN
            SET @msg = CONCAT(@already, ' of ', @staged, ' lines are already in usf.history. Nothing was loaded.');
            THROW 50004, @msg, 1;
        END;

        INSERT INTO usf.history (
        division, cust_name, cust_number, address_line_1, address_city,
        address_state, address_zip, invoice_number, invoice_date, credit_memo_number,
        order_date, ship_date, trans_type, order_number, po_number,
        upc_code, gtin, class_number, class_desc, cat_number,
        cat_desc, group_number, group_desc, product_number, product_desc,
        brand, pack_size, manufacturer_id, manufacturer_name, manufacturer_prod_number,
        contracted, cases_ordered, cases_shipped, eaches_ordered, eaches_shipped,
        units_price, subbed_flag, ext_price, sales_tax, prod_allowance,
        prod_allowance_desc, non_prod_allowance, non_prod_allowance_desc, product_charge, product_charge_desc,
        non_product_charge, non_product_charge_desc, brand_type, pricing_uom, tmn_id,
        catch_weight_ind, net_weight_shipped, proprietary_prod, multi_unit_name, local_product,
        cust_dpt_number, cust_product_number, storage_location
        )
        SELECT
        division, cust_name, cust_number, address_line_1, address_city,
        address_state, address_zip, invoice_number, invoice_date, credit_memo_number,
        order_date, ship_date, trans_type, order_number, po_number,
        upc_code, gtin, class_number, class_desc, cat_number,
        cat_desc, group_number, group_desc, product_number, product_desc,
        brand, pack_size, manufacturer_id, manufacturer_name, manufacturer_prod_number,
        contracted, cases_ordered, cases_shipped, eaches_ordered, eaches_shipped,
        units_price, subbed_flag, ext_price, sales_tax, prod_allowance,
        prod_allowance_desc, non_prod_allowance, non_prod_allowance_desc, product_charge, product_charge_desc,
        non_product_charge, non_product_charge_desc, brand_type, pricing_uom, tmn_id,
        catch_weight_ind, net_weight_shipped, proprietary_prod, multi_unit_name, local_product,
        cust_dpt_number, cust_product_number, storage_location
        FROM #t;
        SET @inserted = @@ROWCOUNT;
    END;

    SELECT @dryRun AS dryRun, @staged AS stagedRows, @already AS alreadyLoadedRows,
           @identical AS identicalRows, @inserted AS insertedRows,
           COUNT(DISTINCT invoice_number) AS invoices,
           MIN(invoice_date) AS firstInvoiceDate, MAX(invoice_date) AS lastInvoiceDate,
           SUM(ext_price) AS extPrice, SUM(sales_tax) AS salesTax,
           SUM(prod_allowance) + SUM(non_prod_allowance) AS allowances,
           SUM(product_charge) + SUM(non_product_charge) AS charges
    FROM #t;
END
GO

/* The factory's role already has SELECT/INSERT/DELETE on schema stg. */
GRANT EXECUTE ON OBJECT::usf.usp_load_history TO automation_writer;
GO
