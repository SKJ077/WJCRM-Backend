/* =========================================================================
   WJCRM - 003 Stored procedures: Warehouse, Item, Account, Business Partner
   ========================================================================= */

/* ---------------------------- WAREHOUSE ---------------------------- */
IF OBJECT_ID('dbo.WJCRM_SP_Whs_List', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Whs_List;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Whs_List
  @Search     NVARCHAR(100) = '',
  @ActiveOnly BIT = 0
AS
BEGIN
  SET NOCOUNT ON;
  SELECT w.WhsCode, w.WhsName, w.Location, w.Active, w.CreatedOn,
         ISNULL((SELECT SUM(OnHand) FROM dbo.WJCRM_OITW s WHERE s.WhsCode = w.WhsCode), 0) AS TotalStock
  FROM dbo.WJCRM_OWHS w
  WHERE (@Search = '' OR w.WhsCode LIKE '%' + @Search + '%' OR w.WhsName LIKE '%' + @Search + '%')
    AND (@ActiveOnly = 0 OR w.Active = 'Y')
  ORDER BY w.WhsCode;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Whs_Save', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Whs_Save;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Whs_Save
  @IsNew    BIT,
  @WhsCode  NVARCHAR(20),
  @WhsName  NVARCHAR(150),
  @Location NVARCHAR(200) = NULL,
  @Active   CHAR(1) = 'Y',
  @ActionBy NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  IF @IsNew = 1
  BEGIN
    IF EXISTS (SELECT 1 FROM dbo.WJCRM_OWHS WHERE WhsCode = @WhsCode)
      THROW 50040, 'Warehouse code already exists.', 1;
    INSERT INTO dbo.WJCRM_OWHS (WhsCode, WhsName, Location, Active, CreatedBy)
    VALUES (@WhsCode, @WhsName, @Location, @Active, @ActionBy);
  END
  ELSE
  BEGIN
    IF NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OWHS WHERE WhsCode = @WhsCode)
      THROW 50041, 'Warehouse not found.', 1;
    UPDATE dbo.WJCRM_OWHS SET WhsName = @WhsName, Location = @Location, Active = @Active,
           UpdatedBy = @ActionBy, UpdatedOn = GETDATE()
    WHERE WhsCode = @WhsCode;
  END
  SELECT @WhsCode AS WhsCode;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Whs_Delete', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Whs_Delete;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Whs_Delete
  @WhsCode NVARCHAR(20)
AS
BEGIN
  SET NOCOUNT ON;
  IF EXISTS (SELECT 1 FROM dbo.WJCRM_OITW WHERE WhsCode = @WhsCode)
     OR EXISTS (SELECT 1 FROM dbo.WJCRM_POR1 WHERE WhsCode = @WhsCode)
     OR EXISTS (SELECT 1 FROM dbo.WJCRM_RDR1 WHERE WhsCode = @WhsCode)
    THROW 50042, 'Warehouse is used by items or documents - set it Inactive instead.', 1;
  DELETE FROM dbo.WJCRM_OWHS WHERE WhsCode = @WhsCode;
END
GO

/* Last purchase price of an item (SAP flow PO -> Purchase Invoice):
   the newest line of a posted Purchase Invoice or of a Purchase Order that is open or invoiced
   (cancelled documents are ignored). Same date: the later-created document wins. */
IF OBJECT_ID('dbo.WJCRM_FN_LastPOPrice', 'FN') IS NOT NULL DROP FUNCTION dbo.WJCRM_FN_LastPOPrice;
GO
CREATE FUNCTION dbo.WJCRM_FN_LastPOPrice (@ItemCode NVARCHAR(50))
RETURNS DECIMAL(19,4)
AS
BEGIN
  RETURN (
    SELECT TOP 1 x.Price FROM (
      SELECT l.Price, h.DocDate, h.CreatedOn FROM dbo.WJCRM_PCH1 l
      INNER JOIN dbo.WJCRM_OPCH h ON h.DocEntry = l.DocEntry
      WHERE l.ItemCode = @ItemCode AND h.Status = 'O'
      UNION ALL
      SELECT l.Price, h.DocDate, h.CreatedOn FROM dbo.WJCRM_POR1 l
      INNER JOIN dbo.WJCRM_OPOR h ON h.DocEntry = l.DocEntry
      WHERE l.ItemCode = @ItemCode AND h.Status IN ('O', 'L')
    ) x
    ORDER BY x.DocDate DESC, x.CreatedOn DESC);
