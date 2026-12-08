/* =========================================================================
   WJCRM - 006 Stored procedures: Stock report, Dashboard
   ========================================================================= */

IF OBJECT_ID('dbo.WJCRM_SP_Stock_Report', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Stock_Report;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Stock_Report
  @Search      NVARCHAR(100) = '',
  @WhsCode     NVARCHAR(20) = '',
  @HideZero    BIT = 0
AS
BEGIN
  SET NOCOUNT ON;
  -- Committed = quantity on open Sales Orders that is still pending its Sales Invoice.
  SELECT ROW_NUMBER() OVER (ORDER BY i.ItemCode, w.WhsCode) AS SNo,
         i.ItemCode, i.ItemName, i.UOM, s.WhsCode, w.WhsName, s.OnHand AS TotalStock,
         ISNULL(c.Committed, 0) AS Committed, s.OnHand - ISNULL(c.Committed, 0) AS Available
  FROM dbo.WJCRM_OITW s
  INNER JOIN dbo.WJCRM_OITM i ON i.ItemCode = s.ItemCode
  INNER JOIN dbo.WJCRM_OWHS w ON w.WhsCode = s.WhsCode
  LEFT JOIN (SELECT l.ItemCode, l.WhsCode, SUM(l.Quantity) AS Committed
             FROM dbo.WJCRM_RDR1 l INNER JOIN dbo.WJCRM_ORDR h ON h.DocEntry = l.DocEntry
             WHERE h.Status = 'O' AND h.StockPosted = 'N'
             GROUP BY l.ItemCode, l.WhsCode) c ON c.ItemCode = s.ItemCode AND c.WhsCode = s.WhsCode
  WHERE (@Search = '' OR i.ItemCode LIKE '%' + @Search + '%' OR i.ItemName LIKE '%' + @Search + '%')
    AND (@WhsCode = '' OR s.WhsCode = @WhsCode)
    AND (@HideZero = 0 OR s.OnHand <> 0)
  ORDER BY i.ItemCode, w.WhsCode;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Dashboard', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Dashboard;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Dashboard
  @AnyDateInMonth DATE = NULL
AS
BEGIN
  SET NOCOUNT ON;
  DECLARE @From DATE = DATEFROMPARTS(YEAR(ISNULL(@AnyDateInMonth, GETDATE())), MONTH(ISNULL(@AnyDateInMonth, GETDATE())), 1);
  DECLARE @To DATE = EOMONTH(@From);

  -- 1) Headline totals for the month
  SELECT
    ISNULL((SELECT SUM(DocTotal) FROM dbo.WJCRM_OINV WHERE Status = 'O' AND DocDate BETWEEN @From AND @To), 0)
      + ISNULL((SELECT SUM(DocTotal) FROM dbo.WJCRM_ORDR WHERE Status = 'O' AND StockPosted = 'Y' AND DocDate BETWEEN @From AND @To), 0) AS TotalSales,
    ISNULL((SELECT SUM(DocTotal) FROM dbo.WJCRM_OPCH WHERE Status = 'O' AND DocDate BETWEEN @From AND @To), 0)
      + ISNULL((SELECT SUM(DocTotal) FROM dbo.WJCRM_OPOR WHERE Status = 'O' AND StockPosted = 'Y' AND DocDate BETWEEN @From AND @To), 0) AS TotalPurchase,
    (SELECT COUNT(*) FROM dbo.WJCRM_OINV WHERE Status = 'O' AND DocDate BETWEEN @From AND @To)
      + (SELECT COUNT(*) FROM dbo.WJCRM_ORDR WHERE Status = 'O' AND StockPosted = 'Y' AND DocDate BETWEEN @From AND @To) AS SalesCount,
    (SELECT COUNT(*) FROM dbo.WJCRM_OPCH WHERE Status = 'O' AND DocDate BETWEEN @From AND @To)
      + (SELECT COUNT(*) FROM dbo.WJCRM_OPOR WHERE Status = 'O' AND StockPosted = 'Y' AND DocDate BETWEEN @From AND @To) AS PurchaseCount,
    ISNULL((SELECT SUM(Balance) FROM dbo.WJCRM_OINV WHERE Status = 'O'), 0)
      + ISNULL((SELECT SUM(Balance) FROM dbo.WJCRM_ORDR WHERE Status = 'O' AND StockPosted = 'Y'), 0) AS SalesOutstanding,
    (SELECT COUNT(*) FROM dbo.WJCRM_ORDR WHERE Status = 'O' AND StockPosted = 'N') AS OpenOrderCount,
    ISNULL((SELECT SUM(DocTotal) FROM dbo.WJCRM_ORDR WHERE Status = 'O' AND StockPosted = 'N'), 0) AS OpenOrderValue,
    (SELECT COUNT(*) FROM dbo.WJCRM_OQUT WHERE Status = 'O') AS OpenQuoteCount,
    (SELECT COUNT(*) FROM dbo.WJCRM_OITM WHERE Active = 'Y') AS ItemCount,
    ISNULL((SELECT SUM(OnHand) FROM dbo.WJCRM_OITW), 0) AS TotalStockQty,
    ISNULL((SELECT SUM(Balance) FROM dbo.WJCRM_OACT WHERE IsCash = 'Y' AND Active = 'Y'), 0) AS CashBalance,
    ISNULL((SELECT SUM(Balance) FROM dbo.WJCRM_OACT WHERE IsUPI = 'Y' AND Active = 'Y'), 0) AS UPIBalance,
    @From AS FromDate, @To AS ToDate;

  -- 2) Item-wise sales this month
  SELECT TOP 10 x.ItemCode, MAX(x.ItemName) AS ItemName, SUM(x.Quantity) AS Quantity, SUM(x.LineTotal) AS Amount
  FROM (
    SELECT l.ItemCode, l.ItemName, l.Quantity, l.LineTotal
    FROM dbo.WJCRM_INV1 l INNER JOIN dbo.WJCRM_OINV h ON h.DocEntry = l.DocEntry
    WHERE h.Status = 'O' AND h.DocDate BETWEEN @From AND @To
    UNION ALL
    SELECT l.ItemCode, l.ItemName, l.Quantity, l.LineTotal
    FROM dbo.WJCRM_RDR1 l INNER JOIN dbo.WJCRM_ORDR h ON h.DocEntry = l.DocEntry
    WHERE h.Status = 'O' AND h.StockPosted = 'Y' AND h.DocDate BETWEEN @From AND @To
  ) x
  GROUP BY x.ItemCode ORDER BY SUM(x.LineTotal) DESC;

  -- 3) Item-wise purchase this month
  SELECT TOP 10 x.ItemCode, MAX(x.ItemName) AS ItemName, SUM(x.Quantity) AS Quantity, SUM(x.LineTotal) AS Amount
  FROM (
    SELECT l.ItemCode, l.ItemName, l.Quantity, l.LineTotal
    FROM dbo.WJCRM_PCH1 l INNER JOIN dbo.WJCRM_OPCH h ON h.DocEntry = l.DocEntry
    WHERE h.Status = 'O' AND h.DocDate BETWEEN @From AND @To
    UNION ALL
    SELECT l.ItemCode, l.ItemName, l.Quantity, l.LineTotal
    FROM dbo.WJCRM_POR1 l INNER JOIN dbo.WJCRM_OPOR h ON h.DocEntry = l.DocEntry
    WHERE h.Status = 'O' AND h.StockPosted = 'Y' AND h.DocDate BETWEEN @From AND @To
  ) x
  GROUP BY x.ItemCode ORDER BY SUM(x.LineTotal) DESC;

  -- 4) Last 6 months trend
  ;WITH m AS (
    SELECT DATEADD(MONTH, -n, @From) AS MonthStart
    FROM (VALUES (0),(1),(2),(3),(4),(5)) v(n)
  )
  SELECT CONVERT(CHAR(7), m.MonthStart, 120) AS MonthKey,
         ISNULL((SELECT SUM(DocTotal) FROM dbo.WJCRM_OINV WHERE Status = 'O'
                 AND DocDate BETWEEN m.MonthStart AND EOMONTH(m.MonthStart)), 0)
         + ISNULL((SELECT SUM(DocTotal) FROM dbo.WJCRM_ORDR WHERE Status = 'O' AND StockPosted = 'Y'
                 AND DocDate BETWEEN m.MonthStart AND EOMONTH(m.MonthStart)), 0) AS Sales,
         ISNULL((SELECT SUM(DocTotal) FROM dbo.WJCRM_OPCH WHERE Status = 'O'
                 AND DocDate BETWEEN m.MonthStart AND EOMONTH(m.MonthStart)), 0)
         + ISNULL((SELECT SUM(DocTotal) FROM dbo.WJCRM_OPOR WHERE Status = 'O' AND StockPosted = 'Y'
                 AND DocDate BETWEEN m.MonthStart AND EOMONTH(m.MonthStart)), 0) AS Purchase
  FROM m ORDER BY m.MonthStart;

  -- 5) Low stock (total across warehouses <= 5)
  SELECT TOP 10 i.ItemCode, i.ItemName, ISNULL(SUM(s.OnHand), 0) AS TotalStock
  FROM dbo.WJCRM_OITM i LEFT JOIN dbo.WJCRM_OITW s ON s.ItemCode = i.ItemCode
  WHERE i.Active = 'Y' AND i.InvntItem = 'Y'
  GROUP BY i.ItemCode, i.ItemName
  HAVING ISNULL(SUM(s.OnHand), 0) <= 5
  ORDER BY ISNULL(SUM(s.OnHand), 0), i.ItemCode;
END
GO
