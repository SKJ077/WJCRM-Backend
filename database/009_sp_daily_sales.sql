/* =========================================================================
   WJCRM - 009 Stored procedures: Daily Sales Order (ODSO / DSO1)
   A running sheet per customer - one line per delivery date. It posts nothing
   (no stock, no accounts, no BP total). "Convert to Sales Order" opens the
   Sales Order screen with the lines summed per item + warehouse
   (WJCRM_SP_DSO_SOLines); WJCRM_SP_SO_Add @BaseDailyEntry then closes it
   (Status L). Cancelling that Sales Order re-opens it.
   Status: O = open, L = closed (converted to SO), C = cancelled.
   ========================================================================= */

IF OBJECT_ID('dbo.WJCRM_SP_DSO_List', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_DSO_List;
GO
CREATE PROCEDURE dbo.WJCRM_SP_DSO_List
  @Search   NVARCHAR(100) = '',
  @FromDate DATE = NULL,
  @ToDate   DATE = NULL,
  @Status   CHAR(1) = ''
AS
BEGIN
  SET NOCOUNT ON;
  SELECT h.DocEntry, h.DocNum, h.DocDate, h.CardCode, h.CustomerName, h.Mobile, h.DocTotal, h.Status,
         h.CreatedBy, h.CreatedOn, h.TargetSOEntry, s.DocNum AS TargetSONum,
         (SELECT COUNT(*) FROM dbo.WJCRM_DSO1 l WHERE l.DocEntry = h.DocEntry) AS LineCount,
         (SELECT MIN(l.LineDate) FROM dbo.WJCRM_DSO1 l WHERE l.DocEntry = h.DocEntry) AS FirstDate,
         (SELECT MAX(l.LineDate) FROM dbo.WJCRM_DSO1 l WHERE l.DocEntry = h.DocEntry) AS LastDate
  FROM dbo.WJCRM_ODSO h
  LEFT JOIN dbo.WJCRM_ORDR s ON s.DocEntry = h.TargetSOEntry
  WHERE (@Search = '' OR CAST(h.DocNum AS NVARCHAR(20)) = @Search OR h.CustomerName LIKE '%' + @Search + '%'
         OR h.Mobile LIKE '%' + @Search + '%' OR h.CardCode LIKE '%' + @Search + '%')
    AND (@FromDate IS NULL OR h.DocDate >= @FromDate)
    AND (@ToDate IS NULL OR h.DocDate <= @ToDate)
    AND (@Status = '' OR h.Status = @Status)
  ORDER BY h.DocEntry DESC;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_DSO_Get', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_DSO_Get;
GO
CREATE PROCEDURE dbo.WJCRM_SP_DSO_Get
  @DocEntry INT
AS
BEGIN
  SET NOCOUNT ON;
  SELECT h.*, s.DocNum AS TargetSONum
  FROM dbo.WJCRM_ODSO h
  LEFT JOIN dbo.WJCRM_ORDR s ON s.DocEntry = h.TargetSOEntry
  WHERE h.DocEntry = @DocEntry;

  SELECT l.LineNum, l.LineDate, l.ItemCode, l.ItemName, l.WhsCode, w.WhsName, l.Quantity, l.Price, l.LineTotal
  FROM dbo.WJCRM_DSO1 l
  LEFT JOIN dbo.WJCRM_OWHS w ON w.WhsCode = l.WhsCode
  WHERE l.DocEntry = @DocEntry ORDER BY l.LineNum;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_DSO_NextNum', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_DSO_NextNum;
GO
CREATE PROCEDURE dbo.WJCRM_SP_DSO_NextNum
AS
BEGIN
  SET NOCOUNT ON;
  SELECT ISNULL(MAX(DocNum), 1000) + 1 AS NextNum FROM dbo.WJCRM_ODSO;
END
GO

/*
 * Add (@DocEntry = 0) or edit an open Daily Sales Order. It posts nothing, so on edit
 * the header and lines are simply replaced.
 */
IF OBJECT_ID('dbo.WJCRM_SP_DSO_Save', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_DSO_Save;
GO
CREATE PROCEDURE dbo.WJCRM_SP_DSO_Save
  @DocEntry     INT = 0,
  @DocDate      DATE,
  @CardCode     NVARCHAR(30) = NULL,
  @CustomerName NVARCHAR(200),
  @Mobile       NVARCHAR(20) = NULL,
  @Remarks      NVARCHAR(500) = NULL,
  @Lines        NVARCHAR(MAX),          -- JSON: [{ "lineDate", "itemCode", "whsCode", "quantity", "price" }]
  @ActionBy     NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;

  IF @CardCode = '' SET @CardCode = NULL;
  IF @CardCode IS NOT NULL
  BEGIN
    IF NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode AND Active = 'Y')
      THROW 50500, 'Customer code is not valid or inactive.', 1;
    IF ISNULL(@CustomerName, '') = ''
      SELECT @CustomerName = CardName FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode;
  END
  IF ISNULL(LTRIM(@CustomerName), '') = '' THROW 50501, 'Customer name is required.', 1;

  DECLARE @L TABLE (LineNum INT IDENTITY(0,1), LineDate DATE, ItemCode NVARCHAR(50), WhsCode NVARCHAR(20),
                    Quantity DECIMAL(19,4), Price DECIMAL(19,4), ItemName NVARCHAR(200), LineTotal DECIMAL(19,2));
  INSERT INTO @L (LineDate, ItemCode, WhsCode, Quantity, Price)
  SELECT ISNULL(lineDate, @DocDate), itemCode, whsCode, quantity, price
  FROM OPENJSON(@Lines) WITH (lineDate DATE '$.lineDate', itemCode NVARCHAR(50) '$.itemCode', whsCode NVARCHAR(20) '$.whsCode',
                              quantity DECIMAL(19,4) '$.quantity', price DECIMAL(19,4) '$.price')
  WHERE ISNULL(itemCode, '') <> '';

  IF NOT EXISTS (SELECT 1 FROM @L) THROW 50505, 'Add at least one item line.', 1;
  IF EXISTS (SELECT 1 FROM @L WHERE ISNULL(Quantity, 0) <= 0 OR ISNULL(Price, 0) < 0)
    THROW 50506, 'Quantity must be greater than zero and price cannot be negative.', 1;

  UPDATE l SET ItemName = i.ItemName, LineTotal = ROUND(l.Quantity * l.Price, 2)
  FROM @L l INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = l.ItemCode AND i.Active = 'Y'
    AND (i.SellItem = 'Y' OR (i.SellItem = 'N' AND i.PrchseItem = 'N' AND i.InvntItem = 'N'));
  IF EXISTS (SELECT 1 FROM @L WHERE ItemName IS NULL) THROW 50507, 'One or more items are not valid, inactive or not a Sales / Service item.', 1;
  IF EXISTS (SELECT 1 FROM @L l WHERE NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OWHS w WHERE w.WhsCode = l.WhsCode AND w.Active = 'Y'))
    THROW 50508, 'Select a valid warehouse on every line.', 1;

  DECLARE @DocTotal DECIMAL(19,2) = (SELECT SUM(LineTotal) FROM @L);
  DECLARE @DocNum INT, @Status CHAR(1);

  BEGIN TRY
  BEGIN TRAN;
    IF ISNULL(@DocEntry, 0) = 0
    BEGIN
      SELECT @DocNum = ISNULL(MAX(DocNum), 1000) + 1 FROM dbo.WJCRM_ODSO WITH (UPDLOCK, HOLDLOCK);
      INSERT INTO dbo.WJCRM_ODSO (DocNum, DocDate, CardCode, CustomerName, Mobile, Remarks, DocTotal, Status, CreatedBy)
      VALUES (@DocNum, @DocDate, @CardCode, @CustomerName, @Mobile, @Remarks, @DocTotal, 'O', @ActionBy);
      SET @DocEntry = SCOPE_IDENTITY();
    END
    ELSE
    BEGIN
      SELECT @DocNum = DocNum, @Status = Status FROM dbo.WJCRM_ODSO WITH (UPDLOCK) WHERE DocEntry = @DocEntry;
      IF @DocNum IS NULL THROW 50515, 'Daily Sales Order not found.', 1;
      IF @Status <> 'O' THROW 50516, 'Only an open Daily Sales Order can be edited.', 1;

      UPDATE dbo.WJCRM_ODSO
         SET DocDate = @DocDate, CardCode = @CardCode, CustomerName = @CustomerName, Mobile = @Mobile,
             Remarks = @Remarks, DocTotal = @DocTotal, UpdatedBy = @ActionBy, UpdatedOn = GETDATE()
       WHERE DocEntry = @DocEntry;
      DELETE FROM dbo.WJCRM_DSO1 WHERE DocEntry = @DocEntry;
    END

    INSERT INTO dbo.WJCRM_DSO1 (DocEntry, LineNum, LineDate, ItemCode, ItemName, WhsCode, Quantity, Price, LineTotal)
    SELECT @DocEntry, LineNum, LineDate, ItemCode, ItemName, WhsCode, Quantity, Price, LineTotal FROM @L;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH

  SELECT @DocEntry AS DocEntry, @DocNum AS DocNum, @DocTotal AS DocTotal;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_DSO_Cancel', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_DSO_Cancel;