END
GO

/* ------------------------------ ITEM ------------------------------ */
IF OBJECT_ID('dbo.WJCRM_SP_Item_List', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Item_List;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Item_List
  @Search     NVARCHAR(100) = '',
  @ActiveOnly BIT = 0,
  @For        CHAR(1) = ''       -- '' all / S = sales documents / P = purchase documents (service items always allowed)
AS
BEGIN
  SET NOCOUNT ON;
  SELECT i.ItemCode, i.ItemName, i.UOM, i.Active, i.CreatedOn, i.SellItem, i.PrchseItem, i.InvntItem,
         CASE WHEN i.SellItem = 'N' AND i.PrchseItem = 'N' AND i.InvntItem = 'N' THEN 'Y' ELSE 'N' END AS IsService,
         ISNULL(s.TotalStock, 0) AS TotalStock,
         dbo.WJCRM_FN_LastPOPrice(i.ItemCode) AS LastPOPrice
  FROM dbo.WJCRM_OITM i
  OUTER APPLY (SELECT SUM(OnHand) AS TotalStock FROM dbo.WJCRM_OITW w WHERE w.ItemCode = i.ItemCode) s
  WHERE (@Search = '' OR i.ItemCode LIKE '%' + @Search + '%' OR i.ItemName LIKE '%' + @Search + '%')
    AND (@ActiveOnly = 0 OR i.Active = 'Y')
    AND (@For = ''
         OR (i.SellItem = 'N' AND i.PrchseItem = 'N' AND i.InvntItem = 'N')
         OR (@For = 'S' AND i.SellItem = 'Y') OR (@For = 'P' AND i.PrchseItem = 'Y'))
  ORDER BY i.ItemCode;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Item_Get', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Item_Get;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Item_Get
  @ItemCode NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SELECT ItemCode, ItemName, UOM, Active, SellItem, PrchseItem, InvntItem,
         CASE WHEN SellItem = 'N' AND PrchseItem = 'N' AND InvntItem = 'N' THEN 'Y' ELSE 'N' END AS IsService,
         CreatedBy, CreatedOn, UpdatedBy, UpdatedOn
  FROM dbo.WJCRM_OITM WHERE ItemCode = @ItemCode;

  SELECT ROW_NUMBER() OVER (ORDER BY s.WhsCode) AS SNo, s.WhsCode, w.WhsName, s.OnHand AS Stock
  FROM dbo.WJCRM_OITW s
  INNER JOIN dbo.WJCRM_OWHS w ON w.WhsCode = s.WhsCode
  WHERE s.ItemCode = @ItemCode
  ORDER BY s.WhsCode;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Item_Save', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Item_Save;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Item_Save
  @IsNew    BIT,
  @ItemCode NVARCHAR(50),
  @ItemName NVARCHAR(200),
  @UOM      NVARCHAR(20) = NULL,
  @Active   CHAR(1) = 'Y',
  @WhsLines NVARCHAR(MAX) = '[]',   -- JSON: [{ "whsCode": "WH01", "stock": 10 }]
  @ActionBy NVARCHAR(50),
  @SellItem   CHAR(1) = 'Y',        -- Sales Item
  @PrchseItem CHAR(1) = 'Y',        -- Purchase Item
  @InvntItem  CHAR(1) = 'Y'         -- Inventory Item (only these move stock). None ticked = Service item.
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;

  SET @SellItem = CASE WHEN @SellItem = 'Y' THEN 'Y' ELSE 'N' END;
  SET @PrchseItem = CASE WHEN @PrchseItem = 'Y' THEN 'Y' ELSE 'N' END;
  SET @InvntItem = CASE WHEN @InvntItem = 'Y' THEN 'Y' ELSE 'N' END;
  -- A non-inventory (service) item has no warehouse stock.
  IF @InvntItem = 'N' SET @WhsLines = '[]';
  IF @InvntItem = 'N' AND @IsNew = 0 AND EXISTS (SELECT 1 FROM dbo.WJCRM_OITW WHERE ItemCode = @ItemCode AND OnHand <> 0)
    THROW 50056, 'Item still has stock - it must stay an Inventory Item until the stock is cleared.', 1;

  DECLARE @Lines TABLE (WhsCode NVARCHAR(20) PRIMARY KEY, Stock DECIMAL(19,4));
  INSERT INTO @Lines (WhsCode, Stock)
  SELECT whsCode, SUM(ISNULL(stock, 0))
  FROM OPENJSON(ISNULL(@WhsLines, '[]')) WITH (whsCode NVARCHAR(20) '$.whsCode', stock DECIMAL(19,4) '$.stock')
  WHERE ISNULL(whsCode, '') <> ''
  GROUP BY whsCode;

  IF EXISTS (SELECT 1 FROM @Lines l WHERE NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OWHS w WHERE w.WhsCode = l.WhsCode))
    THROW 50050, 'One or more warehouses do not exist.', 1;
  IF EXISTS (SELECT 1 FROM @Lines WHERE Stock < 0)
    THROW 50051, 'Stock cannot be negative.', 1;

  BEGIN TRY
  BEGIN TRAN;
    IF @IsNew = 1
    BEGIN
      IF EXISTS (SELECT 1 FROM dbo.WJCRM_OITM WHERE ItemCode = @ItemCode)
        THROW 50052, 'Item code already exists.', 1;
      INSERT INTO dbo.WJCRM_OITM (ItemCode, ItemName, UOM, Active, SellItem, PrchseItem, InvntItem, CreatedBy)
      VALUES (@ItemCode, @ItemName, @UOM, @Active, @SellItem, @PrchseItem, @InvntItem, @ActionBy);
    END
    ELSE
    BEGIN
      IF NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OITM WHERE ItemCode = @ItemCode)
        THROW 50053, 'Item not found.', 1;
      UPDATE dbo.WJCRM_OITM SET ItemName = @ItemName, UOM = @UOM, Active = @Active,
             SellItem = @SellItem, PrchseItem = @PrchseItem, InvntItem = @InvntItem,
             UpdatedBy = @ActionBy, UpdatedOn = GETDATE()
      WHERE ItemCode = @ItemCode;
      IF @InvntItem = 'N' DELETE FROM dbo.WJCRM_OITW WHERE ItemCode = @ItemCode AND OnHand = 0;
    END

    -- Stock difference per warehouse is logged in the inventory journal
    -- (OPENING for a new item / new warehouse row, ADJUST for a change).
    INSERT INTO dbo.WJCRM_OINM (TransType, ItemCode, WhsCode, InQty, OutQty, CreatedBy)
    SELECT CASE WHEN s.ItemCode IS NULL THEN 'OPENING' ELSE 'ADJUST' END,
           @ItemCode, l.WhsCode,
           CASE WHEN l.Stock > ISNULL(s.OnHand, 0) THEN l.Stock - ISNULL(s.OnHand, 0) ELSE 0 END,
           CASE WHEN l.Stock < ISNULL(s.OnHand, 0) THEN ISNULL(s.OnHand, 0) - l.Stock ELSE 0 END,
           @ActionBy
    FROM @Lines l
    LEFT JOIN dbo.WJCRM_OITW s ON s.ItemCode = @ItemCode AND s.WhsCode = l.WhsCode
    WHERE l.Stock <> ISNULL(s.OnHand, -1) AND NOT (s.ItemCode IS NULL AND l.Stock = 0);

    MERGE dbo.WJCRM_OITW AS t
    USING (SELECT @ItemCode AS ItemCode, WhsCode, Stock FROM @Lines) AS s
      ON t.ItemCode = s.ItemCode AND t.WhsCode = s.WhsCode
    WHEN MATCHED THEN UPDATE SET OnHand = s.Stock
    WHEN NOT MATCHED THEN INSERT (ItemCode, WhsCode, OnHand) VALUES (s.ItemCode, s.WhsCode, s.Stock);
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH

  SELECT @ItemCode AS ItemCode;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Item_Delete', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Item_Delete;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Item_Delete
  @ItemCode NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;
  IF EXISTS (SELECT 1 FROM dbo.WJCRM_POR1 WHERE ItemCode = @ItemCode)
     OR EXISTS (SELECT 1 FROM dbo.WJCRM_RDR1 WHERE ItemCode = @ItemCode)
     OR EXISTS (SELECT 1 FROM dbo.WJCRM_PCH1 WHERE ItemCode = @ItemCode)
     OR EXISTS (SELECT 1 FROM dbo.WJCRM_INV1 WHERE ItemCode = @ItemCode)
     OR EXISTS (SELECT 1 FROM dbo.WJCRM_QUT1 WHERE ItemCode = @ItemCode)
    THROW 50054, 'Item is used in documents - set it Inactive instead.', 1;
  IF EXISTS (SELECT 1 FROM dbo.WJCRM_OITW WHERE ItemCode = @ItemCode AND OnHand <> 0)
    THROW 50055, 'Item still has stock - clear the stock before deleting.', 1;
  BEGIN TRY
  BEGIN TRAN;
    DELETE FROM dbo.WJCRM_OITW WHERE ItemCode = @ItemCode;
    DELETE FROM dbo.WJCRM_OITM WHERE ItemCode = @ItemCode;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Item_StockByWhs', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Item_StockByWhs;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Item_StockByWhs
  @ItemCode NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SELECT w.WhsCode, w.WhsName, ISNULL(s.OnHand, 0) AS OnHand,
         ISNULL((SELECT SUM(l.Quantity) FROM dbo.WJCRM_RDR1 l INNER JOIN dbo.WJCRM_ORDR h ON h.DocEntry = l.DocEntry
                 WHERE h.Status = 'O' AND h.StockPosted = 'N' AND l.ItemCode = @ItemCode AND l.WhsCode = w.WhsCode), 0) AS Committed
  FROM dbo.WJCRM_OWHS w
  LEFT JOIN dbo.WJCRM_OITW s ON s.WhsCode = w.WhsCode AND s.ItemCode = @ItemCode
  WHERE w.Active = 'Y'
  ORDER BY ISNULL(s.OnHand, 0) DESC, w.WhsCode;
