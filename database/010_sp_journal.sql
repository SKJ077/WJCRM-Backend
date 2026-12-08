/* =========================================================================
   WJCRM - 010 Stored procedures: Journal Entry (OJDT header + JDT1 lines)
   * Auto entries: every posting document (PO / PI / SO / INV and their
     cancel / edit) writes its account lines to JDT1 and then calls
     WJCRM_SP_JE_Link, which groups those lines under one OJDT header.
   * Manual entries (Origin JE): any accounts, total Debit must equal total
     Credit.
   * Screen terms (2026-11): Debit = money goes OUT of the account (balance goes down),
     Credit = money comes IN (balance goes up). In JDT1 the columns are stored the other
     way round (JDT1.Debit raises the balance), so every SP that shows or takes Debit /
     Credit swaps them: e.g. a Purchase Invoice paid by Cash shows Cash in Debit and the
     vendor in Credit; a sale by UPI shows UPI in Credit and the customer in Debit.
     A manual entry can be reversed (admin) - never edited or deleted.
   ========================================================================= */

/* Groups the not-yet-linked JDT1 lines of one document posting under a new Journal Entry. */
IF OBJECT_ID('dbo.WJCRM_SP_JE_Link', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_JE_Link;
GO
CREATE PROCEDURE dbo.WJCRM_SP_JE_Link
  @Origin   NVARCHAR(20),     -- PO / PI / SO / INV (TransType prefix: 'PO', 'PO-EDIT', 'PO-CANCEL' ...)
  @DocEntry INT,
  @DocNum   INT,
  @RefDate  DATE = NULL,
  @Remarks  NVARCHAR(300) = NULL,
  @ActionBy NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  DECLARE @Id INT;
  IF NOT EXISTS (SELECT 1 FROM dbo.WJCRM_JDT1 WHERE JournalId IS NULL AND DocEntry = @DocEntry
                 AND (TransType = @Origin OR TransType LIKE @Origin + '-%'))
    RETURN;

  INSERT INTO dbo.WJCRM_OJDT (RefDate, Origin, BaseEntry, BaseNum, Ref1, Remarks, IsManual, CreatedBy)
  VALUES (ISNULL(@RefDate, CAST(GETDATE() AS DATE)), @Origin, @DocEntry, @DocNum, CAST(@DocNum AS NVARCHAR(50)),
          @Remarks, 'N', @ActionBy);
  SET @Id = SCOPE_IDENTITY();

  UPDATE dbo.WJCRM_JDT1 SET JournalId = @Id
  WHERE JournalId IS NULL AND DocEntry = @DocEntry AND (TransType = @Origin OR TransType LIKE @Origin + '-%');

  UPDATE j SET TotalDebit = t.Dr, TotalCredit = t.Cr
  FROM dbo.WJCRM_OJDT j
  CROSS APPLY (SELECT SUM(Debit) AS Dr, SUM(Credit) AS Cr FROM dbo.WJCRM_JDT1 WHERE JournalId = @Id) t
  WHERE j.JournalId = @Id;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_JE_List', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_JE_List;
GO
CREATE PROCEDURE dbo.WJCRM_SP_JE_List
  @Search   NVARCHAR(100) = '',
  @FromDate DATE = NULL,
  @ToDate   DATE = NULL,
  @Origin   NVARCHAR(20) = ''     -- '' / JE (manual) / PO / PI / SO / INV / OPENING / ADJUST
AS
BEGIN
  SET NOCOUNT ON;
  SELECT j.JournalId, j.RefDate, j.Origin, j.BaseEntry, j.BaseNum, j.Ref1, j.Remarks, j.IsManual,
         j.TotalCredit AS TotalDebit, j.TotalDebit AS TotalCredit, j.Status, j.ReversalOf, j.CreatedBy, j.CreatedOn,
         (SELECT COUNT(*) FROM dbo.WJCRM_JDT1 l WHERE l.JournalId = j.JournalId) AS LineCount
  FROM dbo.WJCRM_OJDT j
  WHERE (@Search = '' OR CAST(j.JournalId AS NVARCHAR(20)) = @Search OR CAST(j.BaseNum AS NVARCHAR(20)) = @Search
         OR j.Remarks LIKE '%' + @Search + '%' OR j.Ref1 LIKE '%' + @Search + '%'
         OR EXISTS (SELECT 1 FROM dbo.WJCRM_JDT1 l WHERE l.JournalId = j.JournalId AND l.AcctCode LIKE '%' + @Search + '%'))
    AND (@FromDate IS NULL OR j.RefDate >= @FromDate)
    AND (@ToDate IS NULL OR j.RefDate <= @ToDate)
    AND (@Origin = '' OR j.Origin = @Origin)
  ORDER BY j.JournalId DESC;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_JE_Get', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_JE_Get;
GO
CREATE PROCEDURE dbo.WJCRM_SP_JE_Get
  @JournalId INT
AS
BEGIN
  SET NOCOUNT ON;
  SELECT j.JournalId, j.RefDate, j.Origin, j.BaseEntry, j.BaseNum, j.Ref1, j.Remarks, j.IsManual,
         j.TotalCredit AS TotalDebit, j.TotalDebit AS TotalCredit, j.Status, j.ReversalOf,
         j.CreatedBy, j.CreatedOn, j.CancelledBy, j.CancelledOn, r.JournalId AS ReversedById
  FROM dbo.WJCRM_OJDT j
  LEFT JOIN dbo.WJCRM_OJDT r ON r.ReversalOf = j.JournalId
  WHERE j.JournalId = @JournalId;

  SELECT ROW_NUMBER() OVER (ORDER BY l.TransId) AS LineNum, l.TransId, l.TransType, l.AcctCode, a.AcctName,
         a.CardCode, l.Credit AS Debit, l.Debit AS Credit, l.Remarks
  FROM dbo.WJCRM_JDT1 l
  LEFT JOIN dbo.WJCRM_OACT a ON a.AcctCode = l.AcctCode
  WHERE l.JournalId = @JournalId
  ORDER BY l.TransId;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_JE_NextNum', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_JE_NextNum;
GO
CREATE PROCEDURE dbo.WJCRM_SP_JE_NextNum
AS
BEGIN
  SET NOCOUNT ON;
  SELECT CAST(IDENT_CURRENT('dbo.WJCRM_OJDT') AS INT) + CASE WHEN EXISTS (SELECT 1 FROM dbo.WJCRM_OJDT) THEN 1 ELSE 0 END AS NextNum;
END
GO

/* Manual Journal Entry. Lines JSON: [{ "acctCode", "debit", "credit", "remarks" }] */
IF OBJECT_ID('dbo.WJCRM_SP_JE_Add', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_JE_Add;
GO
CREATE PROCEDURE dbo.WJCRM_SP_JE_Add
  @RefDate  DATE,
  @Ref1     NVARCHAR(50) = NULL,
  @Remarks  NVARCHAR(300) = NULL,
  @Lines    NVARCHAR(MAX),
  @ActionBy NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;

  DECLARE @L TABLE (LineNum INT IDENTITY(1,1), AcctCode NVARCHAR(30), Debit DECIMAL(19,2), Credit DECIMAL(19,2), Remarks NVARCHAR(300));
  INSERT INTO @L (AcctCode, Debit, Credit, Remarks)
  SELECT acctCode, ROUND(ISNULL(debit, 0), 2), ROUND(ISNULL(credit, 0), 2), NULLIF(LTRIM(remarks), '')
  FROM OPENJSON(ISNULL(@Lines, '[]')) WITH (acctCode NVARCHAR(30) '$.acctCode', debit DECIMAL(19,2) '$.debit',
                                            credit DECIMAL(19,2) '$.credit', remarks NVARCHAR(300) '$.remarks')
  WHERE ISNULL(acctCode, '') <> '';

  IF (SELECT COUNT(*) FROM @L) < 2 THROW 50600, 'A Journal Entry needs at least two lines.', 1;
  IF EXISTS (SELECT 1 FROM @L WHERE Debit < 0 OR Credit < 0)
    THROW 50601, 'Debit and Credit cannot be negative.', 1;
  IF EXISTS (SELECT 1 FROM @L WHERE (Debit = 0 AND Credit = 0) OR (Debit <> 0 AND Credit <> 0))
    THROW 50602, 'Every line needs either a Debit or a Credit amount (not both).', 1;
  IF EXISTS (SELECT 1 FROM @L l WHERE NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OACT a WHERE a.AcctCode = l.AcctCode AND a.Active = 'Y'))
    THROW 50603, 'One or more account codes are not valid or inactive.', 1;

  DECLARE @Dr DECIMAL(19,2) = (SELECT SUM(Debit) FROM @L), @Cr DECIMAL(19,2) = (SELECT SUM(Credit) FROM @L);
  IF @Dr <> @Cr THROW 50604, 'Journal Entry is not balanced - total Debit must equal total Credit.', 1;

  DECLARE @Id INT;
  BEGIN TRY
  BEGIN TRAN;
    INSERT INTO dbo.WJCRM_OJDT (RefDate, Origin, Ref1, Remarks, IsManual, TotalDebit, TotalCredit, CreatedBy)
    VALUES (@RefDate, 'JE', NULLIF(@Ref1, ''), NULLIF(@Remarks, ''), 'Y', @Dr, @Cr, @ActionBy);
    SET @Id = SCOPE_IDENTITY();
    UPDATE dbo.WJCRM_OJDT SET BaseEntry = @Id, BaseNum = @Id WHERE JournalId = @Id;

    INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Credit, Remarks, JournalId, CreatedBy)
    SELECT 'JE', @Id, @Id, AcctCode, Credit, Debit,   -- screen Debit = out -> stored Credit
           ISNULL(Remarks, ISNULL(NULLIF(@Remarks, ''), 'Journal Entry ' + CAST(@Id AS NVARCHAR(20)))), @Id, @ActionBy
    FROM @L ORDER BY LineNum;

    UPDATE a SET Balance = a.Balance + t.Amt
    FROM dbo.WJCRM_OACT a
    INNER JOIN (SELECT AcctCode, SUM(Credit - Debit) AS Amt FROM @L GROUP BY AcctCode) t ON t.AcctCode = a.AcctCode;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH

  SELECT @Id AS JournalId, @Dr AS TotalDebit;
