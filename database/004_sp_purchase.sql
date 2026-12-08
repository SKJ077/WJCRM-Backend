/* =========================================================================
   WJCRM - 004 Stored procedures: Purchase Order (OPOR / POR1)
   SAP B1 flow (2026-11): Purchase Order -> Purchase Invoice.
   A new Purchase Order (StockPosted = 'N') is only the order:
     * Stock   : nothing (the Purchase Invoice takes the stock in)
     * BP      : + DocTotal on WJCRM_OCRD.TotalPOAmount ("PO Amount" on the BP Account)
     * Account : nothing (the Purchase Invoice posts Cash / UPI / Credit)
   Payment Type = how the vendor is paid: Cash / Card (credit card) / UPI, each with an account of that
   type (never a BP account). It is carried to the Purchase Invoice, which posts
   payment account - DocTotal and the vendor's BP Account + DocTotal.
   Older POs (StockPosted = 'Y', added before Purchase Invoice existed) took the
   stock in and moved the account themselves; cancel / edit still reverse that.
   Status: O = open, L = closed (invoiced), C = cancelled.
   ========================================================================= */

IF OBJECT_ID('dbo.WJCRM_SP_PO_List', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_PO_List;
GO
CREATE PROCEDURE dbo.WJCRM_SP_PO_List
  @Search   NVARCHAR(100) = '',
  @FromDate DATE = NULL,
  @ToDate   DATE = NULL,
  @Status   CHAR(1) = ''
AS
BEGIN
  SET NOCOUNT ON;
  SELECT h.DocEntry, h.DocNum, h.DocDate, h.CardCode, h.CardName, h.PayType, h.AcctCode,
         h.SubTotal, h.Discount, h.RoundOff, h.DocTotal, h.Status, h.StockPosted, h.CreatedBy, h.CreatedOn,
         h.TargetPIEntry, p.DocNum AS TargetPINum,
         (SELECT COUNT(*) FROM dbo.WJCRM_POR1 l WHERE l.DocEntry = h.DocEntry) AS LineCount
  FROM dbo.WJCRM_OPOR h
  LEFT JOIN dbo.WJCRM_OPCH p ON p.DocEntry = h.TargetPIEntry
  WHERE (@Search = '' OR CAST(h.DocNum AS NVARCHAR(20)) = @Search OR h.CardCode LIKE '%' + @Search + '%'
         OR h.CardName LIKE '%' + @Search + '%')
    AND (@FromDate IS NULL OR h.DocDate >= @FromDate)
    AND (@ToDate IS NULL OR h.DocDate <= @ToDate)
    AND (@Status = '' OR h.Status = @Status)
  ORDER BY h.DocEntry DESC;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_PO_Get', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_PO_Get;
GO
CREATE PROCEDURE dbo.WJCRM_SP_PO_Get
  @DocEntry INT
AS
BEGIN
  SET NOCOUNT ON;
  SELECT h.*, a.AcctName, p.DocNum AS TargetPINum
  FROM dbo.WJCRM_OPOR h
  LEFT JOIN dbo.WJCRM_OACT a ON a.AcctCode = h.AcctCode
  LEFT JOIN dbo.WJCRM_OPCH p ON p.DocEntry = h.TargetPIEntry
  WHERE h.DocEntry = @DocEntry;

  SELECT l.LineNum, l.ItemCode, l.ItemName, l.WhsCode, w.WhsName, l.Quantity, l.Price, l.LineTotal, i.InvntItem
  FROM dbo.WJCRM_POR1 l
  LEFT JOIN dbo.WJCRM_OWHS w ON w.WhsCode = l.WhsCode
  LEFT JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode
  WHERE l.DocEntry = @DocEntry ORDER BY l.LineNum;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_PO_NextNum', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_PO_NextNum;
GO
CREATE PROCEDURE dbo.WJCRM_SP_PO_NextNum
AS
BEGIN
  SET NOCOUNT ON;
  SELECT ISNULL(MAX(DocNum), 1000) + 1 AS NextNum FROM dbo.WJCRM_OPOR;
END
GO

/*
 * Checks the payment account of a purchase document (PO and Purchase Invoice):
 * Payment Type Cash / Card / UPI -> an active account of that type that is not a BP account.
 * ("Credit" was the old name of a pay-later option and is no longer accepted.)
 */
IF OBJECT_ID('dbo.WJCRM_SP_Purch_PayAcct', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Purch_PayAcct;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Purch_PayAcct
  @CardCode NVARCHAR(30),
  @PayType  NVARCHAR(10),
  @AcctCode NVARCHAR(30) OUTPUT
AS
BEGIN
  SET NOCOUNT ON;
  IF @PayType NOT IN ('Cash', 'Card', 'UPI') THROW 50101, 'Payment type must be Cash, Card or UPI.', 1;
  IF NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @AcctCode AND Active = 'Y' AND IsVendor = 'N'
                 AND ((@PayType = 'Cash' AND IsCash = 'Y') OR (@PayType = 'Card' AND IsCard = 'Y') OR (@PayType = 'UPI' AND IsUPI = 'Y')))
    THROW 50102, 'Choose a valid account for the selected payment type (BP accounts are not allowed).', 1;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_PO_Add', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_PO_Add;
GO
CREATE PROCEDURE dbo.WJCRM_SP_PO_Add
  @DocDate  DATE,
  @CardCode NVARCHAR(30),
  @PayType  NVARCHAR(10),            -- Cash / Card / UPI
  @AcctCode NVARCHAR(30) = NULL,     -- account of that payment type
  @Remarks  NVARCHAR(500) = NULL,
  @Discount DECIMAL(19,2) = 0,
  @RoundOff DECIMAL(19,2) = 0,
  @Lines    NVARCHAR(MAX),           -- JSON: [{ "itemCode", "whsCode", "quantity", "price" }]
  @ActionBy NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;

  DECLARE @CardName NVARCHAR(200);
  SELECT @CardName = CardName FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode AND Active = 'Y';
  IF @CardName IS NULL THROW 50100, 'Vendor code is not valid or inactive.', 1;

  EXEC dbo.WJCRM_SP_Purch_PayAcct @CardCode = @CardCode, @PayType = @PayType, @AcctCode = @AcctCode OUTPUT;

  DECLARE @L TABLE (LineNum INT IDENTITY(0,1), ItemCode NVARCHAR(50), WhsCode NVARCHAR(20),
                    Quantity DECIMAL(19,4), Price DECIMAL(19,4), ItemName NVARCHAR(200), LineTotal DECIMAL(19,2));
  INSERT INTO @L (ItemCode, WhsCode, Quantity, Price)
  SELECT itemCode, whsCode, quantity, price
  FROM OPENJSON(@Lines) WITH (itemCode NVARCHAR(50) '$.itemCode', whsCode NVARCHAR(20) '$.whsCode',
                              quantity DECIMAL(19,4) '$.quantity', price DECIMAL(19,4) '$.price')
  WHERE ISNULL(itemCode, '') <> '';

  IF NOT EXISTS (SELECT 1 FROM @L) THROW 50103, 'Add at least one item line.', 1;
  IF EXISTS (SELECT 1 FROM @L WHERE ISNULL(Quantity, 0) <= 0 OR ISNULL(Price, 0) < 0)
    THROW 50104, 'Quantity must be greater than zero and price cannot be negative.', 1;

  -- Purchase Items and Service items (no Sales / Purchase / Inventory tick) only.
  UPDATE l SET ItemName = i.ItemName, LineTotal = ROUND(l.Quantity * l.Price, 2)
  FROM @L l INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.Active = 'Y'
    AND (i.PrchseItem = 'Y' OR (i.SellItem = 'N' AND i.PrchseItem = 'N' AND i.InvntItem = 'N'));
  IF EXISTS (SELECT 1 FROM @L WHERE ItemName IS NULL)
    THROW 50105, 'One or more items are not valid, inactive or not a Purchase / Service item.', 1;
  IF EXISTS (SELECT 1 FROM @L l WHERE NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OWHS w WHERE w.WhsCode = l.WhsCode AND w.Active = 'Y'))
    THROW 50106, 'Select a valid warehouse on every line.', 1;

  DECLARE @SubTotal DECIMAL(19,2) = (SELECT SUM(LineTotal) FROM @L);
  DECLARE @DocTotal DECIMAL(19,2) = @SubTotal - ISNULL(@Discount, 0) + ISNULL(@RoundOff, 0);
  IF @DocTotal < 0 THROW 50107, 'Discount cannot be more than the total.', 1;

  DECLARE @DocEntry INT, @DocNum INT;
  BEGIN TRY
  BEGIN TRAN;
    SELECT @DocNum = ISNULL(MAX(DocNum), 1000) + 1 FROM dbo.WJCRM_OPOR WITH (UPDLOCK, HOLDLOCK);

    INSERT INTO dbo.WJCRM_OPOR (DocNum, DocDate, CardCode, CardName, PayType, AcctCode, Remarks,
                                SubTotal, Discount, RoundOff, DocTotal, Status, StockPosted, CreatedBy)
    VALUES (@DocNum, @DocDate, @CardCode, @CardName, @PayType, @AcctCode, @Remarks,
            @SubTotal, ISNULL(@Discount, 0), ISNULL(@RoundOff, 0), @DocTotal, 'O', 'N', @ActionBy);
    SET @DocEntry = SCOPE_IDENTITY();

    INSERT INTO dbo.WJCRM_POR1 (DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, Price, LineTotal)
    SELECT @DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, Price, LineTotal FROM @L;

    -- Business Partner "PO Amount" (shown on the vendor's BP Account)
    UPDATE dbo.WJCRM_OCRD SET TotalPOAmount = TotalPOAmount + @DocTotal WHERE CardCode = @CardCode;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH

  SELECT @DocEntry AS DocEntry, @DocNum AS DocNum, @DocTotal AS DocTotal;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_PO_Cancel', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_PO_Cancel;
GO
CREATE PROCEDURE dbo.WJCRM_SP_PO_Cancel
  @DocEntry INT,
  @ActionBy NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;

  BEGIN TRY
  BEGIN TRAN;
    DECLARE @DocNum INT, @CardCode NVARCHAR(30), @PayType NVARCHAR(10), @AcctCode NVARCHAR(30),
            @DocTotal DECIMAL(19,2), @Status CHAR(1), @StockPosted CHAR(1);
    SELECT @DocNum = DocNum, @CardCode = CardCode, @PayType = PayType, @AcctCode = AcctCode,
           @DocTotal = DocTotal, @Status = Status, @StockPosted = StockPosted
    FROM dbo.WJCRM_OPOR WITH (UPDLOCK) WHERE DocEntry = @DocEntry;

    IF @DocNum IS NULL THROW 50110, 'Purchase Order not found.', 1;
    IF @Status = 'L' THROW 50115, 'This Purchase Order is already invoiced - cancel the Purchase Invoice first.', 1;
    IF @Status <> 'O' THROW 50111, 'Purchase Order is already cancelled.', 1;

    -- Older POs took the stock in and moved the account themselves - reverse that.
    IF @StockPosted = 'Y'
    BEGIN
      IF EXISTS (
        SELECT 1 FROM (SELECT l.ItemCode, l.WhsCode, SUM(l.Quantity) AS Qty FROM dbo.WJCRM_POR1 l
                       INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.InvntItem = 'Y'
                       WHERE l.DocEntry = @DocEntry GROUP BY l.ItemCode, l.WhsCode) l
        LEFT JOIN dbo.WJCRM_OITW s WITH (UPDLOCK) ON s.ItemCode = l.ItemCode AND s.WhsCode = l.WhsCode
        WHERE ISNULL(s.OnHand, 0) < l.Qty)
        THROW 50112, 'Cannot cancel - part of this stock has already been sold.', 1;

      UPDATE s SET OnHand = s.OnHand - l.Qty
      FROM dbo.WJCRM_OITW s
      INNER JOIN (SELECT l.ItemCode, l.WhsCode, SUM(l.Quantity) AS Qty FROM dbo.WJCRM_POR1 l
                  INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.InvntItem = 'Y'
                  WHERE l.DocEntry = @DocEntry GROUP BY l.ItemCode, l.WhsCode) l
        ON s.ItemCode = l.ItemCode AND s.WhsCode = l.WhsCode;

      INSERT INTO dbo.WJCRM_OINM (TransType, DocEntry, DocNum, ItemCode, WhsCode, OutQty, Price, CreatedBy)
      SELECT 'PO-CANCEL', @DocEntry, @DocNum, l.ItemCode, l.WhsCode, l.Quantity, l.Price, @ActionBy
      FROM dbo.WJCRM_POR1 l INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.InvntItem = 'Y'
      WHERE l.DocEntry = @DocEntry;

      IF @PayType = 'Credit'
      BEGIN
        UPDATE dbo.WJCRM_OACT SET Balance = Balance - @DocTotal WHERE AcctCode = @AcctCode;
        INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
        VALUES ('PO-CANCEL', @DocEntry, @DocNum, @AcctCode, @DocTotal, 'PO ' + CAST(@DocNum AS NVARCHAR(20)) + ' cancelled', @ActionBy);
      END
      ELSE
      BEGIN
        UPDATE dbo.WJCRM_OACT SET Balance = Balance + @DocTotal WHERE AcctCode = @AcctCode;
        INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
        VALUES ('PO-CANCEL', @DocEntry, @DocNum, @AcctCode, @DocTotal, 'PO ' + CAST(@DocNum AS NVARCHAR(20)) + ' cancelled', @ActionBy);
      END
      EXEC dbo.WJCRM_SP_JE_Link @Origin = 'PO', @DocEntry = @DocEntry, @DocNum = @DocNum, @RefDate = NULL,
           @Remarks = N'Purchase Order cancelled', @ActionBy = @ActionBy;
    END

    UPDATE dbo.WJCRM_OCRD SET TotalPOAmount = TotalPOAmount - @DocTotal WHERE CardCode = @CardCode;
    UPDATE dbo.WJCRM_OPOR SET Status = 'C', CancelledBy = @ActionBy, CancelledOn = GETDATE() WHERE DocEntry = @DocEntry;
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
 * Edit an open Purchase Order. New-style POs only re-total the BP "PO Amount".
 * Older POs (StockPosted = 'Y') reverse their old stock / account posting (PO-EDIT) and post the
 * new values the old way; refused when that would leave negative stock.
 */
IF OBJECT_ID('dbo.WJCRM_SP_PO_Update', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_PO_Update;
GO
CREATE PROCEDURE dbo.WJCRM_SP_PO_Update
  @DocEntry INT,
  @DocDate  DATE,
  @CardCode NVARCHAR(30),
  @PayType  NVARCHAR(10),            -- Cash / Card / UPI
  @AcctCode NVARCHAR(30) = NULL,
  @Remarks  NVARCHAR(500) = NULL,
  @Discount DECIMAL(19,2) = 0,
  @RoundOff DECIMAL(19,2) = 0,
  @Lines    NVARCHAR(MAX),           -- JSON: [{ "itemCode", "whsCode", "quantity", "price" }]
  @ActionBy NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;

  DECLARE @CardName NVARCHAR(200);
  SELECT @CardName = CardName FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode AND Active = 'Y';
  IF @CardName IS NULL THROW 50100, 'Vendor code is not valid or inactive.', 1;

  EXEC dbo.WJCRM_SP_Purch_PayAcct @CardCode = @CardCode, @PayType = @PayType, @AcctCode = @AcctCode OUTPUT;

  DECLARE @L TABLE (LineNum INT IDENTITY(0,1), ItemCode NVARCHAR(50), WhsCode NVARCHAR(20),
                    Quantity DECIMAL(19,4), Price DECIMAL(19,4), ItemName NVARCHAR(200), LineTotal DECIMAL(19,2),
                    InvntItem CHAR(1));
  INSERT INTO @L (ItemCode, WhsCode, Quantity, Price)
  SELECT itemCode, whsCode, quantity, price
  FROM OPENJSON(@Lines) WITH (itemCode NVARCHAR(50) '$.itemCode', whsCode NVARCHAR(20) '$.whsCode',
                              quantity DECIMAL(19,4) '$.quantity', price DECIMAL(19,4) '$.price')
  WHERE ISNULL(itemCode, '') <> '';

  IF NOT EXISTS (SELECT 1 FROM @L) THROW 50103, 'Add at least one item line.', 1;
  IF EXISTS (SELECT 1 FROM @L WHERE ISNULL(Quantity, 0) <= 0 OR ISNULL(Price, 0) < 0)
    THROW 50104, 'Quantity must be greater than zero and price cannot be negative.', 1;

  UPDATE l SET ItemName = i.ItemName, LineTotal = ROUND(l.Quantity * l.Price, 2), InvntItem = i.InvntItem
  FROM @L l INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.Active = 'Y'
    AND (i.PrchseItem = 'Y' OR (i.SellItem = 'N' AND i.PrchseItem = 'N' AND i.InvntItem = 'N'));
  IF EXISTS (SELECT 1 FROM @L WHERE ItemName IS NULL)
    THROW 50105, 'One or more items are not valid, inactive or not a Purchase / Service item.', 1;
  IF EXISTS (SELECT 1 FROM @L l WHERE NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OWHS w WHERE w.WhsCode = l.WhsCode AND w.Active = 'Y'))
    THROW 50106, 'Select a valid warehouse on every line.', 1;

  DECLARE @SubTotal DECIMAL(19,2) = (SELECT SUM(LineTotal) FROM @L);
  DECLARE @DocTotal DECIMAL(19,2) = @SubTotal - ISNULL(@Discount, 0) + ISNULL(@RoundOff, 0);
  IF @DocTotal < 0 THROW 50107, 'Discount cannot be more than the total.', 1;

  DECLARE @DocNum INT, @Status CHAR(1), @StockPosted CHAR(1), @OldCard NVARCHAR(30), @OldPayType NVARCHAR(10),
          @OldAcct NVARCHAR(30), @OldTotal DECIMAL(19,2), @Short NVARCHAR(400);
  BEGIN TRY
  BEGIN TRAN;
    SELECT @DocNum = DocNum, @Status = Status, @StockPosted = StockPosted, @OldCard = CardCode, @OldPayType = PayType,
           @OldAcct = AcctCode, @OldTotal = DocTotal
    FROM dbo.WJCRM_OPOR WITH (UPDLOCK) WHERE DocEntry = @DocEntry;
    IF @DocNum IS NULL THROW 50110, 'Purchase Order not found.', 1;
    IF @Status = 'L' THROW 50116, 'This Purchase Order is already invoiced - it cannot be edited.', 1;
    IF @Status <> 'O' THROW 50113, 'Only an open Purchase Order can be edited.', 1;

    -- 1. Reverse the old posting
    IF @StockPosted = 'Y'
    BEGIN
      UPDATE s SET OnHand = s.OnHand - l.Qty
      FROM dbo.WJCRM_OITW s WITH (UPDLOCK)
      INNER JOIN (SELECT l.ItemCode, l.WhsCode, SUM(l.Quantity) AS Qty FROM dbo.WJCRM_POR1 l
                  INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.InvntItem = 'Y'
                  WHERE l.DocEntry = @DocEntry GROUP BY l.ItemCode, l.WhsCode) l
        ON s.ItemCode = l.ItemCode AND s.WhsCode = l.WhsCode;

      INSERT INTO dbo.WJCRM_OINM (TransType, DocEntry, DocNum, ItemCode, WhsCode, OutQty, Price, CreatedBy)
      SELECT 'PO-EDIT', @DocEntry, @DocNum, l.ItemCode, l.WhsCode, l.Quantity, l.Price, @ActionBy
      FROM dbo.WJCRM_POR1 l INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.InvntItem = 'Y'
      WHERE l.DocEntry = @DocEntry;

      IF @OldPayType = 'Credit'
      BEGIN
        UPDATE dbo.WJCRM_OACT SET Balance = Balance - @OldTotal WHERE AcctCode = @OldAcct;
        INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
        VALUES ('PO-EDIT', @DocEntry, @DocNum, @OldAcct, @OldTotal, 'PO ' + CAST(@DocNum AS NVARCHAR(20)) + ' edited - old value reversed', @ActionBy);
      END
      ELSE
      BEGIN
        UPDATE dbo.WJCRM_OACT SET Balance = Balance + @OldTotal WHERE AcctCode = @OldAcct;
        INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
        VALUES ('PO-EDIT', @DocEntry, @DocNum, @OldAcct, @OldTotal, 'PO ' + CAST(@DocNum AS NVARCHAR(20)) + ' edited - old value reversed', @ActionBy);
      END
    END

    UPDATE dbo.WJCRM_OCRD SET TotalPOAmount = TotalPOAmount - @OldTotal WHERE CardCode = @OldCard;

    -- 2. Replace header + lines
    UPDATE dbo.WJCRM_OPOR
       SET DocDate = @DocDate, CardCode = @CardCode, CardName = @CardName, PayType = @PayType, AcctCode = @AcctCode,
           Remarks = @Remarks, SubTotal = @SubTotal, Discount = ISNULL(@Discount, 0), RoundOff = ISNULL(@RoundOff, 0),
           DocTotal = @DocTotal, UpdatedBy = @ActionBy, UpdatedOn = GETDATE()
     WHERE DocEntry = @DocEntry;

    DELETE FROM dbo.WJCRM_POR1 WHERE DocEntry = @DocEntry;
    INSERT INTO dbo.WJCRM_POR1 (DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, Price, LineTotal)
    SELECT @DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, Price, LineTotal FROM @L;

    -- 3. Post the new values
    IF @StockPosted = 'Y'
    BEGIN
      MERGE dbo.WJCRM_OITW AS t
      USING (SELECT ItemCode, WhsCode, SUM(Quantity) AS Qty FROM @L WHERE InvntItem = 'Y' GROUP BY ItemCode, WhsCode) AS s
        ON t.ItemCode = s.ItemCode AND t.WhsCode = s.WhsCode
      WHEN MATCHED THEN UPDATE SET OnHand = t.OnHand + s.Qty
      WHEN NOT MATCHED THEN INSERT (ItemCode, WhsCode, OnHand) VALUES (s.ItemCode, s.WhsCode, s.Qty);

      INSERT INTO dbo.WJCRM_OINM (TransType, DocEntry, DocNum, ItemCode, WhsCode, InQty, Price, CreatedBy)
      SELECT 'PO', @DocEntry, @DocNum, ItemCode, WhsCode, Quantity, Price, @ActionBy FROM @L WHERE InvntItem = 'Y';

      SELECT TOP 1 @Short = s.ItemCode + ' in ' + s.WhsCode
      FROM dbo.WJCRM_OITW s
      WHERE s.OnHand < 0
        AND EXISTS (SELECT 1 FROM dbo.WJCRM_OINM m WHERE m.TransType = 'PO-EDIT' AND m.DocEntry = @DocEntry
                      AND m.ItemCode = s.ItemCode AND m.WhsCode = s.WhsCode);
      IF @Short IS NOT NULL
      BEGIN
        SET @Short = N'Cannot reduce ' + @Short + ' - that stock has already been sold.';
        THROW 50114, @Short, 1;
      END

      IF @PayType = 'Credit'
      BEGIN
        UPDATE dbo.WJCRM_OACT SET Balance = Balance + @DocTotal WHERE AcctCode = @AcctCode;
        INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Remarks, CreatedBy)
        VALUES ('PO', @DocEntry, @DocNum, @AcctCode, @DocTotal, 'PO ' + CAST(@DocNum AS NVARCHAR(20)) + ' - ' + @CardName + ' (edited)', @ActionBy);
      END
      ELSE
      BEGIN
        UPDATE dbo.WJCRM_OACT SET Balance = Balance - @DocTotal WHERE AcctCode = @AcctCode;
        INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Credit, Remarks, CreatedBy)
        VALUES ('PO', @DocEntry, @DocNum, @AcctCode, @DocTotal, 'PO ' + CAST(@DocNum AS NVARCHAR(20)) + ' - ' + @CardName + ' (edited)', @ActionBy);
      END
      EXEC dbo.WJCRM_SP_JE_Link @Origin = 'PO', @DocEntry = @DocEntry, @DocNum = @DocNum, @RefDate = @DocDate,
           @Remarks = N'Purchase Order edited', @ActionBy = @ActionBy;
    END

    UPDATE dbo.WJCRM_OCRD SET TotalPOAmount = TotalPOAmount + @DocTotal WHERE CardCode = @CardCode;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH

  SELECT @DocEntry AS DocEntry, @DocNum AS DocNum, @DocTotal AS DocTotal;
END
GO