END
GO

/* ----------------------------- ACCOUNT -----------------------------
   IsVendor = "BP Account": belongs to one Business Partner (CardCode), chosen from BP Master.
   Balance is read-only - it only moves through documents and Journal Entries
   (Debit increases, Credit decreases). Total PO / SO Amount come from the linked BP. */
IF OBJECT_ID('dbo.WJCRM_SP_Acct_List', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Acct_List;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Acct_List
  @Search     NVARCHAR(100) = '',
  @AcctType   NVARCHAR(10) = '',   -- '' / CASH / CARD / UPI / BP (or VENDOR) / PAY (Cash, Card or UPI - never a BP account)
  @ActiveOnly BIT = 0
AS
BEGIN
  SET NOCOUNT ON;
  SELECT a.AcctCode, a.AcctName, a.Balance, a.IsCash, a.IsCard, a.IsUPI, a.IsVendor, a.Active, a.CreatedOn,
         a.CardCode, b.CardName, b.CardType,
         ISNULL(t.TotalPOAmount, 0) AS TotalPOAmount, ISNULL(t.TotalSOAmount, 0) AS TotalSOAmount
  FROM dbo.WJCRM_OACT a
  LEFT JOIN dbo.WJCRM_OCRD b ON b.CardCode = a.CardCode
  OUTER APPLY (SELECT SUM(c.TotalPOAmount) AS TotalPOAmount, SUM(c.TotalSOAmount) AS TotalSOAmount
               FROM dbo.WJCRM_OCRD c WHERE c.AcctCode = a.AcctCode) t
  WHERE (@Search = '' OR a.AcctCode LIKE '%' + @Search + '%' OR a.AcctName LIKE '%' + @Search + '%'
         OR a.CardCode LIKE '%' + @Search + '%')
    AND (@AcctType = '' OR (@AcctType = 'CASH' AND a.IsCash = 'Y') OR (@AcctType = 'UPI' AND a.IsUPI = 'Y')
         OR (@AcctType = 'CARD' AND a.IsCard = 'Y')
         OR (@AcctType IN ('BP', 'VENDOR') AND a.IsVendor = 'Y')
         OR (@AcctType = 'PAY' AND a.IsVendor = 'N' AND (a.IsCash = 'Y' OR a.IsUPI = 'Y' OR a.IsCard = 'Y')))
    AND (@ActiveOnly = 0 OR a.Active = 'Y')
  ORDER BY a.AcctCode;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Acct_Save', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Acct_Save;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Acct_Save
  @IsNew    BIT,
  @AcctCode NVARCHAR(30),
  @AcctName NVARCHAR(150),
  @Balance  DECIMAL(19,2) = 0,     -- ignored: the balance is read-only (post a Journal Entry instead)
  @IsCash   CHAR(1) = 'N',
  @IsUPI    CHAR(1) = 'N',
  @IsVendor CHAR(1) = 'N',         -- BP Account
  @Active   CHAR(1) = 'Y',
  @ActionBy NVARCHAR(50),
  @CardCode NVARCHAR(30) = NULL,   -- BP Account: the Business Partner it belongs to
  @IsCard   CHAR(1) = 'N'          -- Card (credit card) account
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;
  IF @CardCode = '' SET @CardCode = NULL;
  DECLARE @CardName NVARCHAR(200), @OtherAcct NVARCHAR(30), @Msg NVARCHAR(400), @OldCard NVARCHAR(30);

  IF @IsVendor = 'Y'
  BEGIN
    IF @IsCash = 'Y' OR @IsUPI = 'Y' OR @IsCard = 'Y' THROW 50063, 'A BP Account cannot also be a Cash, Card or UPI account.', 1;
    IF @CardCode IS NULL THROW 50064, 'Choose the Business Partner for this BP Account.', 1;
    SELECT @CardName = CardName FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode;
    IF @CardName IS NULL THROW 50065, 'Business Partner not found in BP Master.', 1;
    -- The account carries the BP name (as in BP Master).
    SET @AcctName = LEFT(@CardName, 150);
    SELECT TOP 1 @OtherAcct = AcctCode FROM dbo.WJCRM_OACT WHERE CardCode = @CardCode AND AcctCode <> @AcctCode;
    IF @OtherAcct IS NOT NULL
    BEGIN
      SET @Msg = N'Business Partner ' + @CardCode + N' already has BP Account ' + @OtherAcct + N'.';
      THROW 50066, @Msg, 1;
    END
  END
  ELSE
    SET @CardCode = NULL;

  BEGIN TRY
  BEGIN TRAN;
    IF @IsNew = 1
    BEGIN
      IF EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @AcctCode)
        THROW 50060, 'Account code already exists.', 1;
      INSERT INTO dbo.WJCRM_OACT (AcctCode, AcctName, Balance, IsCash, IsCard, IsUPI, IsVendor, CardCode, Active, CreatedBy)
      VALUES (@AcctCode, @AcctName, 0, @IsCash, @IsCard, @IsUPI, @IsVendor, @CardCode, @Active, @ActionBy);
    END
    ELSE
    BEGIN
      IF NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WITH (UPDLOCK) WHERE AcctCode = @AcctCode)
        THROW 50061, 'Account not found.', 1;
      SELECT @OldCard = CardCode FROM dbo.WJCRM_OACT WHERE AcctCode = @AcctCode;
      UPDATE dbo.WJCRM_OACT SET AcctName = @AcctName, IsCash = @IsCash, IsCard = @IsCard, IsUPI = @IsUPI, IsVendor = @IsVendor,
             CardCode = @CardCode, Active = @Active, UpdatedBy = @ActionBy, UpdatedOn = GETDATE()
      WHERE AcctCode = @AcctCode;
      -- No longer a BP account (or moved to another BP): unlink the old partner.
      IF @OldCard IS NOT NULL AND (@CardCode IS NULL OR @CardCode <> @OldCard)
        UPDATE dbo.WJCRM_OCRD SET AcctCode = NULL WHERE CardCode = @OldCard AND AcctCode = @AcctCode;
      IF @IsVendor = 'N'
        UPDATE dbo.WJCRM_OCRD SET AcctCode = NULL WHERE AcctCode = @AcctCode;
    END

    -- BP Master points at its BP Account.
    IF @CardCode IS NOT NULL
      UPDATE dbo.WJCRM_OCRD SET AcctCode = @AcctCode, UpdatedBy = @ActionBy, UpdatedOn = GETDATE() WHERE CardCode = @CardCode;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH

  SELECT @AcctCode AS AcctCode;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Acct_Delete', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Acct_Delete;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Acct_Delete
  @AcctCode NVARCHAR(30)