END
GO

/* Reverse a manual Journal Entry: a new entry with Debit / Credit swapped; the original is marked C. */
IF OBJECT_ID('dbo.WJCRM_SP_JE_Cancel', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_JE_Cancel;
GO
CREATE PROCEDURE dbo.WJCRM_SP_JE_Cancel
  @JournalId INT,
  @ActionBy  NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  SET XACT_ABORT ON;
  DECLARE @Manual CHAR(1), @Status CHAR(1), @RevOf INT, @Id INT;
  BEGIN TRY
  BEGIN TRAN;
    SELECT @Manual = IsManual, @Status = Status, @RevOf = ReversalOf FROM dbo.WJCRM_OJDT WITH (UPDLOCK) WHERE JournalId = @JournalId;
    IF @Manual IS NULL THROW 50610, 'Journal Entry not found.', 1;
    IF @Manual <> 'Y' THROW 50611, 'This entry was created by a document - cancel the document instead.', 1;
    IF @Status <> 'O' THROW 50612, 'Journal Entry is already reversed.', 1;
    IF @RevOf IS NOT NULL THROW 50613, 'This entry is itself a reversal - it cannot be reversed again.', 1;

    INSERT INTO dbo.WJCRM_OJDT (RefDate, Origin, Ref1, Remarks, IsManual, TotalDebit, TotalCredit, ReversalOf, CreatedBy)
    SELECT CAST(GETDATE() AS DATE), 'JE', Ref1, 'Reversal of Journal Entry ' + CAST(@JournalId AS NVARCHAR(20)), 'Y',
           TotalCredit, TotalDebit, @JournalId, @ActionBy
    FROM dbo.WJCRM_OJDT WHERE JournalId = @JournalId;
    SET @Id = SCOPE_IDENTITY();
    UPDATE dbo.WJCRM_OJDT SET BaseEntry = @Id, BaseNum = @Id WHERE JournalId = @Id;

    INSERT INTO dbo.WJCRM_JDT1 (TransType, DocEntry, DocNum, AcctCode, Debit, Credit, Remarks, JournalId, CreatedBy)
    SELECT 'JE-CANCEL', @Id, @Id, AcctCode, Credit, Debit, 'Reversal of JE ' + CAST(@JournalId AS NVARCHAR(20)), @Id, @ActionBy
    FROM dbo.WJCRM_JDT1 WHERE JournalId = @JournalId ORDER BY TransId;

    UPDATE a SET Balance = a.Balance - t.Amt
    FROM dbo.WJCRM_OACT a
    INNER JOIN (SELECT AcctCode, SUM(Debit - Credit) AS Amt FROM dbo.WJCRM_JDT1 WHERE JournalId = @JournalId GROUP BY AcctCode) t
      ON t.AcctCode = a.AcctCode;

    UPDATE dbo.WJCRM_OJDT SET Status = 'C', CancelledBy = @ActionBy, CancelledOn = GETDATE() WHERE JournalId = @JournalId;
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH
  SELECT @JournalId AS JournalId, @Id AS ReversalId;
END
GO

/* Legacy ledger lines (posted before Journal Entries existed): one entry per document posting.
   Lines of the same document type + DocEntry written in the same second belong together;
   opening / adjustment lines get one entry each. Safe to re-run (only touches unlinked lines). */
IF EXISTS (SELECT 1 FROM dbo.WJCRM_JDT1 WHERE JournalId IS NULL)
BEGIN
  DECLARE @K TABLE (TransId INT PRIMARY KEY, GKey NVARCHAR(200));
  INSERT INTO @K (TransId, GKey)
  SELECT TransId,
         LEFT(TransType, CHARINDEX('-', TransType + '-') - 1) + '|' +
         CASE WHEN DocEntry IS NULL THEN 'T' + CAST(TransId AS NVARCHAR(20)) ELSE CAST(DocEntry AS NVARCHAR(20)) END + '|' +
         CONVERT(NVARCHAR(19), CreatedOn, 120)
  FROM dbo.WJCRM_JDT1 WHERE JournalId IS NULL;

  DECLARE @G TABLE (GKey NVARCHAR(200) PRIMARY KEY, MinId INT);
  INSERT INTO @G (GKey, MinId) SELECT GKey, MIN(TransId) FROM @K GROUP BY GKey;

  DECLARE @Map TABLE (GKey NVARCHAR(200) PRIMARY KEY, JournalId INT);
  MERGE dbo.WJCRM_OJDT AS t
  USING (SELECT g.GKey, j.TransType, j.DocEntry, j.DocNum, j.Remarks, j.CreatedBy, j.CreatedOn, g.MinId
         FROM @G g INNER JOIN dbo.WJCRM_JDT1 j ON j.TransId = g.MinId) AS s
  ON 1 = 0
  WHEN NOT MATCHED THEN
    INSERT (RefDate, Origin, BaseEntry, BaseNum, Ref1, Remarks, IsManual, CreatedBy, CreatedOn)
    VALUES (CAST(s.CreatedOn AS DATE), LEFT(s.TransType, CHARINDEX('-', s.TransType + '-') - 1), s.DocEntry, s.DocNum,
            CAST(s.DocNum AS NVARCHAR(50)), s.Remarks, 'N', s.CreatedBy, s.CreatedOn)
  OUTPUT s.GKey, inserted.JournalId INTO @Map (GKey, JournalId);

  UPDATE j SET JournalId = m.JournalId
  FROM dbo.WJCRM_JDT1 j
  INNER JOIN @K k ON k.TransId = j.TransId
  INNER JOIN @Map m ON m.GKey = k.GKey;

  UPDATE o SET TotalDebit = t.Dr, TotalCredit = t.Cr
  FROM dbo.WJCRM_OJDT o
  INNER JOIN (SELECT JournalId, SUM(Debit) AS Dr, SUM(Credit) AS Cr FROM dbo.WJCRM_JDT1 GROUP BY JournalId) t
    ON t.JournalId = o.JournalId
  INNER JOIN @Map m ON m.JournalId = o.JournalId;
END
GO
