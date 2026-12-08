/* =========================================================================
   WJCRM - 011 Stored procedures: Purchase Invoice (OPCH / PCH1) - SAP B1 A/P Invoice
   Copy from an open Purchase Order (vendor + lines come from it) or a direct invoice.
   Posting:
     * Stock   : + Quantity into the line's warehouse (Inventory items only)
     * Account : Payment Type Cash / Card / UPI -> that account - DocTotal (money paid out)
                 and the vendor's BP Account (BP Master) + DocTotal (what was bought from the vendor)
                 (old invoices with Payment Type "Credit" only moved the vendor BP Account)
     * BP      : direct invoice only: + DocTotal on TotalPOAmount ("PO Amount")
                 (a copied PO already counted it)
     * Base PO : Status L (closed) + TargetPIEntry
     * Journal : one auto Journal Entry (Origin PI)
   Cancel reverses everything (refused when the stock has already been sold) and re-opens the PO.
   ========================================================================= */

IF OBJECT_ID('dbo.WJCRM_SP_PI_List', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_PI_List;
GO
CREATE PROCEDURE dbo.WJCRM_SP_PI_List
  @Search   NVARCHAR(100) = '',
  @FromDate DATE = NULL,
  @ToDate   DATE = NULL,
  @Status   CHAR(1) = ''
AS
BEGIN
  SET NOCOUNT ON;
  SELECT h.DocEntry, h.DocNum, h.DocDate, h.CardCode, h.CardName, h.PayType, h.AcctCode,
         h.SubTotal, h.Discount, h.RoundOff, h.DocTotal, h.Status, h.CreatedBy, h.CreatedOn,
         h.BasePOEntry, p.DocNum AS BasePONum,
         (SELECT COUNT(*) FROM dbo.WJCRM_PCH1 l WHERE l.DocEntry = h.DocEntry) AS LineCount
  FROM dbo.WJCRM_OPCH h
  LEFT JOIN dbo.WJCRM_OPOR p ON p.DocEntry = h.BasePOEntry
  WHERE (@Search = '' OR CAST(h.DocNum AS NVARCHAR(20)) = @Search OR h.CardCode LIKE '%' + @Search + '%'
         OR h.CardName LIKE '%' + @Search + '%')
    AND (@FromDate IS NULL OR h.DocDate >= @FromDate)
    AND (@ToDate IS NULL OR h.DocDate <= @ToDate)
    AND (@Status = '' OR h.Status = @Status)
  ORDER BY h.DocEntry DESC;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_PI_Get', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_PI_Get;
GO
CREATE PROCEDURE dbo.WJCRM_SP_PI_Get
  @DocEntry INT
AS
BEGIN
  SET NOCOUNT ON;
  SELECT h.*, a.AcctName, bp.AcctName AS BPAcctName, p.DocNum AS BasePONum,
         (SELECT TOP 1 j.JournalId FROM dbo.WJCRM_OJDT j WHERE j.Origin = 'PI' AND j.BaseEntry = h.DocEntry ORDER BY j.JournalId) AS JournalId
  FROM dbo.WJCRM_OPCH h
  LEFT JOIN dbo.WJCRM_OACT a ON a.AcctCode = h.AcctCode
  LEFT JOIN dbo.WJCRM_OACT bp ON bp.AcctCode = h.BPAcctCode
  LEFT JOIN dbo.WJCRM_OPOR p ON p.DocEntry = h.BasePOEntry
  WHERE h.DocEntry = @DocEntry;

  SELECT l.LineNum, l.ItemCode, l.ItemName, l.WhsCode, w.WhsName, l.Quantity, l.Price, l.LineTotal, i.InvntItem
  FROM dbo.WJCRM_PCH1 l
  LEFT JOIN dbo.WJCRM_OWHS w ON w.WhsCode = l.WhsCode
  LEFT JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode
  WHERE l.DocEntry = @DocEntry ORDER BY l.LineNum;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_PI_NextNum', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_PI_NextNum;
GO
CREATE PROCEDURE dbo.WJCRM_SP_PI_NextNum
AS
BEGIN
  SET NOCOUNT ON;
  SELECT ISNULL(MAX(DocNum), 1000) + 1 AS NextNum FROM dbo.WJCRM_OPCH;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_PI_Add', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_PI_Add;
GO
CREATE PROCEDURE dbo.WJCRM_SP_PI_Add
  @DocDate     DATE,
  @BasePOEntry INT = NULL,           -- copy from this open Purchase Order (vendor + lines come from it)
  @CardCode    NVARCHAR(30) = NULL,
  @PayType     NVARCHAR(10),         -- Cash / Card / UPI
  @AcctCode    NVARCHAR(30) = NULL,  -- account of that payment type
  @Remarks     NVARCHAR(500) = NULL,
  @Discount    DECIMAL(19,2) = 0,
  @RoundOff    DECIMAL(19,2) = 0,
  @Lines       NVARCHAR(MAX) = '[]', -- JSON (direct invoice): [{ "itemCode", "whsCode", "quantity", "price" }]
  @ActionBy    NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;

  IF @BasePOEntry IS NOT NULL
  BEGIN
    DECLARE @POStatus CHAR(1), @POStock CHAR(1);
    SELECT @POStatus = Status, @POStock = StockPosted, @CardCode = CardCode FROM dbo.WJCRM_OPOR WHERE DocEntry = @BasePOEntry;
    IF @POStatus IS NULL THROW 50500, 'Purchase Order not found.', 1;
    IF @POStatus <> 'O' THROW 50501, 'The Purchase Order is not open - it may already be invoiced or cancelled.', 1;
    IF @POStock = 'Y' THROW 50502, 'This Purchase Order was added before Purchase Invoice was introduced - its stock is already in, so it cannot be invoiced.', 1;
  END

  DECLARE @CardName NVARCHAR(200);
  SELECT @CardName = CardName FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode AND Active = 'Y';
  IF @CardName IS NULL THROW 50503, 'Vendor code is not valid or inactive.', 1;

  EXEC dbo.WJCRM_SP_Purch_PayAcct @CardCode = @CardCode, @PayType = @PayType, @AcctCode = @AcctCode OUTPUT;

  -- The vendor's BP Account (BP Master), when it has one.
  DECLARE @BPAcct NVARCHAR(30) = NULL;
  SELECT @BPAcct = b.AcctCode FROM dbo.WJCRM_OCRD b
  INNER JOIN dbo.WJCRM_OACT a ON a.AcctCode = b.AcctCode AND a.IsVendor = 'Y' AND a.Active = 'Y'
  WHERE b.CardCode = @CardCode;

  DECLARE @L TABLE (LineNum INT IDENTITY(0,1), ItemCode NVARCHAR(50), WhsCode NVARCHAR(20),
                    Quantity DECIMAL(19,4), Price DECIMAL(19,4), ItemName NVARCHAR(200), LineTotal DECIMAL(19,2),
                    InvntItem CHAR(1));
  IF @BasePOEntry IS NOT NULL
    INSERT INTO @L (ItemCode, WhsCode, Quantity, Price)
    SELECT ItemCode, WhsCode, Quantity, Price FROM dbo.WJCRM_POR1 WHERE DocEntry = @BasePOEntry ORDER BY LineNum;
  ELSE
    INSERT INTO @L (ItemCode, WhsCode, Quantity, Price)
    SELECT itemCode, whsCode, quantity, price
    FROM OPENJSON(ISNULL(@Lines, '[]')) WITH (itemCode NVARCHAR(50) '$.itemCode', whsCode NVARCHAR(20) '$.whsCode',
                                             quantity DECIMAL(19,4) '$.quantity', price DECIMAL(19,4) '$.price')
    WHERE ISNULL(itemCode, '') <> '';

  IF NOT EXISTS (SELECT 1 FROM @L) THROW 50504, 'Add at least one item line.', 1;
  IF EXISTS (SELECT 1 FROM @L WHERE ISNULL(Quantity, 0) <= 0 OR ISNULL(Price, 0) < 0)
    THROW 50505, 'Quantity must be greater than zero and price cannot be negative.', 1;

  -- Copied lines were checked on the PO; direct lines must be active Purchase / Service items.
  UPDATE l SET ItemName = i.ItemName, LineTotal = ROUND(l.Quantity * l.Price, 2), InvntItem = i.InvntItem
  FROM @L l INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode
    AND (@BasePOEntry IS NOT NULL
         OR (i.Active = 'Y' AND (i.PrchseItem = 'Y' OR (i.SellItem = 'N' AND i.PrchseItem = 'N' AND i.InvntItem = 'N'))));
  IF EXISTS (SELECT 1 FROM @L WHERE ItemName IS NULL)
    THROW 50506, 'One or more items are not valid, inactive or not a Purchase / Service item.', 1;
  IF EXISTS (SELECT 1 FROM @L l WHERE NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OWHS w WHERE w.WhsCode = l.WhsCode))
    THROW 50507, 'Select a valid warehouse on every line.', 1;

  DECLARE @SubTotal DECIMAL(19,2) = (SELECT SUM(LineTotal) FROM @L);
  DECLARE @DocTotal DECIMAL(19,2) = @SubTotal - ISNULL(@Discount, 0) + ISNULL(@RoundOff, 0);
  IF @DocTotal < 0 THROW 50508, 'Discount cannot be more than the total.', 1;

  DECLARE @DocEntry INT, @DocNum INT, @Memo NVARCHAR(300);
  BEGIN TRY
  BEGIN TRAN;
    IF @BasePOEntry IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OPOR WITH (UPDLOCK, HOLDLOCK) WHERE DocEntry = @BasePOEntry AND Status = 'O')
      THROW 50501, 'The Purchase Order is not open - it may already be invoiced or cancelled.', 1;

    SELECT @DocNum = ISNULL(MAX(DocNum), 1000) + 1 FROM dbo.WJCRM_OPCH WITH (UPDLOCK, HOLDLOCK);
    SET @Memo = N'Purchase Invoice ' + CAST(@DocNum AS NVARCHAR(20)) + N' - ' + @CardName;

    INSERT INTO dbo.WJCRM_OPCH (DocNum, DocDate, BasePOEntry, CardCode, CardName, PayType, AcctCode, Remarks,
                                SubTotal, Discount, RoundOff, DocTotal, BPAcctCode, BPAmount, Status, CreatedBy)
    VALUES (@DocNum, @DocDate, @BasePOEntry, @CardCode, @CardName, @PayType, @AcctCode, @Remarks,
            @SubTotal, ISNULL(@Discount, 0), ISNULL(@RoundOff, 0), @DocTotal, @BPAcct,
            CASE WHEN @BPAcct IS NULL THEN 0 ELSE @DocTotal END, 'O', @ActionBy);
    SET @DocEntry = SCOPE_IDENTITY();

    INSERT INTO dbo.WJCRM_PCH1 (DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, Price, LineTotal)
    SELECT @DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, Price, LineTotal FROM @L;

    -- Stock IN (inventory items only)
    MERGE dbo.WJCRM_OITW AS t
    USING (SELECT ItemCode, WhsCode, SUM(Quantity) AS Qty FROM @L WHERE InvntItem = 'Y' GROUP BY ItemCode, WhsCode) AS s
      ON t.ItemCode = s.ItemCode AND t.WhsCode = s.WhsCode
    WHEN MATCHED THEN UPDATE SET OnHand = t.OnHand + s.Qty
    WHEN NOT MATCHED THEN INSERT (ItemCode, WhsCode, OnHand) VALUES (s.ItemCode, s.WhsCode, s.Qty);

    INSERT INTO dbo.WJCRM_OINM (TransType, DocEntry, DocNum, ItemCode, WhsCode, InQty, Price, CreatedBy)
    SELECT 'PI', @DocEntry, @DocNum, ItemCode, WhsCode, Quantity, Price, @ActionBy FROM @L WHERE InvntItem = 'Y';

    -- Paid out of the Cash / Card / UPI account (-) ...
    UPDATE dbo.WJCRM_OACT SET Balance = Balance - @DocTotal WHERE AcctCode = @AcctCode;
    INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
    VALUES ('PI', @DocEntry, @DocNum, @AcctCode, @DocTotal, @Memo + N' (paid by ' + @PayType + N')', @ActionBy);
    -- ... and added to the vendor's BP Account (+)
    IF @BPAcct IS NOT NULL
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance + @DocTotal WHERE AcctCode = @BPAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
      VALUES ('PI', @DocEntry, @DocNum, @BPAcct, @DocTotal, @Memo, @ActionBy);
    END

    IF @BasePOEntry IS NULL
      UPDATE dbo.WJCRM_OCRD SET TotalPOAmount = TotalPOAmount + @DocTotal WHERE CardCode = @CardCode;
    ELSE
      UPDATE dbo.WJCRM_OPOR SET Status = 'L', TargetPIEntry = @DocEntry WHERE DocEntry = @BasePOEntry;

    EXEC dbo.WJCRM_SP_JE_Link @Origin = 'PI', @DocEntry = @DocEntry, @DocNum = @DocNum, @RefDate = @DocDate,
         @Remarks = @Memo, @ActionBy = @ActionBy;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH

  SELECT @DocEntry AS DocEntry, @DocNum AS DocNum, @DocTotal AS DocTotal;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_PI_Cancel', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_PI_Cancel;