AS
BEGIN
  SET NOCOUNT ON;
  IF EXISTS (SELECT 1 FROM dbo.WJCRM_OCRD WHERE AcctCode = @AcctCode)
     OR EXISTS (SELECT 1 FROM dbo.WJCRM_OPOR WHERE AcctCode = @AcctCode)
     OR EXISTS (SELECT 1 FROM dbo.WJCRM_OPCH WHERE AcctCode = @AcctCode)
     OR EXISTS (SELECT 1 FROM dbo.WJCRM_ORDR WHERE UPIAcctCode = @AcctCode OR CashAcctCode = @AcctCode OR CardAcctCode = @AcctCode)
     OR EXISTS (SELECT 1 FROM dbo.WJCRM_OINV WHERE UPIAcctCode = @AcctCode OR CashAcctCode = @AcctCode OR CardAcctCode = @AcctCode OR BPAcctCode = @AcctCode)
     OR EXISTS (SELECT 1 FROM dbo.WJCRM_OPCH WHERE BPAcctCode = @AcctCode)
    THROW 50062, 'Account is used by Business Partners or documents - set it Inactive instead.', 1;
  IF EXISTS (SELECT 1 FROM dbo.WJCRM_JDT1 WHERE AcctCode = @AcctCode)
    THROW 50067, 'Account has Journal Entry postings - set it Inactive instead.', 1;
  DELETE FROM dbo.WJCRM_OACT WHERE AcctCode = @AcctCode;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Acct_Ledger', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Acct_Ledger;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Acct_Ledger
  @AcctCode NVARCHAR(30)