GO
CREATE PROCEDURE dbo.WJCRM_SP_DSO_Cancel
  @DocEntry INT,
  @ActionBy NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  DECLARE @DocNum INT, @Status CHAR(1);
  SELECT @DocNum = DocNum, @Status = Status FROM dbo.WJCRM_ODSO WHERE DocEntry = @DocEntry;
  IF @DocNum IS NULL THROW 50520, 'Daily Sales Order not found.', 1;
  IF @Status = 'L' THROW 50521, 'This Daily Sales Order is already converted to a Sales Order - cancel that order first.', 1;
  IF @Status <> 'O' THROW 50522, 'Daily Sales Order is already cancelled.', 1;

  UPDATE dbo.WJCRM_ODSO SET Status = 'C', CancelledBy = @ActionBy, CancelledOn = GETDATE() WHERE DocEntry = @DocEntry;
  SELECT @DocEntry AS DocEntry, @DocNum AS DocNum;
END
GO

/*
 * Lines for "Convert to Sales Order": summed per item + warehouse (product-wise).
 * Price = total / qty so the Sales Order total matches the daily sheet, plus the Last PO Price.
 */
IF OBJECT_ID('dbo.WJCRM_SP_DSO_SOLines', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_DSO_SOLines;
GO
CREATE PROCEDURE dbo.WJCRM_SP_DSO_SOLines
  @DocEntry INT
AS
BEGIN
  SET NOCOUNT ON;
  SELECT g.ItemCode, g.ItemName, g.WhsCode, w.WhsName, g.Quantity,
         CAST(CASE WHEN g.Quantity = 0 THEN 0 ELSE g.LineTotal / g.Quantity END AS DECIMAL(19,4)) AS Price,
         g.LineTotal,
         dbo.WJCRM_FN_LastPOPrice(g.ItemCode) AS LastPOPrice
  FROM (SELECT l.ItemCode, MAX(l.ItemName) AS ItemName, l.WhsCode, MIN(l.LineNum) AS FirstLine,
               SUM(l.Quantity) AS Quantity, SUM(l.LineTotal) AS LineTotal
        FROM dbo.WJCRM_DSO1 l WHERE l.DocEntry = @DocEntry
        GROUP BY l.ItemCode, l.WhsCode) g
  LEFT JOIN dbo.WJCRM_OWHS w ON w.WhsCode = g.WhsCode
  ORDER BY g.FirstLine;
END
GO

/*
 * Dashboard - Daily Sales Order details for one month (cancelled sheets are left out).
 *   1) totals   2) day-wise sales   3) item-wise sales   4) open sheets waiting to be converted
 */
IF OBJECT_ID('dbo.WJCRM_SP_Dashboard_Daily', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Dashboard_Daily;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Dashboard_Daily
  @AnyDateInMonth DATE = NULL
AS
BEGIN
  SET NOCOUNT ON;
  DECLARE @Today DATE = CAST(GETDATE() AS DATE);
  DECLARE @From DATE = DATEFROMPARTS(YEAR(ISNULL(@AnyDateInMonth, @Today)), MONTH(ISNULL(@AnyDateInMonth, @Today)), 1);
  DECLARE @To DATE = EOMONTH(@From);

  -- 1) Totals
  SELECT
    ISNULL((SELECT SUM(l.LineTotal) FROM dbo.WJCRM_DSO1 l INNER JOIN dbo.WJCRM_ODSO h ON h.DocEntry = l.DocEntry
            WHERE h.Status <> 'C' AND l.LineDate BETWEEN @From AND @To), 0) AS MonthAmount,
    ISNULL((SELECT SUM(l.Quantity) FROM dbo.WJCRM_DSO1 l INNER JOIN dbo.WJCRM_ODSO h ON h.DocEntry = l.DocEntry
            WHERE h.Status <> 'C' AND l.LineDate BETWEEN @From AND @To), 0) AS MonthQty,
    (SELECT COUNT(*) FROM dbo.WJCRM_DSO1 l INNER JOIN dbo.WJCRM_ODSO h ON h.DocEntry = l.DocEntry
            WHERE h.Status <> 'C' AND l.LineDate BETWEEN @From AND @To) AS MonthLines,
    ISNULL((SELECT SUM(l.LineTotal) FROM dbo.WJCRM_DSO1 l INNER JOIN dbo.WJCRM_ODSO h ON h.DocEntry = l.DocEntry
            WHERE h.Status <> 'C' AND l.LineDate = @Today), 0) AS TodayAmount,
    ISNULL((SELECT SUM(l.Quantity) FROM dbo.WJCRM_DSO1 l INNER JOIN dbo.WJCRM_ODSO h ON h.DocEntry = l.DocEntry
            WHERE h.Status <> 'C' AND l.LineDate = @Today), 0) AS TodayQty,
    (SELECT COUNT(DISTINCT h.DocEntry) FROM dbo.WJCRM_DSO1 l INNER JOIN dbo.WJCRM_ODSO h ON h.DocEntry = l.DocEntry
            WHERE h.Status <> 'C' AND l.LineDate = @Today) AS TodayCustomers,
    (SELECT COUNT(*) FROM dbo.WJCRM_ODSO WHERE Status = 'O') AS OpenCount,
    ISNULL((SELECT SUM(DocTotal) FROM dbo.WJCRM_ODSO WHERE Status = 'O'), 0) AS OpenAmount,
    (SELECT COUNT(*) FROM dbo.WJCRM_ODSO h INNER JOIN dbo.WJCRM_ORDR s ON s.DocEntry = h.TargetSOEntry
            WHERE h.Status = 'L' AND s.DocDate BETWEEN @From AND @To) AS ConvertedCount,
    ISNULL((SELECT SUM(s.DocTotal) FROM dbo.WJCRM_ODSO h INNER JOIN dbo.WJCRM_ORDR s ON s.DocEntry = h.TargetSOEntry
            WHERE h.Status = 'L' AND s.DocDate BETWEEN @From AND @To), 0) AS ConvertedAmount,
    @From AS FromDate, @To AS ToDate;

  -- 2) Day-wise sales (every day of the month, zero when nothing was delivered)
  ;WITH d AS (
    SELECT @From AS D
    UNION ALL SELECT DATEADD(DAY, 1, D) FROM d WHERE D < @To
  )
  SELECT d.D AS SaleDate,
         ISNULL(SUM(x.Quantity), 0) AS Quantity,
         ISNULL(SUM(x.LineTotal), 0) AS Amount,
         COUNT(DISTINCT x.DocEntry) AS Customers
  FROM d
  LEFT JOIN (SELECT l.LineDate, l.Quantity, l.LineTotal, l.DocEntry
             FROM dbo.WJCRM_DSO1 l INNER JOIN dbo.WJCRM_ODSO h ON h.DocEntry = l.DocEntry
             WHERE h.Status <> 'C') x ON x.LineDate = d.D
  GROUP BY d.D
  ORDER BY d.D
  OPTION (MAXRECURSION 40);

  -- 3) Item-wise daily sales this month
  SELECT TOP 10 l.ItemCode, MAX(l.ItemName) AS ItemName, SUM(l.Quantity) AS Quantity, SUM(l.LineTotal) AS Amount
  FROM dbo.WJCRM_DSO1 l INNER JOIN dbo.WJCRM_ODSO h ON h.DocEntry = l.DocEntry
  WHERE h.Status <> 'C' AND l.LineDate BETWEEN @From AND @To
  GROUP BY l.ItemCode ORDER BY SUM(l.LineTotal) DESC;

  -- 4) Open sheets waiting to be converted to a Sales Order (biggest first)
  SELECT TOP 10 h.DocEntry, h.DocNum, h.CustomerName, h.Mobile, h.DocTotal,
         (SELECT MIN(l.LineDate) FROM dbo.WJCRM_DSO1 l WHERE l.DocEntry = h.DocEntry) AS FirstDate,
         (SELECT MAX(l.LineDate) FROM dbo.WJCRM_DSO1 l WHERE l.DocEntry = h.DocEntry) AS LastDate
  FROM dbo.WJCRM_ODSO h
  WHERE h.Status = 'O'
  ORDER BY h.DocTotal DESC, h.DocEntry DESC;
END
GO
