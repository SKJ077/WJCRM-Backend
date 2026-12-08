/* =========================================================================
   WJCRM - 005 Stored procedures: Sales Order (ORDR / RDR1)
   Flow: Sales Quotation -> Sales Order -> Sales Invoice (full copy each step).
   Posting an SO (2026-10):
     * Stock   : NOT taken out - the quantity is only committed (pending) until
                 the Sales Invoice takes it out. Older SOs (StockPosted = 'Y')
                 already took stock out when they were added.
     * BP      : + DocTotal on WJCRM_OCRD.TotalSOAmount (when a BP is chosen)
     * Account : advance - UPI account + UPI Amount, Cash account + Cash Amount (Debit)
     * Balance = DocTotal - UPI Amount - Cash Amount  (collected on the invoice)
   Status: O = open, L = closed (invoiced), C = cancelled.
   Cancelling reverses everything and re-opens the base quotation.
   ========================================================================= */

IF OBJECT_ID('dbo.WJCRM_SP_SO_List', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_SO_List;
GO
CREATE PROCEDURE dbo.WJCRM_SP_SO_List
  @Search   NVARCHAR(100) = '',
  @FromDate DATE = NULL,
  @ToDate   DATE = NULL,
  @Status   CHAR(1) = ''
AS
BEGIN
  SET NOCOUNT ON;
  SELECT h.DocEntry, h.DocNum, h.DocDate, h.CardCode, h.CustomerName, h.Mobile,
         h.SubTotal, h.Discount, h.RoundOff, h.DocTotal, h.UPIAmount, h.CashAmount, h.CardAmount, h.Balance,
         h.Status, h.StockPosted, h.CreatedBy, h.CreatedOn,
         h.BaseQuoteEntry, q.DocNum AS BaseQuoteNum, h.TargetInvEntry, i.DocNum AS TargetInvNum,
         h.BaseDailyEntry, ds.DocNum AS BaseDailyNum,
         (SELECT COUNT(*) FROM dbo.WJCRM_RDR1 l WHERE l.DocEntry = h.DocEntry) AS LineCount
  FROM dbo.WJCRM_ORDR h
  LEFT JOIN dbo.WJCRM_OQUT q ON q.DocEntry = h.BaseQuoteEntry
  LEFT JOIN dbo.WJCRM_ODSO ds ON ds.DocEntry = h.BaseDailyEntry
  LEFT JOIN dbo.WJCRM_OINV i ON i.DocEntry = h.TargetInvEntry
  WHERE (@Search = '' OR CAST(h.DocNum AS NVARCHAR(20)) = @Search OR h.CustomerName LIKE '%' + @Search + '%'
         OR h.Mobile LIKE '%' + @Search + '%' OR h.CardCode LIKE '%' + @Search + '%')
    AND (@FromDate IS NULL OR h.DocDate >= @FromDate)
    AND (@ToDate IS NULL OR h.DocDate <= @ToDate)
    AND (@Status = '' OR h.Status = @Status)
  ORDER BY h.DocEntry DESC;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_SO_Get', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_SO_Get;
GO
CREATE PROCEDURE dbo.WJCRM_SP_SO_Get
  @DocEntry INT
AS
BEGIN
  SET NOCOUNT ON;
  SELECT h.*, u.AcctName AS UPIAcctName, c.AcctName AS CashAcctName, cd.AcctName AS CardAcctName,
         q.DocNum AS BaseQuoteNum, i.DocNum AS TargetInvNum, ds.DocNum AS BaseDailyNum
  FROM dbo.WJCRM_ORDR h
  LEFT JOIN dbo.WJCRM_OACT u ON u.AcctCode = h.UPIAcctCode
  LEFT JOIN dbo.WJCRM_OACT c ON c.AcctCode = h.CashAcctCode
  LEFT JOIN dbo.WJCRM_OACT cd ON cd.AcctCode = h.CardAcctCode
  LEFT JOIN dbo.WJCRM_OQUT q ON q.DocEntry = h.BaseQuoteEntry
  LEFT JOIN dbo.WJCRM_ODSO ds ON ds.DocEntry = h.BaseDailyEntry
  LEFT JOIN dbo.WJCRM_OINV i ON i.DocEntry = h.TargetInvEntry
  WHERE h.DocEntry = @DocEntry;

  SELECT l.LineNum, l.ItemCode, l.ItemName, l.WhsCode, w.WhsName, l.Quantity, l.LastPOPrice, l.Price, l.LineTotal, i.InvntItem
  FROM dbo.WJCRM_RDR1 l
  LEFT JOIN dbo.WJCRM_OWHS w ON w.WhsCode = l.WhsCode
  LEFT JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode
  WHERE l.DocEntry = @DocEntry ORDER BY l.LineNum;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_SO_NextNum', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_SO_NextNum;
GO
CREATE PROCEDURE dbo.WJCRM_SP_SO_NextNum
AS
BEGIN
  SET NOCOUNT ON;
  SELECT ISNULL(MAX(DocNum), 1000) + 1 AS NextNum FROM dbo.WJCRM_ORDR;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_SO_Add', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_SO_Add;
GO
CREATE PROCEDURE dbo.WJCRM_SP_SO_Add
  @DocDate        DATE,
  @BaseQuoteEntry INT = NULL,           -- copy from this open quotation (customer + lines come from it)
  @CardCode       NVARCHAR(30) = NULL,
  @CustomerName   NVARCHAR(200),
  @Mobile         NVARCHAR(20) = NULL,
  @Remarks        NVARCHAR(500) = NULL,
  @Discount       DECIMAL(19,2) = 0,
  @RoundOff       DECIMAL(19,2) = 0,
  @UPIAcctCode    NVARCHAR(30) = NULL,
  @UPIAmount      DECIMAL(19,2) = 0,
  @UPIRefNo       NVARCHAR(50) = NULL,
  @CashAcctCode   NVARCHAR(30) = NULL,
  @CashAmount     DECIMAL(19,2) = 0,
  @CardAcctCode   NVARCHAR(30) = NULL,
  @CardAmount     DECIMAL(19,2) = 0,
  @Lines          NVARCHAR(MAX),        -- JSON: [{ "itemCode", "whsCode", "quantity", "price" }]
  @ActionBy       NVARCHAR(50),
  @BaseDailyEntry INT = NULL            -- converted from this open Daily Sales Order (lines from @Lines, closes it)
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

  IF @BaseDailyEntry IS NOT NULL AND @BaseQuoteEntry IS NOT NULL
    THROW 50213, 'A Sales Order can come from a quotation or a Daily Sales Order, not both.', 1;
  IF @BaseDailyEntry IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_ODSO WHERE DocEntry = @BaseDailyEntry AND Status = 'O')
    THROW 50214, 'The Daily Sales Order is not open - it may already be converted to a Sales Order or cancelled.', 1;

  IF @BaseQuoteEntry IS NOT NULL
  BEGIN
    IF NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OQUT WHERE DocEntry = @BaseQuoteEntry AND Status = 'O')
      THROW 50212, 'The quotation is not open - it may already be copied to a Sales Order or cancelled.', 1;
    -- Full copy: customer comes from the quotation.
    SELECT @CardCode = CardCode, @CustomerName = CustomerName, @Mobile = ISNULL(NULLIF(@Mobile, ''), Mobile)
    FROM dbo.WJCRM_OQUT WHERE DocEntry = @BaseQuoteEntry;
  END

  IF @CardCode IS NOT NULL
  BEGIN
    IF NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode AND Active = 'Y')
      THROW 50200, 'Customer code is not valid or inactive.', 1;
    IF ISNULL(@CustomerName, '') = ''
      SELECT @CustomerName = CardName FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode;
  END
  IF ISNULL(LTRIM(@CustomerName), '') = '' THROW 50201, 'Customer name is required.', 1;

  IF @UPIAmount < 0 OR @CashAmount < 0 OR @CardAmount < 0 THROW 50202, 'Advance amounts cannot be negative.', 1;
  IF @UPIAmount > 0 AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @UPIAcctCode AND IsUPI = 'Y' AND Active = 'Y')
    THROW 50203, 'Select a valid UPI account for the UPI amount.', 1;
  IF @CashAmount > 0 AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @CashAcctCode AND IsCash = 'Y' AND Active = 'Y')
    THROW 50204, 'Select a valid Cash account for the cash amount.', 1;
  IF @CardAmount > 0 AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @CardAcctCode AND IsCard = 'Y' AND Active = 'Y')
    THROW 50204, 'Select a valid Card account for the card amount.', 1;

  DECLARE @L TABLE (LineNum INT IDENTITY(0,1), ItemCode NVARCHAR(50), WhsCode NVARCHAR(20),
                    Quantity DECIMAL(19,4), Price DECIMAL(19,4), ItemName NVARCHAR(200),
                    LastPOPrice DECIMAL(19,4), LineTotal DECIMAL(19,2));
  IF @BaseQuoteEntry IS NOT NULL
    INSERT INTO @L (ItemCode, WhsCode, Quantity, Price)
    SELECT ItemCode, WhsCode, Quantity, Price FROM dbo.WJCRM_QUT1 WHERE DocEntry = @BaseQuoteEntry ORDER BY LineNum;
  ELSE
    INSERT INTO @L (ItemCode, WhsCode, Quantity, Price)
    SELECT itemCode, whsCode, quantity, price
    FROM OPENJSON(@Lines) WITH (itemCode NVARCHAR(50) '$.itemCode', whsCode NVARCHAR(20) '$.whsCode',
                                quantity DECIMAL(19,4) '$.quantity', price DECIMAL(19,4) '$.price')
    WHERE ISNULL(itemCode, '') <> '';

  IF NOT EXISTS (SELECT 1 FROM @L) THROW 50205, 'Add at least one item line.', 1;
  IF EXISTS (SELECT 1 FROM @L WHERE ISNULL(Quantity, 0) <= 0 OR ISNULL(Price, 0) < 0)
    THROW 50206, 'Quantity must be greater than zero and price cannot be negative.', 1;

  UPDATE l SET ItemName = i.ItemName, LineTotal = ROUND(l.Quantity * l.Price, 2),
         LastPOPrice = dbo.WJCRM_FN_LastPOPrice(l.ItemCode)
  FROM @L l INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.Active = 'Y'
    AND (i.SellItem = 'Y' OR (i.SellItem = 'N' AND i.PrchseItem = 'N' AND i.InvntItem = 'N'));
  IF EXISTS (SELECT 1 FROM @L WHERE ItemName IS NULL) THROW 50207, 'One or more items are not valid, inactive or not a Sales / Service item.', 1;
  IF EXISTS (SELECT 1 FROM @L l WHERE NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OWHS w WHERE w.WhsCode = l.WhsCode AND w.Active = 'Y'))
    THROW 50208, 'Select a valid warehouse on every line.', 1;

  DECLARE @SubTotal DECIMAL(19,2) = (SELECT SUM(LineTotal) FROM @L);
  DECLARE @DocTotal DECIMAL(19,2) = @SubTotal - ISNULL(@Discount, 0) + ISNULL(@RoundOff, 0);
  IF @DocTotal < 0 THROW 50209, 'Discount cannot be more than the total.', 1;
  DECLARE @Balance DECIMAL(19,2) = @DocTotal - @UPIAmount - @CashAmount - @CardAmount;
  IF @Balance < 0 THROW 50210, 'Advance (UPI + Cash + Card) is more than the document total.', 1;

  DECLARE @DocEntry INT, @DocNum INT;
  BEGIN TRY
  BEGIN TRAN;
    IF @BaseQuoteEntry IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OQUT WITH (UPDLOCK, HOLDLOCK) WHERE DocEntry = @BaseQuoteEntry AND Status = 'O')
      THROW 50212, 'The quotation is not open - it may already be copied to a Sales Order or cancelled.', 1;
    IF @BaseDailyEntry IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_ODSO WITH (UPDLOCK, HOLDLOCK) WHERE DocEntry = @BaseDailyEntry AND Status = 'O')
      THROW 50214, 'The Daily Sales Order is not open - it may already be converted to a Sales Order or cancelled.', 1;

    SELECT @DocNum = ISNULL(MAX(DocNum), 1000) + 1 FROM dbo.WJCRM_ORDR WITH (UPDLOCK, HOLDLOCK);

    INSERT INTO dbo.WJCRM_ORDR (DocNum, DocDate, CardCode, CustomerName, Mobile, Remarks, SubTotal, Discount, RoundOff,
                                DocTotal, UPIAcctCode, UPIAmount, UPIRefNo, CashAcctCode, CashAmount, CardAcctCode, CardAmount, Balance, Status,
                                BaseQuoteEntry, BaseDailyEntry, StockPosted, CreatedBy)
    VALUES (@DocNum, @DocDate, @CardCode, @CustomerName, @Mobile, @Remarks, @SubTotal, ISNULL(@Discount, 0), ISNULL(@RoundOff, 0),
            @DocTotal, CASE WHEN @UPIAmount > 0 THEN @UPIAcctCode END, @UPIAmount, @UPIRefNo,
            CASE WHEN @CashAmount > 0 THEN @CashAcctCode END, @CashAmount,
            CASE WHEN @CardAmount > 0 THEN @CardAcctCode END, @CardAmount, @Balance, 'O',
            @BaseQuoteEntry, @BaseDailyEntry, 'N', @ActionBy);
    SET @DocEntry = SCOPE_IDENTITY();

    INSERT INTO dbo.WJCRM_RDR1 (DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, LastPOPrice, Price, LineTotal)
    SELECT @DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, LastPOPrice, Price, LineTotal FROM @L;

    IF @BaseQuoteEntry IS NOT NULL
      UPDATE dbo.WJCRM_OQUT SET Status = 'L', TargetSOEntry = @DocEntry WHERE DocEntry = @BaseQuoteEntry;

    IF @BaseDailyEntry IS NOT NULL
      UPDATE dbo.WJCRM_ODSO SET Status = 'L', TargetSOEntry = @DocEntry WHERE DocEntry = @BaseDailyEntry;

    IF @CardCode IS NOT NULL
      UPDATE dbo.WJCRM_OCRD SET TotalSOAmount = TotalSOAmount + @DocTotal WHERE CardCode = @CardCode;

    IF @UPIAmount > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance + @UPIAmount WHERE AcctCode = @UPIAcctCode;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
      VALUES ('SO', @DocEntry, @DocNum, @UPIAcctCode, @UPIAmount,
              'SO ' + CAST(@DocNum AS NVARCHAR(20)) + ' advance UPI ' + ISNULL(@UPIRefNo, ''), @ActionBy);
    END
    IF @CashAmount > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance + @CashAmount WHERE AcctCode = @CashAcctCode;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
      VALUES ('SO', @DocEntry, @DocNum, @CashAcctCode, @CashAmount, 'SO ' + CAST(@DocNum AS NVARCHAR(20)) + ' advance Cash', @ActionBy);
    END
    IF @CardAmount > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance + @CardAmount WHERE AcctCode = @CardAcctCode;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
      VALUES ('SO', @DocEntry, @DocNum, @CardAcctCode, @CardAmount, 'SO ' + CAST(@DocNum AS NVARCHAR(20)) + ' advance Card', @ActionBy);
    END

    EXEC dbo.WJCRM_SP_JE_Link @Origin = 'SO', @DocEntry = @DocEntry, @DocNum = @DocNum, @RefDate = @DocDate,
         @Remarks = N'Sales Order advance', @ActionBy = @ActionBy;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH

  SELECT @DocEntry AS DocEntry, @DocNum AS DocNum, @DocTotal AS DocTotal, @Balance AS Balance;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_SO_Cancel', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_SO_Cancel;