AS
BEGIN
  SET NOCOUNT ON;
  -- Debit / Credit in screen terms (Debit = out, Credit = in); RunningBalance is the account balance.
  SELECT TransId, TransType, DocEntry, DocNum, JournalId, Credit AS Debit, Debit AS Credit, Remarks, CreatedBy, CreatedOn,
         SUM(Debit - Credit) OVER (ORDER BY TransId ROWS UNBOUNDED PRECEDING) AS RunningBalance
  FROM dbo.WJCRM_JDT1
  WHERE AcctCode = @AcctCode
  ORDER BY TransId DESC;
END
GO

/* ------------------------- BUSINESS PARTNER ------------------------- */
IF OBJECT_ID('dbo.WJCRM_SP_BP_List', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_BP_List;
GO
CREATE PROCEDURE dbo.WJCRM_SP_BP_List
  @Search     NVARCHAR(100) = '',
  @CardType   CHAR(1) = '',      -- '' / S (Vendor) / C (Customer)
  @ActiveOnly BIT = 0
AS
BEGIN
  SET NOCOUNT ON;
  SELECT b.CardCode, b.CardName, b.CardType, b.AcctCode, a.AcctName, a.Balance AS AcctBalance,
         CASE WHEN a.IsVendor = 'Y' AND a.Active = 'Y' THEN 'Y' ELSE 'N' END AS HasBPAccount,
         b.Mobile, b.GSTIN, b.TotalPOAmount, b.TotalSOAmount, b.Active, b.CreatedOn
  FROM dbo.WJCRM_OCRD b
  LEFT JOIN dbo.WJCRM_OACT a ON a.AcctCode = b.AcctCode
  WHERE (@Search = '' OR b.CardCode LIKE '%' + @Search + '%' OR b.CardName LIKE '%' + @Search + '%'
         OR b.Mobile LIKE '%' + @Search + '%')
    AND (@CardType = '' OR b.CardType = @CardType)
    AND (@ActiveOnly = 0 OR b.Active = 'Y')
  ORDER BY b.CardCode;
END
GO

/* Next BP code: Customer CUS1001, CUS1002 ... / Vendor VEN1001, VEN1002 ... */
IF OBJECT_ID('dbo.WJCRM_SP_BP_NextCode', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_BP_NextCode;
GO
CREATE PROCEDURE dbo.WJCRM_SP_BP_NextCode
  @CardType CHAR(1) = 'S'
AS
BEGIN
  SET NOCOUNT ON;
  DECLARE @Prefix NVARCHAR(3) = CASE WHEN @CardType = 'C' THEN 'CUS' ELSE 'VEN' END;
  DECLARE @N INT = (SELECT MAX(TRY_CAST(SUBSTRING(CardCode, 4, 27) AS INT)) FROM dbo.WJCRM_OCRD
                    WHERE CardCode LIKE @Prefix + '[0-9]%');
  IF @N IS NULL OR @N < 1000 SET @N = 1000;
  -- Skip a code that is already used as an account code (the BP Account gets the same code).
  WHILE EXISTS (SELECT 1 FROM dbo.WJCRM_OCRD WHERE CardCode = @Prefix + CAST(@N + 1 AS NVARCHAR(20)))
     OR EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @Prefix + CAST(@N + 1 AS NVARCHAR(20)))
    SET @N = @N + 1;
  SELECT @Prefix + CAST(@N + 1 AS NVARCHAR(20)) AS NextCode;
END
GO

/*
 * Save a Business Partner.
 *   New BP without a code -> next code (CUS1001 / VEN1001 ...).
 *   No BP Account given   -> a BP Account with the same code is created in Account Master
 *                            (BP Account = Yes, name = BP name) and linked; an existing free
 *                            BP account with that code is linked instead.
 */
IF OBJECT_ID('dbo.WJCRM_SP_BP_Save', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_BP_Save;
GO
CREATE PROCEDURE dbo.WJCRM_SP_BP_Save
  @IsNew    BIT,
  @CardCode NVARCHAR(30) = NULL,
  @CardName NVARCHAR(200),
  @CardType CHAR(1) = 'S',
  @AcctCode NVARCHAR(30) = NULL,
  @Mobile   NVARCHAR(20) = NULL,
  @GSTIN    NVARCHAR(20) = NULL,
  @Active   CHAR(1) = 'Y',
  @ActionBy NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;
  IF @AcctCode = '' SET @AcctCode = NULL;
  IF @CardCode = '' SET @CardCode = NULL;
  SET @CardType = CASE WHEN @CardType = 'C' THEN 'C' ELSE 'S' END;
  DECLARE @AcctCard NVARCHAR(30), @IsBP CHAR(1), @OldAcct NVARCHAR(30);

  IF @AcctCode IS NOT NULL
  BEGIN
    SELECT @IsBP = IsVendor, @AcctCard = CardCode FROM dbo.WJCRM_OACT WHERE AcctCode = @AcctCode;
    IF @IsBP IS NULL THROW 50070, 'Account code does not exist.', 1;
    IF @IsBP <> 'Y' THROW 50074, 'Only a BP Account can be linked to a Business Partner (set BP Account = Yes in Account Master).', 1;
    IF @AcctCard IS NOT NULL AND @AcctCard <> ISNULL(@CardCode, '')
      THROW 50075, 'This BP Account already belongs to another Business Partner.', 1;
  END

  BEGIN TRY
  BEGIN TRAN;
    IF @IsNew = 1 AND @CardCode IS NULL
    BEGIN
      -- lock the BP table so two users don't get the same code
      DECLARE @Lock INT;
      SELECT @Lock = COUNT(*) FROM dbo.WJCRM_OCRD WITH (UPDLOCK, HOLDLOCK) WHERE CardType = @CardType;
      -- Same rule as WJCRM_SP_BP_NextCode (inlined: no INSERT-EXEC inside a transaction).
      DECLARE @Prefix NVARCHAR(3) = CASE WHEN @CardType = 'C' THEN 'CUS' ELSE 'VEN' END;
      DECLARE @N INT = (SELECT MAX(TRY_CAST(SUBSTRING(CardCode, 4, 27) AS INT)) FROM dbo.WJCRM_OCRD
                        WHERE CardCode LIKE @Prefix + '[0-9]%');
      IF @N IS NULL OR @N < 1000 SET @N = 1000;
      WHILE EXISTS (SELECT 1 FROM dbo.WJCRM_OCRD WHERE CardCode = @Prefix + CAST(@N + 1 AS NVARCHAR(20)))
         OR EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @Prefix + CAST(@N + 1 AS NVARCHAR(20)))
        SET @N = @N + 1;
      SET @CardCode = @Prefix + CAST(@N + 1 AS NVARCHAR(20));
    END
    IF @CardCode IS NULL THROW 50076, 'Business Partner code is required.', 1;

    -- Auto BP Account: same code as the BP.
    IF @AcctCode IS NULL
    BEGIN
      IF @IsNew = 0
        SELECT @AcctCode = a.AcctCode FROM dbo.WJCRM_OCRD b
        INNER JOIN dbo.WJCRM_OACT a ON a.AcctCode = b.AcctCode AND a.IsVendor = 'Y'
        WHERE b.CardCode = @CardCode;
      IF @AcctCode IS NULL
        SELECT @AcctCode = AcctCode FROM dbo.WJCRM_OACT
        WHERE IsVendor = 'Y' AND (CardCode = @CardCode OR (AcctCode = @CardCode AND CardCode IS NULL));
      IF @AcctCode IS NULL AND NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OACT WHERE AcctCode = @CardCode)
      BEGIN
        INSERT INTO dbo.WJCRM_OACT (AcctCode, AcctName, Balance, IsCash, IsCard, IsUPI, IsVendor, CardCode, Active, CreatedBy)
        VALUES (@CardCode, LEFT(@CardName, 150), 0, 'N', 'N', 'N', 'Y', NULL, 'Y', @ActionBy);
        SET @AcctCode = @CardCode;
      END
    END

    IF @IsNew = 1
    BEGIN
      IF EXISTS (SELECT 1 FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode)
        THROW 50071, 'Business Partner code already exists.', 1;
      INSERT INTO dbo.WJCRM_OCRD (CardCode, CardName, CardType, AcctCode, Mobile, GSTIN, Active, CreatedBy)
      VALUES (@CardCode, @CardName, @CardType, @AcctCode, @Mobile, @GSTIN, @Active, @ActionBy);
    END
    ELSE
    BEGIN
      IF NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OCRD WITH (UPDLOCK) WHERE CardCode = @CardCode)
        THROW 50072, 'Business Partner not found.', 1;
      SELECT @OldAcct = AcctCode FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode;
      UPDATE dbo.WJCRM_OCRD SET CardName = @CardName, CardType = @CardType, AcctCode = @AcctCode,
             Mobile = @Mobile, GSTIN = @GSTIN, Active = @Active, UpdatedBy = @ActionBy, UpdatedOn = GETDATE()
      WHERE CardCode = @CardCode;
      IF @OldAcct IS NOT NULL AND (@AcctCode IS NULL OR @AcctCode <> @OldAcct)
        UPDATE dbo.WJCRM_OACT SET CardCode = NULL WHERE AcctCode = @OldAcct AND CardCode = @CardCode;
    END
    -- The BP Account carries the BP code and name.
    IF @AcctCode IS NOT NULL
      UPDATE dbo.WJCRM_OACT SET CardCode = @CardCode, AcctName = LEFT(@CardName, 150) WHERE AcctCode = @AcctCode;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH
  SELECT @CardCode AS CardCode, @AcctCode AS AcctCode;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_BP_Delete', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_BP_Delete;
