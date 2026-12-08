/* =========================================================================
   WJCRM - 007 Stored procedures: Sales Quotation (OQUT / QUT1)
   A quotation posts nothing (no stock, no accounts). "Copy to Sales Order"
   (WJCRM_SP_SO_Add @BaseQuoteEntry) closes it (Status L); cancelling that
   Sales Order re-opens it.
   Status: O = open, L = closed (copied to SO), C = cancelled.
   ========================================================================= */

IF OBJECT_ID('dbo.WJCRM_SP_QT_List', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_QT_List;
GO
CREATE PROCEDURE dbo.WJCRM_SP_QT_List
  @Search   NVARCHAR(100) = '',
  @FromDate DATE = NULL,
  @ToDate   DATE = NULL,
  @Status   CHAR(1) = ''
AS
BEGIN
  SET NOCOUNT ON;
  SELECT h.DocEntry, h.DocNum, h.DocDate, h.ValidUntil, h.CardCode, h.CustomerName, h.Mobile,
         h.SubTotal, h.Discount, h.RoundOff, h.DocTotal, h.Status, h.CreatedBy, h.CreatedOn,
         h.TargetSOEntry, s.DocNum AS TargetSONum,
         (SELECT COUNT(*) FROM dbo.WJCRM_QUT1 l WHERE l.DocEntry = h.DocEntry) AS LineCount
  FROM dbo.WJCRM_OQUT h
  LEFT JOIN dbo.WJCRM_ORDR s ON s.DocEntry = h.TargetSOEntry
  WHERE (@Search = '' OR CAST(h.DocNum AS NVARCHAR(20)) = @Search OR h.CustomerName LIKE '%' + @Search + '%'
         OR h.Mobile LIKE '%' + @Search + '%' OR h.CardCode LIKE '%' + @Search + '%')
    AND (@FromDate IS NULL OR h.DocDate >= @FromDate)
    AND (@ToDate IS NULL OR h.DocDate <= @ToDate)
    AND (@Status = '' OR h.Status = @Status)
  ORDER BY h.DocEntry DESC;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_QT_Get', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_QT_Get;
GO
CREATE PROCEDURE dbo.WJCRM_SP_QT_Get
  @DocEntry INT
AS
BEGIN
  SET NOCOUNT ON;
  SELECT h.*, s.DocNum AS TargetSONum
  FROM dbo.WJCRM_OQUT h
  LEFT JOIN dbo.WJCRM_ORDR s ON s.DocEntry = h.TargetSOEntry
  WHERE h.DocEntry = @DocEntry;

  SELECT l.LineNum, l.ItemCode, l.ItemName, l.WhsCode, w.WhsName, l.Quantity, l.Price, l.LineTotal
  FROM dbo.WJCRM_QUT1 l
  LEFT JOIN dbo.WJCRM_OWHS w ON w.WhsCode = l.WhsCode
  WHERE l.DocEntry = @DocEntry ORDER BY l.LineNum;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_QT_NextNum', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_QT_NextNum;
GO
CREATE PROCEDURE dbo.WJCRM_SP_QT_NextNum
AS
BEGIN
  SET NOCOUNT ON;
  SELECT ISNULL(MAX(DocNum), 1000) + 1 AS NextNum FROM dbo.WJCRM_OQUT;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_QT_Add', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_QT_Add;
GO
CREATE PROCEDURE dbo.WJCRM_SP_QT_Add
  @DocDate      DATE,
  @ValidUntil   DATE = NULL,
  @CardCode     NVARCHAR(30) = NULL,
  @CustomerName NVARCHAR(200),
  @Mobile       NVARCHAR(20) = NULL,
  @Remarks      NVARCHAR(500) = NULL,
  @Discount     DECIMAL(19,2) = 0,
  @RoundOff     DECIMAL(19,2) = 0,
  @Lines        NVARCHAR(MAX),          -- JSON: [{ "itemCode", "whsCode", "quantity", "price" }]
  @ActionBy     NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;

  IF @CardCode = '' SET @CardCode = NULL;
  IF @CardCode IS NOT NULL
  BEGIN
    IF NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode AND Active = 'Y')
      THROW 50300, 'Customer code is not valid or inactive.', 1;
    IF ISNULL(@CustomerName, '') = ''
      SELECT @CustomerName = CardName FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode;
  END
  IF ISNULL(LTRIM(@CustomerName), '') = '' THROW 50301, 'Customer name is required.', 1;
  IF @ValidUntil IS NOT NULL AND @ValidUntil < @DocDate THROW 50302, 'Valid Until cannot be before the quotation date.', 1;

  DECLARE @L TABLE (LineNum INT IDENTITY(0,1), ItemCode NVARCHAR(50), WhsCode NVARCHAR(20),
                    Quantity DECIMAL(19,4), Price DECIMAL(19,4), ItemName NVARCHAR(200), LineTotal DECIMAL(19,2));
  INSERT INTO @L (ItemCode, WhsCode, Quantity, Price)
  SELECT itemCode, whsCode, quantity, price
  FROM OPENJSON(@Lines) WITH (itemCode NVARCHAR(50) '$.itemCode', whsCode NVARCHAR(20) '$.whsCode',
                              quantity DECIMAL(19,4) '$.quantity', price DECIMAL(19,4) '$.price')
  WHERE ISNULL(itemCode, '') <> '';

  IF NOT EXISTS (SELECT 1 FROM @L) THROW 50305, 'Add at least one item line.', 1;
  IF EXISTS (SELECT 1 FROM @L WHERE ISNULL(Quantity, 0) <= 0 OR ISNULL(Price, 0) < 0)
    THROW 50306, 'Quantity must be greater than zero and price cannot be negative.', 1;

  UPDATE l SET ItemName = i.ItemName, LineTotal = ROUND(l.Quantity * l.Price, 2)
  FROM @L l INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.Active = 'Y'
    AND (i.SellItem = 'Y' OR (i.SellItem = 'N' AND i.PrchseItem = 'N' AND i.InvntItem = 'N'));
  IF EXISTS (SELECT 1 FROM @L WHERE ItemName IS NULL) THROW 50307, 'One or more items are not valid, inactive or not a Sales / Service item.', 1;
  IF EXISTS (SELECT 1 FROM @L l WHERE NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OWHS w WHERE w.WhsCode = l.WhsCode AND w.Active = 'Y'))
    THROW 50308, 'Select a valid warehouse on every line.', 1;

  DECLARE @SubTotal DECIMAL(19,2) = (SELECT SUM(LineTotal) FROM @L);
  DECLARE @DocTotal DECIMAL(19,2) = @SubTotal - ISNULL(@Discount, 0) + ISNULL(@RoundOff, 0);
  IF @DocTotal < 0 THROW 50309, 'Discount cannot be more than the total.', 1;

  DECLARE @DocEntry INT, @DocNum INT;
  BEGIN TRY
  BEGIN TRAN;
    SELECT @DocNum = ISNULL(MAX(DocNum), 1000) + 1 FROM dbo.WJCRM_OQUT WITH (UPDLOCK, HOLDLOCK);

    INSERT INTO dbo.WJCRM_OQUT (DocNum, DocDate, ValidUntil, CardCode, CustomerName, Mobile, Remarks,
                                SubTotal, Discount, RoundOff, DocTotal, Status, CreatedBy)
    VALUES (@DocNum, @DocDate, @ValidUntil, @CardCode, @CustomerName, @Mobile, @Remarks,
            @SubTotal, ISNULL(@Discount, 0), ISNULL(@RoundOff, 0), @DocTotal, 'O', @ActionBy);
    SET @DocEntry = SCOPE_IDENTITY();

    INSERT INTO dbo.WJCRM_QUT1 (DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, Price, LineTotal)
    SELECT @DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, Price, LineTotal FROM @L;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH

  SELECT @DocEntry AS DocEntry, @DocNum AS DocNum, @DocTotal AS DocTotal;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_QT_Cancel', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_QT_Cancel;