GO
CREATE PROCEDURE dbo.WJCRM_SP_PI_Cancel
  @DocEntry INT,
  @ActionBy NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;

  BEGIN TRY
  BEGIN TRAN;
    DECLARE @DocNum INT, @CardCode NVARCHAR(30), @PayType NVARCHAR(10), @AcctCode NVARCHAR(30),
            @DocTotal DECIMAL(19,2), @Status CHAR(1), @BasePO INT, @Memo NVARCHAR(300),
            @BPAcct NVARCHAR(30), @BPAmt DECIMAL(19,2);
    SELECT @DocNum = DocNum, @CardCode = CardCode, @PayType = PayType, @AcctCode = AcctCode,
           @DocTotal = DocTotal, @Status = Status, @BasePO = BasePOEntry, @BPAcct = BPAcctCode, @BPAmt = BPAmount
    FROM dbo.WJCRM_OPCH WITH (UPDLOCK) WHERE DocEntry = @DocEntry;

    IF @DocNum IS NULL THROW 50510, 'Purchase Invoice not found.', 1;
    IF @Status <> 'O' THROW 50511, 'Purchase Invoice is already cancelled.', 1;
    SET @Memo = N'Purchase Invoice ' + CAST(@DocNum AS NVARCHAR(20)) + N' cancelled';

    IF EXISTS (
      SELECT 1 FROM (SELECT l.ItemCode, l.WhsCode, SUM(l.Quantity) AS Qty FROM dbo.WJCRM_PCH1 l
                     INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.InvntItem = 'Y'
                     WHERE l.DocEntry = @DocEntry GROUP BY l.ItemCode, l.WhsCode) l
      LEFT JOIN dbo.WJCRM_OITW s WITH (UPDLOCK) ON s.ItemCode = l.ItemCode AND s.WhsCode = l.WhsCode
      WHERE ISNULL(s.OnHand, 0) < l.Qty)
      THROW 50512, 'Cannot cancel - part of this stock has already been sold.', 1;

    UPDATE s SET OnHand = s.OnHand - l.Qty
    FROM dbo.WJCRM_OITW s
    INNER JOIN (SELECT l.ItemCode, l.WhsCode, SUM(l.Quantity) AS Qty FROM dbo.WJCRM_PCH1 l
                INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.InvntItem = 'Y'
                WHERE l.DocEntry = @DocEntry GROUP BY l.ItemCode, l.WhsCode) l
      ON s.ItemCode = l.ItemCode AND s.WhsCode = l.WhsCode;

    INSERT INTO dbo.WJCRM_OINM (TransType, DocEntry, DocNum, ItemCode, WhsCode, OutQty, Price, CreatedBy)
    SELECT 'PI-CANCEL', @DocEntry, @DocNum, l.ItemCode, l.WhsCode, l.Quantity, l.Price, @ActionBy
    FROM dbo.WJCRM_PCH1 l INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.InvntItem = 'Y'
    WHERE l.DocEntry = @DocEntry;

    IF @PayType = 'Credit'
    BEGIN
      -- Old "Credit" invoices only added to the vendor BP Account (stored as AcctCode).
      UPDATE dbo.WJCRM_OACT SET Balance = Balance - @DocTotal WHERE AcctCode = @AcctCode;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
      VALUES ('PI-CANCEL', @DocEntry, @DocNum, @AcctCode, @DocTotal, @Memo, @ActionBy);
    END
    ELSE
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance + @DocTotal WHERE AcctCode = @AcctCode;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
      VALUES ('PI-CANCEL', @DocEntry, @DocNum, @AcctCode, @DocTotal, @Memo, @ActionBy);
      IF @BPAmt > 0
      BEGIN
        UPDATE dbo.WJCRM_OACT SET Balance = Balance - @BPAmt WHERE AcctCode = @BPAcct;
        INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
        VALUES ('PI-CANCEL', @DocEntry, @DocNum, @BPAcct, @BPAmt, @Memo, @ActionBy);
      END
    END

    IF @BasePO IS NULL
      UPDATE dbo.WJCRM_OCRD SET TotalPOAmount = TotalPOAmount - @DocTotal WHERE CardCode = @CardCode;
    ELSE
      UPDATE dbo.WJCRM_OPOR SET Status = 'O', TargetPIEntry = NULL WHERE DocEntry = @BasePO AND Status = 'L';

    UPDATE dbo.WJCRM_OPCH SET Status = 'C', CancelledBy = @ActionBy, CancelledOn = GETDATE() WHERE DocEntry = @DocEntry;

    EXEC dbo.WJCRM_SP_JE_Link @Origin = 'PI', @DocEntry = @DocEntry, @DocNum = @DocNum, @RefDate = NULL,
         @Remarks = @Memo, @ActionBy = @ActionBy;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH

  SELECT @DocEntry AS DocEntry, @DocNum AS DocNum;
END
GO