GO
CREATE PROCEDURE dbo.WJCRM_SP_BP_Delete
  @CardCode NVARCHAR(30)
AS
BEGIN
  SET NOCOUNT ON;
  IF EXISTS (SELECT 1 FROM dbo.WJCRM_OPOR WHERE CardCode = @CardCode)
     OR EXISTS (SELECT 1 FROM dbo.WJCRM_OPCH WHERE CardCode = @CardCode)
     OR EXISTS (SELECT 1 FROM dbo.WJCRM_ORDR WHERE CardCode = @CardCode)
     OR EXISTS (SELECT 1 FROM dbo.WJCRM_OINV WHERE CardCode = @CardCode)
    THROW 50073, 'Business Partner is used in documents - set it Inactive instead.', 1;
  UPDATE dbo.WJCRM_OACT SET CardCode = NULL WHERE CardCode = @CardCode;
  DELETE FROM dbo.WJCRM_OCRD WHERE CardCode = @CardCode;
END
GO

/* Link existing BP accounts to their (single) Business Partner - safe to re-run. */
UPDATE a SET CardCode = x.CardCode
FROM dbo.WJCRM_OACT a
CROSS APPLY (SELECT MIN(b.CardCode) AS CardCode, COUNT(*) AS n FROM dbo.WJCRM_OCRD b WHERE b.AcctCode = a.AcctCode) x
WHERE a.CardCode IS NULL AND a.IsVendor = 'Y' AND x.n = 1;
GO
