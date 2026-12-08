/* =========================================================================
   WJCRM - 008 Stored procedures: Sales Invoice (OINV / INV1)
   Copy from an open Sales Order (full copy: customer + lines come from it),
   or a direct invoice with its own lines.
   Posting an invoice:
     * Stock   : - Quantity from the line's warehouse (blocked if not enough)
     * Advance : the base SO's UPI + Cash + Card advance is carried over (already posted on the SO)
     * Account : UPI account + UPI Amount, Cash account + Cash Amount (Debit)
     * Balance = DocTotal - Advance - UPI Amount - Cash Amount
     * BP      : the customer's BP Account (BP Master) - DocTotal (Credit); Cash / Card / UPI + what is received
     * BP      : direct invoice only: + DocTotal on TotalSOAmount (a copied SO already counted it)
     * Base SO : Status L (closed) + TargetInvEntry
     * Journal : one auto Journal Entry per posting (Origin INV)
   Only Inventory items move stock; Service items do not.
   Cancelling reverses stock and this invoice's payments and re-opens the SO.
   ========================================================================= */

IF OBJECT_ID('dbo.WJCRM_SP_INV_List', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_INV_List;
GO
CREATE PROCEDURE dbo.WJCRM_SP_INV_List
  @Search   NVARCHAR(100) = '',
  @FromDate DATE = NULL,
  @ToDate   DATE = NULL,
  @Status   CHAR(1) = ''
AS
BEGIN
  SET NOCOUNT ON;
  SELECT h.DocEntry, h.DocNum, h.DocDate, h.BaseSOEntry, s.DocNum AS BaseSONum, h.CardCode, h.CustomerName, h.Mobile,
         h.SubTotal, h.Discount, h.RoundOff, h.DocTotal, h.AdvanceAmount, h.UPIAmount, h.CashAmount, h.CardAmount, h.Balance,
         h.Status, h.CreatedBy, h.CreatedOn,
         (SELECT COUNT(*) FROM dbo.WJCRM_INV1 l WHERE l.DocEntry = h.DocEntry) AS LineCount
  FROM dbo.WJCRM_OINV h
  LEFT JOIN dbo.WJCRM_ORDR s ON s.DocEntry = h.BaseSOEntry
  WHERE (@Search = '' OR CAST(h.DocNum AS NVARCHAR(20)) = @Search OR h.CustomerName LIKE '%' + @Search + '%'
         OR h.Mobile LIKE '%' + @Search + '%' OR h.CardCode LIKE '%' + @Search + '%')
    AND (@FromDate IS NULL OR h.DocDate >= @FromDate)
    AND (@ToDate IS NULL OR h.DocDate <= @ToDate)
    AND (@Status = '' OR h.Status = @Status)
  ORDER BY h.DocEntry DESC;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_INV_Get', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_INV_Get;
GO
CREATE PROCEDURE dbo.WJCRM_SP_INV_Get
  @DocEntry INT
AS
BEGIN
  SET NOCOUNT ON;
  SELECT h.*, u.AcctName AS UPIAcctName, c.AcctName AS CashAcctName, cd.AcctName AS CardAcctName, s.DocNum AS BaseSONum, bp.AcctName AS BPAcctName
  FROM dbo.WJCRM_OINV h
  LEFT JOIN dbo.WJCRM_OACT bp ON bp.AcctCode = h.BPAcctCode
  LEFT JOIN dbo.WJCRM_OACT u ON u.AcctCode = h.UPIAcctCode
  LEFT JOIN dbo.WJCRM_OACT c ON c.AcctCode = h.CashAcctCode
  LEFT JOIN dbo.WJCRM_OACT cd ON cd.AcctCode = h.CardAcctCode
  LEFT JOIN dbo.WJCRM_ORDR s ON s.DocEntry = h.BaseSOEntry
  WHERE h.DocEntry = @DocEntry;

  SELECT l.LineNum, l.ItemCode, l.ItemName, l.WhsCode, w.WhsName, l.Quantity, l.Price, l.LineTotal, i.InvntItem
  FROM dbo.WJCRM_INV1 l
  LEFT JOIN dbo.WJCRM_OWHS w ON w.WhsCode = l.WhsCode
  LEFT JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode
  WHERE l.DocEntry = @DocEntry ORDER BY l.LineNum;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_INV_NextNum', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_INV_NextNum;
GO
CREATE PROCEDURE dbo.WJCRM_SP_INV_NextNum
AS
BEGIN
  SET NOCOUNT ON;
  SELECT ISNULL(MAX(DocNum), 1000) + 1 AS NextNum FROM dbo.WJCRM_OINV;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_INV_Add', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_INV_Add;
GO
CREATE PROCEDURE dbo.WJCRM_SP_INV_Add
  @DocDate      DATE,
  @BaseSOEntry  INT = NULL,
  @CardCode     NVARCHAR(30) = NULL,
  @CustomerName NVARCHAR(200) = NULL,
  @Mobile       NVARCHAR(20) = NULL,
  @Remarks      NVARCHAR(500) = NULL,
  @Discount     DECIMAL(19,2) = 0,
  @RoundOff     DECIMAL(19,2) = 0,
  @UPIAcctCode  NVARCHAR(30) = NULL,
  @UPIAmount    DECIMAL(19,2) = 0,
  @UPIRefNo     NVARCHAR(50) = NULL,
  @CashAcctCode NVARCHAR(30) = NULL,
  @CashAmount   DECIMAL(19,2) = 0,
  @CardAcctCode NVARCHAR(30) = NULL,
  @CardAmount   DECIMAL(19,2) = 0,
  @Lines        NVARCHAR(MAX) = '[]',  -- JSON (direct invoice only): [{ "itemCode", "whsCode", "quantity", "price" }]
  @ActionBy     NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;

  IF @CardCode = '' SET @CardCode = NULL;
  IF @UPIAcctCode = '' SET @UPIAcctCode = NULL;
  IF @CashAcctCode = '' SET @CashAcctCode = NULL;
  IF @CardAcctCode = '' SET @CardAcctCode = NULL;
  SET @UPIAmount = ISNULL(@UPIAmount, 0);
  SET @CashAmount = ISNULL(@CashAmount, 0);
  SET @CardAmount = ISNULL(@CardAmount, 0);

  DECLARE @Advance DECIMAL(19,2) = 0;
  IF @BaseSOEntry IS NOT NULL
  BEGIN
    DECLARE @SOStatus CHAR(1), @SOStock CHAR(1);
    SELECT @SOStatus = Status, @SOStock = StockPosted FROM dbo.WJCRM_ORDR WHERE DocEntry = @BaseSOEntry;
    IF @SOStatus IS NULL THROW 50400, 'Sales Order not found.', 1;
    IF @SOStatus <> 'O' THROW 50401, 'The Sales Order is not open - it may already be invoiced or cancelled.', 1;
    IF @SOStock = 'Y' THROW 50402, 'This Sales Order was added before invoicing was introduced - its stock is already out, so it cannot be invoiced.', 1;
    -- Full copy: customer and advance come from the Sales Order.
    SELECT @CardCode = CardCode, @CustomerName = CustomerName, @Mobile = ISNULL(NULLIF(@Mobile, ''), Mobile),
           @Advance = UPIAmount + CashAmount + CardAmount
    FROM dbo.WJCRM_ORDR WHERE DocEntry = @BaseSOEntry;
  END

  IF @CardCode IS NOT NULL
  BEGIN
    IF NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode AND Active = 'Y')
      THROW 50403, 'Customer code is not valid or inactive.', 1;
    IF ISNULL(@CustomerName, '') = ''
      SELECT @CustomerName = CardName FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode;
  END
  IF ISNULL(LTRIM(@CustomerName), '') = '' THROW 50404, 'Customer name is required.', 1;

  IF @UPIAmount < 0 OR @CashAmount < 0 OR @CardAmount < 0 THROW 50405, 'Payment amounts cannot be negative.', 1;
  IF @UPIAmount > 0 AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @UPIAcctCode AND IsUPI = 'Y' AND Active = 'Y')
    THROW 50406, 'Select a valid UPI account for the UPI amount.', 1;
  IF @CashAmount > 0 AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @CashAcctCode AND IsCash = 'Y' AND Active = 'Y')
    THROW 50407, 'Select a valid Cash account for the cash amount.', 1;
  IF @CardAmount > 0 AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @CardAcctCode AND IsCard = 'Y' AND Active = 'Y')
    THROW 50407, 'Select a valid Card account for the card amount.', 1;

  DECLARE @L TABLE (LineNum INT IDENTITY(0,1), ItemCode NVARCHAR(50), WhsCode NVARCHAR(20),
                    Quantity DECIMAL(19,4), Price DECIMAL(19,4), ItemName NVARCHAR(200), LineTotal DECIMAL(19,2),
                    InvntItem CHAR(1));
  IF @BaseSOEntry IS NOT NULL
    INSERT INTO @L (ItemCode, WhsCode, Quantity, Price)
    SELECT ItemCode, WhsCode, Quantity, Price FROM dbo.WJCRM_RDR1 WHERE DocEntry = @BaseSOEntry ORDER BY LineNum;
  ELSE
    INSERT INTO @L (ItemCode, WhsCode, Quantity, Price)
    SELECT itemCode, whsCode, quantity, price
    FROM OPENJSON(@Lines) WITH (itemCode NVARCHAR(50) '$.itemCode', whsCode NVARCHAR(20) '$.whsCode',
                                quantity DECIMAL(19,4) '$.quantity', price DECIMAL(19,4) '$.price')
    WHERE ISNULL(itemCode, '') <> '';

  IF NOT EXISTS (SELECT 1 FROM @L) THROW 50408, 'Add at least one item line.', 1;
  IF EXISTS (SELECT 1 FROM @L WHERE ISNULL(Quantity, 0) <= 0 OR ISNULL(Price, 0) < 0)
    THROW 50409, 'Quantity must be greater than zero and price cannot be negative.', 1;

  UPDATE l SET ItemName = i.ItemName, LineTotal = ROUND(l.Quantity * l.Price, 2), InvntItem = i.InvntItem
  FROM @L l INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode;
  IF EXISTS (SELECT 1 FROM @L WHERE ItemName IS NULL) THROW 50410, 'One or more item codes are not valid.', 1;
  IF EXISTS (SELECT 1 FROM @L l WHERE NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OWHS w WHERE w.WhsCode = l.WhsCode))
    THROW 50411, 'Select a valid warehouse on every line.', 1;

  DECLARE @SubTotal DECIMAL(19,2) = (SELECT SUM(LineTotal) FROM @L);
  DECLARE @DocTotal DECIMAL(19,2) = @SubTotal - ISNULL(@Discount, 0) + ISNULL(@RoundOff, 0);
  IF @DocTotal < 0 THROW 50412, 'Discount cannot be more than the total.', 1;
  DECLARE @Balance DECIMAL(19,2) = @DocTotal - @Advance - @UPIAmount - @CashAmount - @CardAmount;
  IF @Balance < 0 THROW 50413, 'Advance + UPI + Cash + Card is more than the invoice total.', 1;

  -- The sale goes to the customer's BP Account: - DocTotal (only when BP Master has one).
  DECLARE @BPAcct NVARCHAR(30) = NULL, @BPAmt DECIMAL(19,2) = 0;
  IF @CardCode IS NOT NULL AND @DocTotal > 0
    SELECT @BPAcct = b.AcctCode FROM dbo.WJCRM_OCRD b
    INNER JOIN dbo.WJCRM_OACT a ON a.AcctCode = b.AcctCode AND a.IsVendor = 'Y' AND a.Active = 'Y'
    WHERE b.CardCode = @CardCode;
  IF @BPAcct IS NOT NULL SET @BPAmt = @DocTotal;

  DECLARE @DocEntry INT, @DocNum INT, @Short NVARCHAR(400);
  BEGIN TRY
  BEGIN TRAN;
    IF @BaseSOEntry IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_ORDR WITH (UPDLOCK, HOLDLOCK) WHERE DocEntry = @BaseSOEntry AND Status = 'O')
      THROW 50401, 'The Sales Order is not open - it may already be invoiced or cancelled.', 1;

    -- Stock check (locked so two invoices can't oversell the same stock).
    SELECT TOP 1 @Short = l.ItemCode + ' in ' + l.WhsCode + ' (available ' +
                 CAST(CAST(ISNULL(s.OnHand, 0) AS DECIMAL(19,2)) AS NVARCHAR(30)) + ')'
    FROM (SELECT ItemCode, WhsCode, SUM(Quantity) AS Qty FROM @L WHERE InvntItem = 'Y' GROUP BY ItemCode, WhsCode) l
    LEFT JOIN dbo.WJCRM_OITW s WITH (UPDLOCK, HOLDLOCK) ON s.ItemCode = l.ItemCode AND s.WhsCode = l.WhsCode
    WHERE ISNULL(s.OnHand, 0) < l.Qty;
    IF @Short IS NOT NULL
    BEGIN
      SET @Short = N'Not enough stock for ' + @Short + '.';
      THROW 50414, @Short, 1;
    END

    SELECT @DocNum = ISNULL(MAX(DocNum), 1000) + 1 FROM dbo.WJCRM_OINV WITH (UPDLOCK, HOLDLOCK);

    INSERT INTO dbo.WJCRM_OINV (DocNum, DocDate, BaseSOEntry, CardCode, CustomerName, Mobile, Remarks, SubTotal, Discount,
                                RoundOff, DocTotal, AdvanceAmount, UPIAcctCode, UPIAmount, UPIRefNo, CashAcctCode, CashAmount, CardAcctCode, CardAmount,
                                Balance, BPAcctCode, BPAmount, Status, CreatedBy)
    VALUES (@DocNum, @DocDate, @BaseSOEntry, @CardCode, @CustomerName, @Mobile, @Remarks, @SubTotal, ISNULL(@Discount, 0),
            ISNULL(@RoundOff, 0), @DocTotal, @Advance, CASE WHEN @UPIAmount > 0 THEN @UPIAcctCode END, @UPIAmount, @UPIRefNo,
            CASE WHEN @CashAmount > 0 THEN @CashAcctCode END, @CashAmount,
            CASE WHEN @CardAmount > 0 THEN @CardAcctCode END, @CardAmount, @Balance, @BPAcct, @BPAmt, 'O', @ActionBy);
    SET @DocEntry = SCOPE_IDENTITY();

    INSERT INTO dbo.WJCRM_INV1 (DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, Price, LineTotal)
    SELECT @DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, Price, LineTotal FROM @L;

    -- Stock OUT
    UPDATE s SET OnHand = s.OnHand - l.Qty
    FROM dbo.WJCRM_OITW s
    INNER JOIN (SELECT ItemCode, WhsCode, SUM(Quantity) AS Qty FROM @L WHERE InvntItem = 'Y' GROUP BY ItemCode, WhsCode) l
      ON s.ItemCode = l.ItemCode AND s.WhsCode = l.WhsCode;

    INSERT INTO dbo.WJCRM_OINM (TransType, DocEntry, DocNum, ItemCode, WhsCode, OutQty, Price, CreatedBy)
    SELECT 'INV', @DocEntry, @DocNum, ItemCode, WhsCode, Quantity, Price, @ActionBy FROM @L WHERE InvntItem = 'Y';

    IF @UPIAmount > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance + @UPIAmount WHERE AcctCode = @UPIAcctCode;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
      VALUES ('INV', @DocEntry, @DocNum, @UPIAcctCode, @UPIAmount,
              'INV ' + CAST(@DocNum AS NVARCHAR(20)) + ' UPI ' + ISNULL(@UPIRefNo, ''), @ActionBy);
    END
    IF @CashAmount > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance + @CashAmount WHERE AcctCode = @CashAcctCode;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
      VALUES ('INV', @DocEntry, @DocNum, @CashAcctCode, @CashAmount, 'INV ' + CAST(@DocNum AS NVARCHAR(20)) + ' Cash', @ActionBy);
    END
    IF @CardAmount > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance + @CardAmount WHERE AcctCode = @CardAcctCode;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
      VALUES ('INV', @DocEntry, @DocNum, @CardAcctCode, @CardAmount, 'INV ' + CAST(@DocNum AS NVARCHAR(20)) + ' Card', @ActionBy);
    END
    IF @BPAmt > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance - @BPAmt WHERE AcctCode = @BPAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
      VALUES ('INV', @DocEntry, @DocNum, @BPAcct, @BPAmt, 'INV ' + CAST(@DocNum AS NVARCHAR(20)) + ' - ' + @CustomerName, @ActionBy);
    END

    IF @BaseSOEntry IS NOT NULL
      UPDATE dbo.WJCRM_ORDR SET Status = 'L', TargetInvEntry = @DocEntry WHERE DocEntry = @BaseSOEntry;
    ELSE IF @CardCode IS NOT NULL
      UPDATE dbo.WJCRM_OCRD SET TotalSOAmount = TotalSOAmount + @DocTotal WHERE CardCode = @CardCode;

    EXEC dbo.WJCRM_SP_JE_Link @Origin = 'INV', @DocEntry = @DocEntry, @DocNum = @DocNum, @RefDate = @DocDate,
         @Remarks = N'Sales Invoice', @ActionBy = @ActionBy;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH

  SELECT @DocEntry AS DocEntry, @DocNum AS DocNum, @DocTotal AS DocTotal, @Balance AS Balance;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_INV_Cancel', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_INV_Cancel;
GO
CREATE PROCEDURE dbo.WJCRM_SP_INV_Cancel
  @DocEntry INT,
  @ActionBy NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;

  BEGIN TRY
  BEGIN TRAN;
    DECLARE @DocNum INT, @Status CHAR(1), @BaseSO INT, @CardCode NVARCHAR(30), @DocTotal DECIMAL(19,2),
            @UPIAcct NVARCHAR(30), @UPIAmt DECIMAL(19,2), @CashAcct NVARCHAR(30), @CashAmt DECIMAL(19,2), @CardAcct NVARCHAR(30), @CardAmt DECIMAL(19,2),
            @BPAcct NVARCHAR(30), @BPAmt DECIMAL(19,2);
    SELECT @DocNum = DocNum, @Status = Status, @BaseSO = BaseSOEntry, @CardCode = CardCode, @DocTotal = DocTotal,
           @UPIAcct = UPIAcctCode, @UPIAmt = UPIAmount, @CashAcct = CashAcctCode, @CashAmt = CashAmount, @CardAcct = CardAcctCode, @CardAmt = CardAmount,
           @BPAcct = BPAcctCode, @BPAmt = BPAmount
    FROM dbo.WJCRM_OINV WITH (UPDLOCK) WHERE DocEntry = @DocEntry;

    IF @DocNum IS NULL THROW 50420, 'Sales Invoice not found.', 1;
    IF @Status <> 'O' THROW 50421, 'Sales Invoice is already cancelled.', 1;

    -- Stock back IN
    MERGE dbo.WJCRM_OITW AS t
    USING (SELECT l.ItemCode, l.WhsCode, SUM(l.Quantity) AS Qty FROM dbo.WJCRM_INV1 l
           INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.InvntItem = 'Y'
           WHERE l.DocEntry = @DocEntry GROUP BY l.ItemCode, l.WhsCode) AS s
      ON t.ItemCode = s.ItemCode AND t.WhsCode = s.WhsCode
    WHEN MATCHED THEN UPDATE SET OnHand = t.OnHand + s.Qty
    WHEN NOT MATCHED THEN INSERT (ItemCode, WhsCode, OnHand) VALUES (s.ItemCode, s.WhsCode, s.Qty);

    INSERT INTO dbo.WJCRM_OINM (TransType, DocEntry, DocNum, ItemCode, WhsCode, InQty, Price, CreatedBy)
    SELECT 'INV-CANCEL', @DocEntry, @DocNum, l.ItemCode, l.WhsCode, l.Quantity, l.Price, @ActionBy
    FROM dbo.WJCRM_INV1 l INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.InvntItem = 'Y'
    WHERE l.DocEntry = @DocEntry;

    IF @UPIAmt > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance - @UPIAmt WHERE AcctCode = @UPIAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
      VALUES ('INV-CANCEL', @DocEntry, @DocNum, @UPIAcct, @UPIAmt, 'INV ' + CAST(@DocNum AS NVARCHAR(20)) + ' cancelled', @ActionBy);
    END
    IF @CashAmt > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance - @CashAmt WHERE AcctCode = @CashAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
      VALUES ('INV-CANCEL', @DocEntry, @DocNum, @CashAcct, @CashAmt, 'INV ' + CAST(@DocNum AS NVARCHAR(20)) + ' cancelled', @ActionBy);
    END
    IF @CardAmt > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance - @CardAmt WHERE AcctCode = @CardAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
      VALUES ('INV-CANCEL', @DocEntry, @DocNum, @CardAcct, @CardAmt, 'INV ' + CAST(@DocNum AS NVARCHAR(20)) + ' cancelled', @ActionBy);
    END

    IF @BPAmt > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance + @BPAmt WHERE AcctCode = @BPAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
      VALUES ('INV-CANCEL', @DocEntry, @DocNum, @BPAcct, @BPAmt, 'INV ' + CAST(@DocNum AS NVARCHAR(20)) + ' cancelled', @ActionBy);
    END

    -- The Sales Order goes back to open (its stock is committed again, its advance stays).
    IF @BaseSO IS NOT NULL
      UPDATE dbo.WJCRM_ORDR SET Status = 'O', TargetInvEntry = NULL WHERE DocEntry = @BaseSO AND Status = 'L';
    ELSE IF @CardCode IS NOT NULL
      UPDATE dbo.WJCRM_OCRD SET TotalSOAmount = TotalSOAmount - @DocTotal WHERE CardCode = @CardCode;

    UPDATE dbo.WJCRM_OINV SET Status = 'C', CancelledBy = @ActionBy, CancelledOn = GETDATE() WHERE DocEntry = @DocEntry;

    EXEC dbo.WJCRM_SP_JE_Link @Origin = 'INV', @DocEntry = @DocEntry, @DocNum = @DocNum, @RefDate = NULL,
         @Remarks = N'Sales Invoice cancelled', @ActionBy = @ActionBy;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH

  SELECT @DocEntry AS DocEntry, @DocNum AS DocNum;
END
GO

/*
 * Edit an open Sales Invoice: the old stock goes back in and the old UPI / Cash is reversed
 * (INV-EDIT), then the new lines are stock-checked and posted like WJCRM_SP_INV_Add.
 * The Sales Order link and its advance stay as they are; the lines always come from @Lines.
 */
IF OBJECT_ID('dbo.WJCRM_SP_INV_Update', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_INV_Update;
GO
CREATE PROCEDURE dbo.WJCRM_SP_INV_Update
  @DocEntry     INT,
  @DocDate      DATE,
  @CardCode     NVARCHAR(30) = NULL,
  @CustomerName NVARCHAR(200) = NULL,
  @Mobile       NVARCHAR(20) = NULL,
  @Remarks      NVARCHAR(500) = NULL,
  @Discount     DECIMAL(19,2) = 0,
  @RoundOff     DECIMAL(19,2) = 0,
  @UPIAcctCode  NVARCHAR(30) = NULL,
  @UPIAmount    DECIMAL(19,2) = 0,
  @UPIRefNo     NVARCHAR(50) = NULL,
  @CashAcctCode NVARCHAR(30) = NULL,
  @CashAmount   DECIMAL(19,2) = 0,
  @CardAcctCode NVARCHAR(30) = NULL,
  @CardAmount   DECIMAL(19,2) = 0,
  @Lines        NVARCHAR(MAX),        -- JSON: [{ "itemCode", "whsCode", "quantity", "price" }]
  @ActionBy     NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;

  IF @CardCode = '' SET @CardCode = NULL;
  IF @UPIAcctCode = '' SET @UPIAcctCode = NULL;
  IF @CashAcctCode = '' SET @CashAcctCode = NULL;
  IF @CardAcctCode = '' SET @CardAcctCode = NULL;
  SET @UPIAmount = ISNULL(@UPIAmount, 0);
  SET @CashAmount = ISNULL(@CashAmount, 0);
  SET @CardAmount = ISNULL(@CardAmount, 0);

  IF @CardCode IS NOT NULL
  BEGIN
    IF NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode AND Active = 'Y')
      THROW 50403, 'Customer code is not valid or inactive.', 1;
    IF ISNULL(@CustomerName, '') = ''
      SELECT @CustomerName = CardName FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode;
  END
  IF ISNULL(LTRIM(@CustomerName), '') = '' THROW 50404, 'Customer name is required.', 1;

  IF @UPIAmount < 0 OR @CashAmount < 0 OR @CardAmount < 0 THROW 50405, 'Payment amounts cannot be negative.', 1;
  IF @UPIAmount > 0 AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @UPIAcctCode AND IsUPI = 'Y' AND Active = 'Y')
    THROW 50406, 'Select a valid UPI account for the UPI amount.', 1;
  IF @CashAmount > 0 AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @CashAcctCode AND IsCash = 'Y' AND Active = 'Y')
    THROW 50407, 'Select a valid Cash account for the cash amount.', 1;
  IF @CardAmount > 0 AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @CardAcctCode AND IsCard = 'Y' AND Active = 'Y')
    THROW 50407, 'Select a valid Card account for the card amount.', 1;

  DECLARE @L TABLE (LineNum INT IDENTITY(0,1), ItemCode NVARCHAR(50), WhsCode NVARCHAR(20),
                    Quantity DECIMAL(19,4), Price DECIMAL(19,4), ItemName NVARCHAR(200), LineTotal DECIMAL(19,2),
                    InvntItem CHAR(1));
  INSERT INTO @L (ItemCode, WhsCode, Quantity, Price)
  SELECT itemCode, whsCode, quantity, price
  FROM OPENJSON(@Lines) WITH (itemCode NVARCHAR(50) '$.itemCode', whsCode NVARCHAR(20) '$.whsCode',
                              quantity DECIMAL(19,4) '$.quantity', price DECIMAL(19,4) '$.price')
  WHERE ISNULL(itemCode, '') <> '';

  IF NOT EXISTS (SELECT 1 FROM @L) THROW 50408, 'Add at least one item line.', 1;
  IF EXISTS (SELECT 1 FROM @L WHERE ISNULL(Quantity, 0) <= 0 OR ISNULL(Price, 0) < 0)
    THROW 50409, 'Quantity must be greater than zero and price cannot be negative.', 1;

  UPDATE l SET ItemName = i.ItemName, LineTotal = ROUND(l.Quantity * l.Price, 2), InvntItem = i.InvntItem
  FROM @L l INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode;
  IF EXISTS (SELECT 1 FROM @L WHERE ItemName IS NULL) THROW 50410, 'One or more item codes are not valid.', 1;
  IF EXISTS (SELECT 1 FROM @L l WHERE NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OWHS w WHERE w.WhsCode = l.WhsCode))
    THROW 50411, 'Select a valid warehouse on every line.', 1;

  DECLARE @DocNum INT, @Status CHAR(1), @Advance DECIMAL(19,2),
          @UPIAcct NVARCHAR(30), @UPIAmt DECIMAL(19,2), @CashAcct NVARCHAR(30), @CashAmt DECIMAL(19,2), @CardAcct NVARCHAR(30), @CardAmt DECIMAL(19,2),
          @SubTotal DECIMAL(19,2), @DocTotal DECIMAL(19,2), @Balance DECIMAL(19,2), @Short NVARCHAR(400),
          @BaseSO INT, @OldCard NVARCHAR(30), @OldTotal DECIMAL(19,2), @OldBPAcct NVARCHAR(30), @OldBPAmt DECIMAL(19,2),
          @BPAcct NVARCHAR(30), @BPAmt DECIMAL(19,2) = 0;
  BEGIN TRY
  BEGIN TRAN;
    SELECT @DocNum = DocNum, @Status = Status, @Advance = AdvanceAmount,
           @UPIAcct = UPIAcctCode, @UPIAmt = UPIAmount, @CashAcct = CashAcctCode, @CashAmt = CashAmount, @CardAcct = CardAcctCode, @CardAmt = CardAmount,
           @BaseSO = BaseSOEntry, @OldCard = CardCode, @OldTotal = DocTotal, @OldBPAcct = BPAcctCode, @OldBPAmt = BPAmount
    FROM dbo.WJCRM_OINV WITH (UPDLOCK) WHERE DocEntry = @DocEntry;
    IF @DocNum IS NULL THROW 50420, 'Sales Invoice not found.', 1;
    IF @Status <> 'O' THROW 50422, 'Only an open Sales Invoice can be edited.', 1;

    SET @SubTotal = (SELECT SUM(LineTotal) FROM @L);
    SET @DocTotal = @SubTotal - ISNULL(@Discount, 0) + ISNULL(@RoundOff, 0);
    IF @DocTotal < 0 THROW 50412, 'Discount cannot be more than the total.', 1;
    SET @Balance = @DocTotal - ISNULL(@Advance, 0) - @UPIAmount - @CashAmount - @CardAmount;
    IF @Balance < 0 THROW 50413, 'Advance + UPI + Cash + Card is more than the invoice total.', 1;

    IF @CardCode IS NOT NULL AND @DocTotal > 0
      SELECT @BPAcct = b.AcctCode FROM dbo.WJCRM_OCRD b
      INNER JOIN dbo.WJCRM_OACT a ON a.AcctCode = b.AcctCode AND a.IsVendor = 'Y' AND a.Active = 'Y'
      WHERE b.CardCode = @CardCode;
    IF @BPAcct IS NOT NULL SET @BPAmt = @DocTotal;

    -- 1. Reverse the old posting: stock back in, old payments out
    MERGE dbo.WJCRM_OITW AS t
    USING (SELECT l.ItemCode, l.WhsCode, SUM(l.Quantity) AS Qty FROM dbo.WJCRM_INV1 l
           INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.InvntItem = 'Y'
           WHERE l.DocEntry = @DocEntry GROUP BY l.ItemCode, l.WhsCode) AS s
      ON t.ItemCode = s.ItemCode AND t.WhsCode = s.WhsCode
    WHEN MATCHED THEN UPDATE SET OnHand = t.OnHand + s.Qty
    WHEN NOT MATCHED THEN INSERT (ItemCode, WhsCode, OnHand) VALUES (s.ItemCode, s.WhsCode, s.Qty);

    INSERT INTO dbo.WJCRM_OINM (TransType, DocEntry, DocNum, ItemCode, WhsCode, InQty, Price, CreatedBy)
    SELECT 'INV-EDIT', @DocEntry, @DocNum, l.ItemCode, l.WhsCode, l.Quantity, l.Price, @ActionBy
    FROM dbo.WJCRM_INV1 l INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.InvntItem = 'Y'
    WHERE l.DocEntry = @DocEntry;

    IF @UPIAmt > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance - @UPIAmt WHERE AcctCode = @UPIAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
      VALUES ('INV-EDIT', @DocEntry, @DocNum, @UPIAcct, @UPIAmt, 'INV ' + CAST(@DocNum AS NVARCHAR(20)) + ' edited - old payment reversed', @ActionBy);
    END
    IF @CashAmt > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance - @CashAmt WHERE AcctCode = @CashAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
      VALUES ('INV-EDIT', @DocEntry, @DocNum, @CashAcct, @CashAmt, 'INV ' + CAST(@DocNum AS NVARCHAR(20)) + ' edited - old payment reversed', @ActionBy);
    END
    IF @CardAmt > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance - @CardAmt WHERE AcctCode = @CardAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
      VALUES ('INV-EDIT', @DocEntry, @DocNum, @CardAcct, @CardAmt, 'INV ' + CAST(@DocNum AS NVARCHAR(20)) + ' edited - old payment reversed', @ActionBy);
    END
    IF @OldBPAmt > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance + @OldBPAmt WHERE AcctCode = @OldBPAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
      VALUES ('INV-EDIT', @DocEntry, @DocNum, @OldBPAcct, @OldBPAmt, 'INV ' + CAST(@DocNum AS NVARCHAR(20)) + ' edited - old customer posting reversed', @ActionBy);
    END
    IF @BaseSO IS NULL AND @OldCard IS NOT NULL
      UPDATE dbo.WJCRM_OCRD SET TotalSOAmount = TotalSOAmount - @OldTotal WHERE CardCode = @OldCard;

    -- 2. Stock check for the new lines (the old quantities are already back in)
    SELECT TOP 1 @Short = l.ItemCode + ' in ' + l.WhsCode + ' (available ' +
                 CAST(CAST(ISNULL(s.OnHand, 0) AS DECIMAL(19,2)) AS NVARCHAR(30)) + ')'
    FROM (SELECT ItemCode, WhsCode, SUM(Quantity) AS Qty FROM @L WHERE InvntItem = 'Y' GROUP BY ItemCode, WhsCode) l
    LEFT JOIN dbo.WJCRM_OITW s WITH (UPDLOCK, HOLDLOCK) ON s.ItemCode = l.ItemCode AND s.WhsCode = l.WhsCode
    WHERE ISNULL(s.OnHand, 0) < l.Qty;
    IF @Short IS NOT NULL
    BEGIN
      SET @Short = N'Not enough stock for ' + @Short + '.';
      THROW 50414, @Short, 1;
    END

    -- 3. Replace header + lines
    UPDATE dbo.WJCRM_OINV
       SET DocDate = @DocDate, CardCode = @CardCode, CustomerName = @CustomerName, Mobile = @Mobile, Remarks = @Remarks,
           SubTotal = @SubTotal, Discount = ISNULL(@Discount, 0), RoundOff = ISNULL(@RoundOff, 0), DocTotal = @DocTotal,
           UPIAcctCode = CASE WHEN @UPIAmount > 0 THEN @UPIAcctCode END, UPIAmount = @UPIAmount, UPIRefNo = @UPIRefNo,
           CashAcctCode = CASE WHEN @CashAmount > 0 THEN @CashAcctCode END, CashAmount = @CashAmount,
           CardAcctCode = CASE WHEN @CardAmount > 0 THEN @CardAcctCode END, CardAmount = @CardAmount, Balance = @Balance,
           BPAcctCode = @BPAcct, BPAmount = @BPAmt, UpdatedBy = @ActionBy, UpdatedOn = GETDATE()
     WHERE DocEntry = @DocEntry;

    DELETE FROM dbo.WJCRM_INV1 WHERE DocEntry = @DocEntry;
    INSERT INTO dbo.WJCRM_INV1 (DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, Price, LineTotal)
    SELECT @DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, Price, LineTotal FROM @L;

    -- 4. Post the new values (same as Add)
    UPDATE s SET OnHand = s.OnHand - l.Qty
    FROM dbo.WJCRM_OITW s
    INNER JOIN (SELECT ItemCode, WhsCode, SUM(Quantity) AS Qty FROM @L WHERE InvntItem = 'Y' GROUP BY ItemCode, WhsCode) l
      ON s.ItemCode = l.ItemCode AND s.WhsCode = l.WhsCode;

    INSERT INTO dbo.WJCRM_OINM (TransType, DocEntry, DocNum, ItemCode, WhsCode, OutQty, Price, CreatedBy)
    SELECT 'INV', @DocEntry, @DocNum, ItemCode, WhsCode, Quantity, Price, @ActionBy FROM @L WHERE InvntItem = 'Y';

    IF @UPIAmount > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance + @UPIAmount WHERE AcctCode = @UPIAcctCode;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
      VALUES ('INV', @DocEntry, @DocNum, @UPIAcctCode, @UPIAmount,
              'INV ' + CAST(@DocNum AS NVARCHAR(20)) + ' UPI ' + ISNULL(@UPIRefNo, '') + ' (edited)', @ActionBy);
    END
    IF @CashAmount > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance + @CashAmount WHERE AcctCode = @CashAcctCode;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
      VALUES ('INV', @DocEntry, @DocNum, @CashAcctCode, @CashAmount, 'INV ' + CAST(@DocNum AS NVARCHAR(20)) + ' Cash (edited)', @ActionBy);
    END
    IF @CardAmount > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance + @CardAmount WHERE AcctCode = @CardAcctCode;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
      VALUES ('INV', @DocEntry, @DocNum, @CardAcctCode, @CardAmount, 'INV ' + CAST(@DocNum AS NVARCHAR(20)) + ' Card (edited)', @ActionBy);
    END
    IF @BPAmt > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance - @BPAmt WHERE AcctCode = @BPAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
      VALUES ('INV', @DocEntry, @DocNum, @BPAcct, @BPAmt, 'INV ' + CAST(@DocNum AS NVARCHAR(20)) + ' - ' + @CustomerName + ' (edited)', @ActionBy);
    END
    IF @BaseSO IS NULL AND @CardCode IS NOT NULL
      UPDATE dbo.WJCRM_OCRD SET TotalSOAmount = TotalSOAmount + @DocTotal WHERE CardCode = @CardCode;

    EXEC dbo.WJCRM_SP_JE_Link @Origin = 'INV', @DocEntry = @DocEntry, @DocNum = @DocNum, @RefDate = @DocDate,
         @Remarks = N'Sales Invoice edited', @ActionBy = @ActionBy;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH

  SELECT @DocEntry AS DocEntry, @DocNum AS DocNum, @DocTotal AS DocTotal, @Balance AS Balance;
END
GO