GO
CREATE PROCEDURE dbo.WJCRM_SP_SO_Cancel
  @DocEntry INT,
  @ActionBy NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;

  BEGIN TRY
  BEGIN TRAN;
    DECLARE @DocNum INT, @CardCode NVARCHAR(30), @DocTotal DECIMAL(19,2), @Status CHAR(1), @StockPosted CHAR(1),
            @BaseQuote INT, @UPIAcct NVARCHAR(30), @UPIAmt DECIMAL(19,2), @CashAcct NVARCHAR(30), @CashAmt DECIMAL(19,2), @CardAcct NVARCHAR(30), @CardAmt DECIMAL(19,2),
            @BaseDaily INT;
    SELECT @DocNum = DocNum, @CardCode = CardCode, @DocTotal = DocTotal, @Status = Status, @StockPosted = StockPosted,
           @BaseQuote = BaseQuoteEntry, @BaseDaily = BaseDailyEntry,
           @UPIAcct = UPIAcctCode, @UPIAmt = UPIAmount, @CashAcct = CashAcctCode, @CashAmt = CashAmount, @CardAcct = CardAcctCode, @CardAmt = CardAmount
    FROM dbo.WJCRM_ORDR WITH (UPDLOCK) WHERE DocEntry = @DocEntry;

    IF @DocNum IS NULL THROW 50220, 'Sales Order not found.', 1;
    IF @Status = 'L' THROW 50222, 'This Sales Order is already invoiced - cancel the Sales Invoice first.', 1;
    IF @Status <> 'O' THROW 50221, 'Sales Order is already cancelled.', 1;

    -- Only older Sales Orders took stock out themselves; new ones only committed it.
    IF @StockPosted = 'Y'
    BEGIN
      MERGE dbo.WJCRM_OITW AS t
      USING (SELECT ItemCode, WhsCode, SUM(Quantity) AS Qty FROM dbo.WJCRM_RDR1
             WHERE DocEntry = @DocEntry GROUP BY ItemCode, WhsCode) AS s
        ON t.ItemCode = s.ItemCode AND t.WhsCode = s.WhsCode
      WHEN MATCHED THEN UPDATE SET OnHand = t.OnHand + s.Qty
      WHEN NOT MATCHED THEN INSERT (ItemCode, WhsCode, OnHand) VALUES (s.ItemCode, s.WhsCode, s.Qty);

      INSERT INTO dbo.WJCRM_OINM (TransType, DocEntry, DocNum, ItemCode, WhsCode, InQty, Price, CreatedBy)
      SELECT 'SO-CANCEL', @DocEntry, @DocNum, ItemCode, WhsCode, Quantity, Price, @ActionBy
      FROM dbo.WJCRM_RDR1 WHERE DocEntry = @DocEntry;
    END

    IF @CardCode IS NOT NULL
      UPDATE dbo.WJCRM_OCRD SET TotalSOAmount = TotalSOAmount - @DocTotal WHERE CardCode = @CardCode;

    IF @UPIAmt > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance - @UPIAmt WHERE AcctCode = @UPIAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
      VALUES ('SO-CANCEL', @DocEntry, @DocNum, @UPIAcct, @UPIAmt, 'SO ' + CAST(@DocNum AS NVARCHAR(20)) + ' cancelled', @ActionBy);
    END
    IF @CashAmt > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance - @CashAmt WHERE AcctCode = @CashAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
      VALUES ('SO-CANCEL', @DocEntry, @DocNum, @CashAcct, @CashAmt, 'SO ' + CAST(@DocNum AS NVARCHAR(20)) + ' cancelled', @ActionBy);
    END
    IF @CardAmt > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance - @CardAmt WHERE AcctCode = @CardAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
      VALUES ('SO-CANCEL', @DocEntry, @DocNum, @CardAcct, @CardAmt, 'SO ' + CAST(@DocNum AS NVARCHAR(20)) + ' cancelled', @ActionBy);
    END

    -- The quotation it came from can be used again.
    IF @BaseQuote IS NOT NULL
      UPDATE dbo.WJCRM_OQUT SET Status = 'O', TargetSOEntry = NULL WHERE DocEntry = @BaseQuote AND Status = 'L';

    -- ...and so can the Daily Sales Order it was converted from.
    IF @BaseDaily IS NOT NULL
      UPDATE dbo.WJCRM_ODSO SET Status = 'O', TargetSOEntry = NULL WHERE DocEntry = @BaseDaily AND Status = 'L';

    UPDATE dbo.WJCRM_ORDR SET Status = 'C', CancelledBy = @ActionBy, CancelledOn = GETDATE() WHERE DocEntry = @DocEntry;

    EXEC dbo.WJCRM_SP_JE_Link @Origin = 'SO', @DocEntry = @DocEntry, @DocNum = @DocNum, @RefDate = NULL,
         @Remarks = N'Sales Order cancelled', @ActionBy = @ActionBy;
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
 * Edit an open Sales Order: the old advance (UPI / Cash), BP total and - for older orders - stock
 * are reversed (SO-EDIT) and the new values posted like WJCRM_SP_SO_Add. The quotation link is kept;
 * the lines always come from @Lines so a copied order can be changed too.
 */