GO
CREATE PROCEDURE dbo.WJCRM_SP_QT_Cancel
  @DocEntry INT,
  @ActionBy NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  DECLARE @DocNum INT, @Status CHAR(1);
  SELECT @DocNum = DocNum, @Status = Status FROM dbo.WJCRM_OQUT WHERE DocEntry = @DocEntry;
  IF @DocNum IS NULL THROW 50320, 'Quotation not found.', 1;
  IF @Status = 'L' THROW 50321, 'This quotation is already copied to a Sales Order - cancel that order first.', 1;
  IF @Status <> 'O' THROW 50322, 'Quotation is already cancelled.', 1;

  UPDATE dbo.WJCRM_OQUT SET Status = 'C', CancelledBy = @ActionBy, CancelledOn = GETDATE() WHERE DocEntry = @DocEntry;
  SELECT @DocEntry AS DocEntry, @DocNum AS DocNum;
END
GO

/* Edit an open quotation - it posts nothing, so header + lines are simply replaced. */
IF OBJECT_ID('dbo.WJCRM_SP_QT_Update', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_QT_Update;
GO
CREATE PROCEDURE dbo.WJCRM_SP_QT_Update
  @DocEntry     INT,
  @DocDate      DATE,
  @ValidUntil   DATE = NULL,
  @CardCode     NVARCHAR(30) = NULL,
  @CustomerName NVARCHAR(200),
  @Mobile       NVARCHAR(20) = NULL,
  @Remarks      NVARCHAR(500) = NULL,
  @Discount     DECIMAL(19,2) = 0,
  @RoundOff     DECIMAL(19,2) = 0,
  @Lines        NVARCHAR(MAX),          -- JSON: [{ "itemCode", "whsCode", "quantity", "price" }]
  @ActionBy     NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;

  IF @CardCode = '' SET @CardCode = NULL;
  IF @CardCode IS NOT NULL
  BEGIN
    IF NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode AND Active = 'Y')
      THROW 50300, 'Customer code is not valid or inactive.', 1;
    IF ISNULL(@CustomerName, '') = ''
      SELECT @CustomerName = CardName FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode;
  END
  IF ISNULL(LTRIM(@CustomerName), '') = '' THROW 50301, 'Customer name is required.', 1;
  IF @ValidUntil IS NOT NULL AND @ValidUntil < @DocDate THROW 50302, 'Valid Until cannot be before the quotation date.', 1;

  DECLARE @L TABLE (LineNum INT IDENTITY(0,1), ItemCode NVARCHAR(50), WhsCode NVARCHAR(20),
                    Quantity DECIMAL(19,4), Price DECIMAL(19,4), ItemName NVARCHAR(200), LineTotal DECIMAL(19,2));
  INSERT INTO @L (ItemCode, WhsCode, Quantity, Price)
  SELECT itemCode, whsCode, quantity, price
  FROM OPENJSON(@Lines) WITH (itemCode NVARCHAR(50) '$.itemCode', whsCode NVARCHAR(20) '$.whsCode',
                              quantity DECIMAL(19,4) '$.quantity', price DECIMAL(19,4) '$.price')
  WHERE ISNULL(itemCode, '') <> '';

  IF NOT EXISTS (SELECT 1 FROM @L) THROW 50305, 'Add at least one item line.', 1;
  IF EXISTS (SELECT 1 FROM @L WHERE ISNULL(Quantity, 0) <= 0 OR ISNULL(Price, 0) < 0)
    THROW 50306, 'Quantity must be greater than zero and price cannot be negative.', 1;

  UPDATE l SET ItemName = i.ItemName, LineTotal = ROUND(l.Quantity * l.Price, 2)
  FROM @L l INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.Active = 'Y'
    AND (i.SellItem = 'Y' OR (i.SellItem = 'N' AND i.PrchseItem = 'N' AND i.InvntItem = 'N'));
  IF EXISTS (SELECT 1 FROM @L WHERE ItemName IS NULL) THROW 50307, 'One or more items are not valid, inactive or not a Sales / Service item.', 1;
  IF EXISTS (SELECT 1 FROM @L l WHERE NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OWHS w WHERE w.WhsCode = l.WhsCode AND w.Active = 'Y'))
    THROW 50308, 'Select a valid warehouse on every line.', 1;

  DECLARE @SubTotal DECIMAL(19,2) = (SELECT SUM(LineTotal) FROM @L);
  DECLARE @DocTotal DECIMAL(19,2) = @SubTotal - ISNULL(@Discount, 0) + ISNULL(@RoundOff, 0);
  IF @DocTotal < 0 THROW 50309, 'Discount cannot be more than the total.', 1;

  DECLARE @DocNum INT, @Status CHAR(1);
  BEGIN TRY
  BEGIN TRAN;
    SELECT @DocNum = DocNum, @Status = Status FROM dbo.WJCRM_OQUT WITH (UPDLOCK) WHERE DocEntry = @DocEntry;
    IF @DocNum IS NULL THROW 50315, 'Sales Quotation not found.', 1;
    IF @Status <> 'O' THROW 50316, 'Only an open quotation can be edited.', 1;

    UPDATE dbo.WJCRM_OQUT
       SET DocDate = @DocDate, ValidUntil = @ValidUntil, CardCode = @CardCode, CustomerName = @CustomerName,
           Mobile = @Mobile, Remarks = @Remarks, SubTotal = @SubTotal, Discount = ISNULL(@Discount, 0),
           RoundOff = ISNULL(@RoundOff, 0), DocTotal = @DocTotal, UpdatedBy = @ActionBy, UpdatedOn = GETDATE()
     WHERE DocEntry = @DocEntry;

    DELETE FROM dbo.WJCRM_QUT1 WHERE DocEntry = @DocEntry;
    INSERT INTO dbo.WJCRM_QUT1 (DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, Price, LineTotal)
    SELECT @DocEntry, LineNum, ItemCode, ItemName, WhsCode, Quantity, Price, LineTotal FROM @L;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH

  SELECT @DocEntry AS DocEntry, @DocNum AS DocNum, @DocTotal AS DocTotal;
END
GO