IF OBJECT_ID('dbo.WJCRM_SP_SO_Update', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_SO_Update;
GO
CREATE PROCEDURE dbo.WJCRM_SP_SO_Update
  @DocEntry       INT,
  @DocDate        DATE,
  @CardCode       NVARCHAR(30) = NULL,
  @CustomerName   NVARCHAR(200),
  @Mobile         NVARCHAR(20) = NULL,
  @Remarks        NVARCHAR(500) = NULL,
  @Discount       DECIMAL(19,2) = 0,
  @RoundOff       DECIMAL(19,2) = 0,
  @UPIAcctCode    NVARCHAR(30) = NULL,
  @UPIAmount      DECIMAL(19,2) = 0,
  @UPIRefNo       NVARCHAR(50) = NULL,
  @CashAcctCode   NVARCHAR(30) = NULL,
  @CashAmount     DECIMAL(19,2) = 0,
  @CardAcctCode   NVARCHAR(30) = NULL,
  @CardAmount     DECIMAL(19,2) = 0,
  @Lines          NVARCHAR(MAX),        -- JSON: [{ "itemCode", "whsCode", "quantity", "price" }]
  @ActionBy       NVARCHAR(50)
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
      THROW 50200, 'Customer code is not valid or inactive.', 1;
    IF ISNULL(@CustomerName, '') = ''
      SELECT @CustomerName = CardName FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode;
  END
  IF ISNULL(LTRIM(@CustomerName), '') = '' THROW 50201, 'Customer name is required.', 1;

  IF @UPIAmount < 0 OR @CashAmount < 0 OR @CardAmount < 0 THROW 50202, 'Advance amounts cannot be negative.', 1;
  IF @UPIAmount > 0 AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @UPIAcctCode AND IsUPI = 'Y' AND Active = 'Y')
    THROW 50203, 'Select a valid UPI account for the UPI amount.', 1;
  IF @CashAmount > 0 AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @CashAcctCode AND IsCash = 'Y' AND Active = 'Y')
    THROW 50204, 'Select a valid Cash account for the cash amount.', 1;
  IF @CardAmount > 0 AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @CardAcctCode AND IsCard = 'Y' AND Active = 'Y')
    THROW 50204, 'Select a valid Card account for the card amount.', 1;

  DECLARE @L TABLE (LineNum INT IDENTITY(0,1), ItemCode NVARCHAR(50), WhsCode NVARCHAR(20),
                    Quantity DECIMAL(19,4), Price DECIMAL(19,4), ItemName NVARCHAR(200),
                    LastPOPrice DECIMAL(19,4), LineTotal DECIMAL(19,2));
  INSERT INTO @L (ItemCode, WhsCode, Quantity, Price)
  SELECT itemCode, whsCode, quantity, price
  FROM OPENJSON(@Lines) WITH (itemCode NVARCHAR(50) '$.itemCode', whsCode NVARCHAR(20) '$.whsCode',
                              quantity DECIMAL(19,4) '$.quantity', price DECIMAL(19,4) '$.price')
  WHERE ISNULL(itemCode, '') <> '';

  IF NOT EXISTS (SELECT 1 FROM @L) THROW 50205, 'Add at least one item line.', 1;
  IF EXISTS (SELECT 1 FROM @L WHERE ISNULL(Quantity, 0) <= 0 OR ISNULL(Price, 0) < 0)
    THROW 50206, 'Quantity must be greater than zero and price cannot be negative.', 1;

  UPDATE l SET ItemName = i.ItemName, LineTotal = ROUND(l.Quantity * l.Price, 2),
         LastPOPrice = dbo.WJCRM_FN_LastPOPrice(l.ItemCode)
  FROM @L l INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.Active = 'Y'
    AND (i.SellItem = 'Y' OR (i.SellItem = 'N' AND i.PrchseItem = 'N' AND i.InvntItem = 'N'));
  IF EXISTS (SELECT 1 FROM @L WHERE ItemName IS NULL) THROW 50207, 'One or more items are not valid, inactive or not a Sales / Service item.', 1;
  IF EXISTS (SELECT 1 FROM @L l WHERE NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OWHS w WHERE w.WhsCode = l.WhsCode AND w.Active = 'Y'))
    THROW 50208, 'Select a valid warehouse on every line.', 1;

  DECLARE @SubTotal DECIMAL(19,2) = (SELECT SUM(LineTotal) FROM @L);
  DECLARE @DocTotal DECIMAL(19,2) = @SubTotal - ISNULL(@Discount, 0) + ISNULL(@RoundOff, 0);
  IF @DocTotal < 0 THROW 50209, 'Discount cannot be more than the total.', 1;
  DECLARE @Balance DECIMAL(19,2) = @DocTotal - @UPIAmount - @CashAmount - @CardAmount;
  IF @Balance < 0 THROW 50210, 'Advance (UPI + Cash + Card) is more than the document total.', 1;

  DECLARE @DocNum INT, @Status CHAR(1), @StockPosted CHAR(1), @OldCard NVARCHAR(30), @OldTotal DECIMAL(19,2),
          @UPIAcct NVARCHAR(30), @UPIAmt DECIMAL(19,2), @CashAcct NVARCHAR(30), @CashAmt DECIMAL(19,2), @CardAcct NVARCHAR(30), @CardAmt DECIMAL(19,2);
  BEGIN TRY
  BEGIN TRAN;
    SELECT @DocNum = DocNum, @Status = Status, @StockPosted = StockPosted, @OldCard = CardCode, @OldTotal = DocTotal,
           @UPIAcct = UPIAcctCode, @UPIAmt = UPIAmount, @CashAcct = CashAcctCode, @CashAmt = CashAmount, @CardAcct = CardAcctCode, @CardAmt = CardAmount
    FROM dbo.WJCRM_ORDR WITH (UPDLOCK) WHERE DocEntry = @DocEntry;
    IF @DocNum IS NULL THROW 50220, 'Sales Order not found.', 1;
    IF @Status = 'L' THROW 50223, 'This Sales Order is already invoiced - it cannot be edited.', 1;
    IF @Status <> 'O' THROW 50224, 'Only an open Sales Order can be edited.', 1;

    -- 1. Reverse the old posting (older orders took stock out themselves; it goes back in)
    IF @StockPosted = 'Y'
    BEGIN
      MERGE dbo.WJCRM_OITW AS t
      USING (SELECT ItemCode, WhsCode, SUM(Quantity) AS Qty FROM dbo.WJCRM_RDR1
             WHERE DocEntry = @DocEntry GROUP BY ItemCode, WhsCode) AS s
        ON t.ItemCode = s.ItemCode AND t.WhsCode = s.WhsCode
      WHEN MATCHED THEN UPDATE SET OnHand = t.OnHand + s.Qty
      WHEN NOT MATCHED THEN INSERT (ItemCode, WhsCode, OnHand) VALUES (s.ItemCode, s.WhsCode, s.Qty);

      INSERT INTO dbo.WJCRM_OINM (TransType, DocEntry, DocNum, ItemCode, WhsCode, InQty, Price, CreatedBy)
      SELECT 'SO-EDIT', @DocEntry, @DocNum, ItemCode, WhsCode, Quantity, Price, @ActionBy
      FROM dbo.WJCRM_RDR1 WHERE DocEntry = @DocEntry;
    END

    IF @OldCard IS NOT NULL
      UPDATE dbo.WJCRM_OCRD SET TotalSOAmount = TotalSOAmount - @OldTotal WHERE CardCode = @OldCard;

    IF @UPIAmt > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance - @UPIAmt WHERE AcctCode = @UPIAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
      VALUES ('SO-EDIT', @DocEntry, @DocNum, @UPIAcct, @UPIAmt, 'SO ' + CAST(@DocNum AS NVARCHAR(20)) + ' edited - old advance reversed', @ActionBy);
    END
    IF @CashAmt > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance - @CashAmt WHERE AcctCode = @CashAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
      VALUES ('SO-EDIT', @DocEntry, @DocNum, @CashAcct, @CashAmt, 'SO ' + CAST(@DocNum AS NVARCHAR(20)) + ' edited - old advance reversed', @ActionBy);
    END
    IF @CardAmt > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance - @CardAmt WHERE AcctCode = @CardAcct;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
      VALUES ('SO-EDIT', @DocEntry, @DocNum, @CardAcct, @CardAmt, 'SO ' + CAST(@DocNum AS NVARCHAR(20)) + ' edited - old advance reversed', @ActionBy);
    END

    -- 2. Replace header + lines (stock is now only committed, like a new order)
    UPDATE dbo.WJCRM_ORDR
       SET DocDate = @DocDate, CardCode = @CardCode, CustomerName = @CustomerName, Mobile = @Mobile, Remarks = @Remarks,
           SubTotal = @SubTotal, Discount = ISNULL(@Discount, 0), RoundOff = ISNULL(@RoundOff, 0), DocTotal = @DocTotal,
           UPIAcctCode = CASE WHEN @UPIAmount > 0 THEN @UPIAcctCode END, UPIAmount = @UPIAmount, UPIRefNo = @UPIRefNo,
           CashAcctCode = CASE WHEN @CashAmount > 0 THEN @CashAcctCode END, CashAmount = @CashAmount,
           CardAcctCode = CASE WHEN @CardAmount > 0 THEN @CardAcctCode END, CardAmount = @CardAmount, Balance = @Balance,
           StockPosted = 'N', UpdatedBy = @ActionBy, UpdatedOn = GETDATE()
     WHERE DocEntry = @DocEntry;

    DELETE FROM dbo.WJCRM_RDR1 WHERE DocEntry = @DocEntry;
    INSERT INTO dbo.WJCRM_RDR1 (DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, LastPOPrice, Price, LineTotal)
    SELECT @DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, LastPOPrice, Price, LineTotal FROM @L;

    -- 3. Post the new values (same as Add)
    IF @CardCode IS NOT NULL
      UPDATE dbo.WJCRM_OCRD SET TotalSOAmount = TotalSOAmount + @DocTotal WHERE CardCode = @CardCode;

    IF @UPIAmount > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance + @UPIAmount WHERE AcctCode = @UPIAcctCode;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
      VALUES ('SO', @DocEntry, @DocNum, @UPIAcctCode, @UPIAmount,
              'SO ' + CAST(@DocNum AS NVARCHAR(20)) + ' advance UPI ' + ISNULL(@UPIRefNo, '') + ' (edited)', @ActionBy);
    END
    IF @CashAmount > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance + @CashAmount WHERE AcctCode = @CashAcctCode;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
      VALUES ('SO', @DocEntry, @DocNum, @CashAcctCode, @CashAmount, 'SO ' + CAST(@DocNum AS NVARCHAR(20)) + ' advance Cash (edited)', @ActionBy);
    END
    IF @CardAmount > 0
    BEGIN
      UPDATE dbo.WJCRM_OACT SET Balance = Balance + @CardAmount WHERE AcctCode = @CardAcctCode;
      INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
      VALUES ('SO', @DocEntry, @DocNum, @CardAcctCode, @CardAmount, 'SO ' + CAST(@DocNum AS NVARCHAR(20)) + ' advance Card (edited)', @ActionBy);
    END

    EXEC dbo.WJCRM_SP_JE_Link @Origin = 'SO', @DocEntry = @DocEntry, @DocNum = @DocNum, @RefDate = @DocDate,
         @Remarks = N'Sales Order edited', @ActionBy = @ActionBy;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH

  SELECT @DocEntry AS DocEntry, @DocNum AS DocNum, @DocTotal AS DocTotal, @Balance AS Balance;
END
GO
