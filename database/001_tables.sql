/* =========================================================================
   WJCRM - 001 Tables
   Idempotent: every table is created only when it does not already exist,
   so this file is safe to auto-run on every backend start.
   Naming follows SAP B1 style with the WJCRM_ prefix:
     OUSR users, OCMP company, OLIC license, OWHS warehouse, OITM item,
     OITW item-warehouse stock, OACT accounts, OCRD business partners,
     OPOR/POR1 purchase order, ORDR/RDR1 sales order,
     OINM inventory journal, JDT1 account ledger.
   ========================================================================= */

IF OBJECT_ID('dbo.WJCRM_OUSR', 'U') IS NULL
CREATE TABLE dbo.WJCRM_OUSR (
  UserId        INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_WJCRM_OUSR PRIMARY KEY,
  UserCode      NVARCHAR(50)  NOT NULL CONSTRAINT UQ_WJCRM_OUSR_Code UNIQUE,   -- Login ID
  UserName      NVARCHAR(150) NOT NULL,
  Email         NVARCHAR(150) NULL,                                            -- Gmail Id (forgot password)
  Mobile        NVARCHAR(20)  NULL,
  PasswordHash  NVARCHAR(200) NOT NULL,
  IsAdmin       CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OUSR_IsAdmin DEFAULT 'N',
  Active        CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OUSR_Active DEFAULT 'Y',
  LastLoginOn   DATETIME      NULL,
  CreatedBy     NVARCHAR(50)  NULL,
  CreatedOn     DATETIME      NOT NULL CONSTRAINT DF_WJCRM_OUSR_CreatedOn DEFAULT GETDATE(),
  UpdatedBy     NVARCHAR(50)  NULL,
  UpdatedOn     DATETIME      NULL
);
GO

IF OBJECT_ID('dbo.WJCRM_OTP', 'U') IS NULL
CREATE TABLE dbo.WJCRM_OTP (
  OtpId       INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_WJCRM_OTP PRIMARY KEY,
  UserId      INT           NOT NULL,
  Email       NVARCHAR(150) NOT NULL,
  OTP         NVARCHAR(10)  NOT NULL,
  ExpiresAt   DATETIME      NOT NULL,
  VerifiedAt  DATETIME      NULL,
  IsUsed      CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OTP_IsUsed DEFAULT 'N',
  CreatedOn   DATETIME      NOT NULL CONSTRAINT DF_WJCRM_OTP_CreatedOn DEFAULT GETDATE()
);
GO

IF OBJECT_ID('dbo.WJCRM_OSES', 'U') IS NULL
CREATE TABLE dbo.WJCRM_OSES (
  SessionId   NVARCHAR(64)  NOT NULL CONSTRAINT PK_WJCRM_OSES PRIMARY KEY,
  UserId      INT           NOT NULL,
  UserCode    NVARCHAR(50)  NOT NULL,
  IPAddress   NVARCHAR(64)  NULL,
  UserAgent   NVARCHAR(300) NULL,
  LoginOn     DATETIME      NOT NULL CONSTRAINT DF_WJCRM_OSES_LoginOn DEFAULT GETDATE(),
  LogoutOn    DATETIME      NULL,
  Active      CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OSES_Active DEFAULT 'Y'
);
GO

-- Why a session ended: Logout / Idle / Expired / Replaced (signed in on another device).
IF COL_LENGTH('dbo.WJCRM_OSES', 'EndReason') IS NULL
  ALTER TABLE dbo.WJCRM_OSES ADD EndReason NVARCHAR(20) NULL;
GO

IF OBJECT_ID('dbo.WJCRM_OCMP', 'U') IS NULL
CREATE TABLE dbo.WJCRM_OCMP (
  CompanyId    NVARCHAR(20)  NOT NULL CONSTRAINT PK_WJCRM_OCMP PRIMARY KEY,
  CompanyName  NVARCHAR(200) NOT NULL,
  GSTIN        NVARCHAR(20)  NULL,
  Address      NVARCHAR(500) NULL,
  Phone        NVARCHAR(20)  NULL,
  Email        NVARCHAR(150) NULL,
  LogoBase64   NVARCHAR(MAX) NULL,      -- "Client Name and Icon" on the login screen
  Active       CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OCMP_Active DEFAULT 'Y',
  CreatedBy    NVARCHAR(50)  NULL,
  CreatedOn    DATETIME      NOT NULL CONSTRAINT DF_WJCRM_OCMP_CreatedOn DEFAULT GETDATE(),
  UpdatedBy    NVARCHAR(50)  NULL,
  UpdatedOn    DATETIME      NULL
);
GO

IF OBJECT_ID('dbo.WJCRM_OLIC', 'U') IS NULL
CREATE TABLE dbo.WJCRM_OLIC (
  LicenseId    INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_WJCRM_OLIC PRIMARY KEY,
  LicenseKey   NVARCHAR(100) NOT NULL,
  CompanyId    NVARCHAR(20)  NULL,
  LicenseType  NVARCHAR(30)  NOT NULL CONSTRAINT DF_WJCRM_OLIC_Type DEFAULT 'Standard',
  MaxUsers     INT           NULL,
  ValidFrom    DATE          NOT NULL,
  ValidTo      DATE          NOT NULL,
  Status       NVARCHAR(20)  NOT NULL CONSTRAINT DF_WJCRM_OLIC_Status DEFAULT 'Active',  -- Active / Suspended
  CreatedBy    NVARCHAR(50)  NULL,
  CreatedOn    DATETIME      NOT NULL CONSTRAINT DF_WJCRM_OLIC_CreatedOn DEFAULT GETDATE(),
  UpdatedBy    NVARCHAR(50)  NULL,
  UpdatedOn    DATETIME      NULL
);
GO

IF OBJECT_ID('dbo.WJCRM_OWHS', 'U') IS NULL
CREATE TABLE dbo.WJCRM_OWHS (
  WhsCode    NVARCHAR(20)  NOT NULL CONSTRAINT PK_WJCRM_OWHS PRIMARY KEY,
  WhsName    NVARCHAR(150) NOT NULL,
  Location   NVARCHAR(200) NULL,
  Active     CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OWHS_Active DEFAULT 'Y',
  CreatedBy  NVARCHAR(50)  NULL,
  CreatedOn  DATETIME      NOT NULL CONSTRAINT DF_WJCRM_OWHS_CreatedOn DEFAULT GETDATE(),
  UpdatedBy  NVARCHAR(50)  NULL,
  UpdatedOn  DATETIME      NULL
);
GO

IF OBJECT_ID('dbo.WJCRM_OITM', 'U') IS NULL
CREATE TABLE dbo.WJCRM_OITM (
  ItemCode   NVARCHAR(50)  NOT NULL CONSTRAINT PK_WJCRM_OITM PRIMARY KEY,   -- unique name
  ItemName   NVARCHAR(200) NOT NULL,
  UOM        NVARCHAR(20)  NULL,
  Active     CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OITM_Active DEFAULT 'Y',
  CreatedBy  NVARCHAR(50)  NULL,
  CreatedOn  DATETIME      NOT NULL CONSTRAINT DF_WJCRM_OITM_CreatedOn DEFAULT GETDATE(),
  UpdatedBy  NVARCHAR(50)  NULL,
  UpdatedOn  DATETIME      NULL
);
GO

IF OBJECT_ID('dbo.WJCRM_OITW', 'U') IS NULL
CREATE TABLE dbo.WJCRM_OITW (
  ItemCode  NVARCHAR(50)   NOT NULL CONSTRAINT FK_WJCRM_OITW_Item REFERENCES dbo.WJCRM_OITM(ItemCode),
  WhsCode   NVARCHAR(20)   NOT NULL CONSTRAINT FK_WJCRM_OITW_Whs  REFERENCES dbo.WJCRM_OWHS(WhsCode),
  OnHand    DECIMAL(19,4)  NOT NULL CONSTRAINT DF_WJCRM_OITW_OnHand DEFAULT 0,
  CONSTRAINT PK_WJCRM_OITW PRIMARY KEY (ItemCode, WhsCode)
);
GO

IF OBJECT_ID('dbo.WJCRM_OACT', 'U') IS NULL
CREATE TABLE dbo.WJCRM_OACT (
  AcctCode   NVARCHAR(30)  NOT NULL CONSTRAINT PK_WJCRM_OACT PRIMARY KEY,   -- unique no
  AcctName   NVARCHAR(150) NOT NULL,
  Balance    DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OACT_Balance DEFAULT 0,
  IsCash     CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OACT_IsCash DEFAULT 'N',
  IsUPI      CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OACT_IsUPI DEFAULT 'N',
  IsVendor   CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OACT_IsVendor DEFAULT 'N',
  Active     CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OACT_Active DEFAULT 'Y',
  CreatedBy  NVARCHAR(50)  NULL,
  CreatedOn  DATETIME      NOT NULL CONSTRAINT DF_WJCRM_OACT_CreatedOn DEFAULT GETDATE(),
  UpdatedBy  NVARCHAR(50)  NULL,
  UpdatedOn  DATETIME      NULL
);
GO

IF OBJECT_ID('dbo.WJCRM_OCRD', 'U') IS NULL
CREATE TABLE dbo.WJCRM_OCRD (
  CardCode       NVARCHAR(30)  NOT NULL CONSTRAINT PK_WJCRM_OCRD PRIMARY KEY,
  CardName       NVARCHAR(200) NOT NULL,
  CardType       CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OCRD_Type DEFAULT 'S',  -- S = Vendor, C = Customer
  AcctCode       NVARCHAR(30)  NULL CONSTRAINT FK_WJCRM_OCRD_Acct REFERENCES dbo.WJCRM_OACT(AcctCode),
  Mobile         NVARCHAR(20)  NULL,
  GSTIN          NVARCHAR(20)  NULL,
  TotalPOAmount  DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OCRD_TotPO DEFAULT 0,
  TotalSOAmount  DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OCRD_TotSO DEFAULT 0,
  Active         CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OCRD_Active DEFAULT 'Y',
  CreatedBy      NVARCHAR(50)  NULL,
  CreatedOn      DATETIME      NOT NULL CONSTRAINT DF_WJCRM_OCRD_CreatedOn DEFAULT GETDATE(),
  UpdatedBy      NVARCHAR(50)  NULL,
  UpdatedOn      DATETIME      NULL
);
GO

/* ---------- Purchase Order ---------- */
IF OBJECT_ID('dbo.WJCRM_OPOR', 'U') IS NULL
CREATE TABLE dbo.WJCRM_OPOR (
  DocEntry   INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_WJCRM_OPOR PRIMARY KEY,
  DocNum     INT           NOT NULL CONSTRAINT UQ_WJCRM_OPOR_DocNum UNIQUE,
  DocDate    DATE          NOT NULL,
  CardCode   NVARCHAR(30)  NOT NULL CONSTRAINT FK_WJCRM_OPOR_Card REFERENCES dbo.WJCRM_OCRD(CardCode),
  CardName   NVARCHAR(200) NOT NULL,
  PayType    NVARCHAR(10)  NOT NULL,          -- Cash / Card / UPI  (old rows: Credit)
  AcctCode   NVARCHAR(30)  NOT NULL CONSTRAINT FK_WJCRM_OPOR_Acct REFERENCES dbo.WJCRM_OACT(AcctCode),
  Remarks    NVARCHAR(500) NULL,
  SubTotal   DECIMAL(19,2) NOT NULL,
  Discount   DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OPOR_Disc DEFAULT 0,
  RoundOff   DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OPOR_Round DEFAULT 0,
  DocTotal   DECIMAL(19,2) NOT NULL,
  Status     CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OPOR_Status DEFAULT 'O',   -- O = Open, C = Cancelled
  CreatedBy  NVARCHAR(50)  NULL,
  CreatedOn  DATETIME      NOT NULL CONSTRAINT DF_WJCRM_OPOR_CreatedOn DEFAULT GETDATE(),
  CancelledBy NVARCHAR(50) NULL,
  CancelledOn DATETIME     NULL
);
GO

IF OBJECT_ID('dbo.WJCRM_POR1', 'U') IS NULL
CREATE TABLE dbo.WJCRM_POR1 (
  DocEntry   INT           NOT NULL CONSTRAINT FK_WJCRM_POR1_Doc REFERENCES dbo.WJCRM_OPOR(DocEntry),
  LineNum    INT           NOT NULL,
  ItemCode   NVARCHAR(50)  NOT NULL CONSTRAINT FK_WJCRM_POR1_Item REFERENCES dbo.WJCRM_OITM(ItemCode),
  ItemName   NVARCHAR(200) NOT NULL,
  WhsCode    NVARCHAR(20)  NOT NULL CONSTRAINT FK_WJCRM_POR1_Whs REFERENCES dbo.WJCRM_OWHS(WhsCode),
  Quantity   DECIMAL(19,4) NOT NULL,
  Price      DECIMAL(19,4) NOT NULL,
  LineTotal  DECIMAL(19,2) NOT NULL,
  CONSTRAINT PK_WJCRM_POR1 PRIMARY KEY (DocEntry, LineNum)
);
GO

/* ---------- Sales Order ---------- */
IF OBJECT_ID('dbo.WJCRM_ORDR', 'U') IS NULL
CREATE TABLE dbo.WJCRM_ORDR (
  DocEntry      INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_WJCRM_ORDR PRIMARY KEY,
  DocNum        INT           NOT NULL CONSTRAINT UQ_WJCRM_ORDR_DocNum UNIQUE,
  DocDate       DATE          NOT NULL,
  CardCode      NVARCHAR(30)  NULL CONSTRAINT FK_WJCRM_ORDR_Card REFERENCES dbo.WJCRM_OCRD(CardCode),
  CustomerName  NVARCHAR(200) NOT NULL,
  Mobile        NVARCHAR(20)  NULL,
  Remarks       NVARCHAR(500) NULL,
  SubTotal      DECIMAL(19,2) NOT NULL,
  Discount      DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_ORDR_Disc DEFAULT 0,
  RoundOff      DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_ORDR_Round DEFAULT 0,
  DocTotal      DECIMAL(19,2) NOT NULL,
  UPIAcctCode   NVARCHAR(30)  NULL CONSTRAINT FK_WJCRM_ORDR_UPIAcct REFERENCES dbo.WJCRM_OACT(AcctCode),
  UPIAmount     DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_ORDR_UPIAmt DEFAULT 0,
  UPIRefNo      NVARCHAR(50)  NULL,
  CashAcctCode  NVARCHAR(30)  NULL CONSTRAINT FK_WJCRM_ORDR_CashAcct REFERENCES dbo.WJCRM_OACT(AcctCode),
  CashAmount    DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_ORDR_CashAmt DEFAULT 0,
  Balance       DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_ORDR_Balance DEFAULT 0,
  Status        CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_ORDR_Status DEFAULT 'O',
  CreatedBy     NVARCHAR(50)  NULL,
  CreatedOn     DATETIME      NOT NULL CONSTRAINT DF_WJCRM_ORDR_CreatedOn DEFAULT GETDATE(),
  CancelledBy   NVARCHAR(50)  NULL,
  CancelledOn   DATETIME      NULL
);
GO

IF OBJECT_ID('dbo.WJCRM_RDR1', 'U') IS NULL
CREATE TABLE dbo.WJCRM_RDR1 (
  DocEntry     INT           NOT NULL CONSTRAINT FK_WJCRM_RDR1_Doc REFERENCES dbo.WJCRM_ORDR(DocEntry),
  LineNum      INT           NOT NULL,
  ItemCode     NVARCHAR(50)  NOT NULL CONSTRAINT FK_WJCRM_RDR1_Item REFERENCES dbo.WJCRM_OITM(ItemCode),
  ItemName     NVARCHAR(200) NOT NULL,
  WhsCode      NVARCHAR(20)  NOT NULL CONSTRAINT FK_WJCRM_RDR1_Whs REFERENCES dbo.WJCRM_OWHS(WhsCode),
  Quantity     DECIMAL(19,4) NOT NULL,
  LastPOPrice  DECIMAL(19,4) NULL,
  Price        DECIMAL(19,4) NOT NULL,
  LineTotal    DECIMAL(19,2) NOT NULL,
  CONSTRAINT PK_WJCRM_RDR1 PRIMARY KEY (DocEntry, LineNum)
);
GO

/* ---------- Journals (audit trail of every stock / balance movement) ---------- */
IF OBJECT_ID('dbo.WJCRM_OINM', 'U') IS NULL
CREATE TABLE dbo.WJCRM_OINM (
  TransId    INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_WJCRM_OINM PRIMARY KEY,
  TransType  NVARCHAR(20)  NOT NULL,   -- OPENING / ADJUST / PO / PO-CANCEL / SO / SO-CANCEL
  DocEntry   INT           NULL,
  DocNum     INT           NULL,
  ItemCode   NVARCHAR(50)  NOT NULL,
  WhsCode    NVARCHAR(20)  NOT NULL,
  InQty      DECIMAL(19,4) NOT NULL CONSTRAINT DF_WJCRM_OINM_In DEFAULT 0,
  OutQty     DECIMAL(19,4) NOT NULL CONSTRAINT DF_WJCRM_OINM_Out DEFAULT 0,
  Price      DECIMAL(19,4) NULL,
  CreatedBy  NVARCHAR(50)  NULL,
  CreatedOn  DATETIME      NOT NULL CONSTRAINT DF_WJCRM_OINM_CreatedOn DEFAULT GETDATE()
);
GO

IF OBJECT_ID('dbo.WJCRM_JDT1', 'U') IS NULL
CREATE TABLE dbo.WJCRM_JDT1 (
  TransId    INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_WJCRM_JDT1 PRIMARY KEY,
  TransType  NVARCHAR(20)  NOT NULL,   -- OPENING / ADJUST / PO / PO-CANCEL / SO / SO-CANCEL
  DocEntry   INT           NULL,
  DocNum     INT           NULL,
  AcctCode   NVARCHAR(30)  NOT NULL,
  Debit      DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_JDT1_Dr DEFAULT 0,   -- increases Balance
  Credit     DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_JDT1_Cr DEFAULT 0,   -- decreases Balance
  Remarks    NVARCHAR(300) NULL,
  CreatedBy  NVARCHAR(50)  NULL,
  CreatedOn  DATETIME      NOT NULL CONSTRAINT DF_WJCRM_JDT1_CreatedOn DEFAULT GETDATE()
);
GO

/* ---------- Helpful indexes ---------- */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_WJCRM_OPOR_DocDate')
  CREATE INDEX IX_WJCRM_OPOR_DocDate ON dbo.WJCRM_OPOR (DocDate) INCLUDE (DocTotal, Status);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_WJCRM_ORDR_DocDate')
  CREATE INDEX IX_WJCRM_ORDR_DocDate ON dbo.WJCRM_ORDR (DocDate) INCLUDE (DocTotal, Status);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_WJCRM_POR1_Item')
  CREATE INDEX IX_WJCRM_POR1_Item ON dbo.WJCRM_POR1 (ItemCode) INCLUDE (Price);
GO

/* ---------- Sales Quotation (2026-10) ----------
   Status: O = open, L = closed (copied to a Sales Order), C = cancelled. No stock / account postings. */
IF OBJECT_ID('dbo.WJCRM_OQUT', 'U') IS NULL
CREATE TABLE dbo.WJCRM_OQUT (
  DocEntry      INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_WJCRM_OQUT PRIMARY KEY,
  DocNum        INT           NOT NULL CONSTRAINT UQ_WJCRM_OQUT_DocNum UNIQUE,
  DocDate       DATE          NOT NULL,
  ValidUntil    DATE          NULL,
  CardCode      NVARCHAR(30)  NULL CONSTRAINT FK_WJCRM_OQUT_Card REFERENCES dbo.WJCRM_OCRD(CardCode),
  CustomerName  NVARCHAR(200) NOT NULL,
  Mobile        NVARCHAR(20)  NULL,
  Remarks       NVARCHAR(500) NULL,
  SubTotal      DECIMAL(19,2) NOT NULL,
  Discount      DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OQUT_Disc DEFAULT 0,
  RoundOff      DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OQUT_Round DEFAULT 0,
  DocTotal      DECIMAL(19,2) NOT NULL,
  Status        CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OQUT_Status DEFAULT 'O',
  TargetSOEntry INT           NULL,
  CreatedBy     NVARCHAR(50)  NULL,
  CreatedOn     DATETIME      NOT NULL CONSTRAINT DF_WJCRM_OQUT_CreatedOn DEFAULT GETDATE(),
  CancelledBy   NVARCHAR(50)  NULL,
  CancelledOn   DATETIME      NULL
);
GO

IF OBJECT_ID('dbo.WJCRM_QUT1', 'U') IS NULL
CREATE TABLE dbo.WJCRM_QUT1 (
  DocEntry   INT           NOT NULL CONSTRAINT FK_WJCRM_QUT1_Doc REFERENCES dbo.WJCRM_OQUT(DocEntry),
  LineNum    INT           NOT NULL,
  ItemCode   NVARCHAR(50)  NOT NULL CONSTRAINT FK_WJCRM_QUT1_Item REFERENCES dbo.WJCRM_OITM(ItemCode),
  ItemName   NVARCHAR(200) NOT NULL,
  WhsCode    NVARCHAR(20)  NOT NULL CONSTRAINT FK_WJCRM_QUT1_Whs REFERENCES dbo.WJCRM_OWHS(WhsCode),
  Quantity   DECIMAL(19,4) NOT NULL,
  Price      DECIMAL(19,4) NOT NULL,
  LineTotal  DECIMAL(19,2) NOT NULL,
  CONSTRAINT PK_WJCRM_QUT1 PRIMARY KEY (DocEntry, LineNum)
);
GO

/* ---------- Sales Order: quotation link, invoice link, stock flag ----------
   Sales Orders created before invoicing existed already took stock out (StockPosted = 'Y').
   New Sales Orders only book (commit) stock; the Sales Invoice takes it out. */
IF COL_LENGTH('dbo.WJCRM_ORDR', 'BaseQuoteEntry') IS NULL
  ALTER TABLE dbo.WJCRM_ORDR ADD BaseQuoteEntry INT NULL;
GO
IF COL_LENGTH('dbo.WJCRM_ORDR', 'TargetInvEntry') IS NULL
  ALTER TABLE dbo.WJCRM_ORDR ADD TargetInvEntry INT NULL;
GO
IF COL_LENGTH('dbo.WJCRM_ORDR', 'StockPosted') IS NULL
  ALTER TABLE dbo.WJCRM_ORDR ADD StockPosted CHAR(1) NOT NULL CONSTRAINT DF_WJCRM_ORDR_StockPosted DEFAULT 'Y' WITH VALUES;
GO

/* ---------- Sales Invoice (2026-10) ----------
   Takes stock out and collects the balance (UPI / Cash); the Sales Order advance is carried over.
   Status: O = posted, C = cancelled. */
IF OBJECT_ID('dbo.WJCRM_OINV', 'U') IS NULL
CREATE TABLE dbo.WJCRM_OINV (
  DocEntry      INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_WJCRM_OINV PRIMARY KEY,
  DocNum        INT           NOT NULL CONSTRAINT UQ_WJCRM_OINV_DocNum UNIQUE,
  DocDate       DATE          NOT NULL,
  BaseSOEntry   INT           NULL CONSTRAINT FK_WJCRM_OINV_SO REFERENCES dbo.WJCRM_ORDR(DocEntry),
  CardCode      NVARCHAR(30)  NULL CONSTRAINT FK_WJCRM_OINV_Card REFERENCES dbo.WJCRM_OCRD(CardCode),
  CustomerName  NVARCHAR(200) NOT NULL,
  Mobile        NVARCHAR(20)  NULL,
  Remarks       NVARCHAR(500) NULL,
  SubTotal      DECIMAL(19,2) NOT NULL,
  Discount      DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OINV_Disc DEFAULT 0,
  RoundOff      DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OINV_Round DEFAULT 0,
  DocTotal      DECIMAL(19,2) NOT NULL,
  AdvanceAmount DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OINV_Adv DEFAULT 0,
  UPIAcctCode   NVARCHAR(30)  NULL CONSTRAINT FK_WJCRM_OINV_UPIAcct REFERENCES dbo.WJCRM_OACT(AcctCode),
  UPIAmount     DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OINV_UPIAmt DEFAULT 0,
  UPIRefNo      NVARCHAR(50)  NULL,
  CashAcctCode  NVARCHAR(30)  NULL CONSTRAINT FK_WJCRM_OINV_CashAcct REFERENCES dbo.WJCRM_OACT(AcctCode),
  CashAmount    DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OINV_CashAmt DEFAULT 0,
  Balance       DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OINV_Balance DEFAULT 0,
  Status        CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OINV_Status DEFAULT 'O',
  CreatedBy     NVARCHAR(50)  NULL,
  CreatedOn     DATETIME      NOT NULL CONSTRAINT DF_WJCRM_OINV_CreatedOn DEFAULT GETDATE(),
  CancelledBy   NVARCHAR(50)  NULL,
  CancelledOn   DATETIME      NULL
);
GO

IF OBJECT_ID('dbo.WJCRM_INV1', 'U') IS NULL
CREATE TABLE dbo.WJCRM_INV1 (
  DocEntry     INT           NOT NULL CONSTRAINT FK_WJCRM_INV1_Doc REFERENCES dbo.WJCRM_OINV(DocEntry),
  LineNum      INT           NOT NULL,
  ItemCode     NVARCHAR(50)  NOT NULL CONSTRAINT FK_WJCRM_INV1_Item REFERENCES dbo.WJCRM_OITM(ItemCode),
  ItemName     NVARCHAR(200) NOT NULL,
  WhsCode      NVARCHAR(20)  NOT NULL CONSTRAINT FK_WJCRM_INV1_Whs REFERENCES dbo.WJCRM_OWHS(WhsCode),
  Quantity     DECIMAL(19,4) NOT NULL,
  Price        DECIMAL(19,4) NOT NULL,
  LineTotal    DECIMAL(19,2) NOT NULL,
  CONSTRAINT PK_WJCRM_INV1 PRIMARY KEY (DocEntry, LineNum)
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_WJCRM_OQUT_DocDate')
  CREATE INDEX IX_WJCRM_OQUT_DocDate ON dbo.WJCRM_OQUT (DocDate) INCLUDE (DocTotal, Status);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_WJCRM_OINV_DocDate')
  CREATE INDEX IX_WJCRM_OINV_DocDate ON dbo.WJCRM_OINV (DocDate) INCLUDE (DocTotal, Status);
GO

/* ---------- Per-user appearance (theme, colours, text size) as JSON ---------- */
IF COL_LENGTH('dbo.WJCRM_OUSR', 'Appearance') IS NULL
  ALTER TABLE dbo.WJCRM_OUSR ADD Appearance NVARCHAR(MAX) NULL;
GO

/* ---------- Edit of open documents: who changed it last ---------- */
IF COL_LENGTH('dbo.WJCRM_OPOR', 'UpdatedBy') IS NULL ALTER TABLE dbo.WJCRM_OPOR ADD UpdatedBy NVARCHAR(50) NULL, UpdatedOn DATETIME NULL;
IF COL_LENGTH('dbo.WJCRM_OQUT', 'UpdatedBy') IS NULL ALTER TABLE dbo.WJCRM_OQUT ADD UpdatedBy NVARCHAR(50) NULL, UpdatedOn DATETIME NULL;
IF COL_LENGTH('dbo.WJCRM_ORDR', 'UpdatedBy') IS NULL ALTER TABLE dbo.WJCRM_ORDR ADD UpdatedBy NVARCHAR(50) NULL, UpdatedOn DATETIME NULL;
IF COL_LENGTH('dbo.WJCRM_OINV', 'UpdatedBy') IS NULL ALTER TABLE dbo.WJCRM_OINV ADD UpdatedBy NVARCHAR(50) NULL, UpdatedOn DATETIME NULL;
GO

/* ---------- Daily Sales Order (2026-11) ----------
   A running sheet per customer: one line per delivery (date, item, warehouse, qty, price).
   Posts nothing (no stock, no accounts). "Convert to Sales Order" sums the lines per
   item + warehouse into a normal Sales Order (ORDR.BaseDailyEntry) and closes it.
   Status: O = open, L = closed (converted to SO), C = cancelled. */
IF OBJECT_ID('dbo.WJCRM_ODSO', 'U') IS NULL
CREATE TABLE dbo.WJCRM_ODSO (
  DocEntry      INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_WJCRM_ODSO PRIMARY KEY,
  DocNum        INT           NOT NULL CONSTRAINT UQ_WJCRM_ODSO_DocNum UNIQUE,
  DocDate       DATE          NOT NULL,
  CardCode      NVARCHAR(30)  NULL CONSTRAINT FK_WJCRM_ODSO_Card REFERENCES dbo.WJCRM_OCRD(CardCode),
  CustomerName  NVARCHAR(200) NOT NULL,
  Mobile        NVARCHAR(20)  NULL,
  Remarks       NVARCHAR(500) NULL,
  DocTotal      DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_ODSO_Total DEFAULT 0,
  Status        CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_ODSO_Status DEFAULT 'O',
  TargetSOEntry INT           NULL,
  CreatedBy     NVARCHAR(50)  NULL,
  CreatedOn     DATETIME      NOT NULL CONSTRAINT DF_WJCRM_ODSO_CreatedOn DEFAULT GETDATE(),
  UpdatedBy     NVARCHAR(50)  NULL,
  UpdatedOn     DATETIME      NULL,
  CancelledBy   NVARCHAR(50)  NULL,
  CancelledOn   DATETIME      NULL
);
GO

IF OBJECT_ID('dbo.WJCRM_DSO1', 'U') IS NULL
CREATE TABLE dbo.WJCRM_DSO1 (
  DocEntry   INT           NOT NULL CONSTRAINT FK_WJCRM_DSO1_Doc REFERENCES dbo.WJCRM_ODSO(DocEntry),
  LineNum    INT           NOT NULL,
  LineDate   DATE          NOT NULL,
  ItemCode   NVARCHAR(50)  NOT NULL CONSTRAINT FK_WJCRM_DSO1_Item REFERENCES dbo.WJCRM_OITM(ItemCode),
  ItemName   NVARCHAR(200) NOT NULL,
  WhsCode    NVARCHAR(20)  NOT NULL CONSTRAINT FK_WJCRM_DSO1_Whs REFERENCES dbo.WJCRM_OWHS(WhsCode),
  Quantity   DECIMAL(19,4) NOT NULL,
  Price      DECIMAL(19,4) NOT NULL,
  LineTotal  DECIMAL(19,2) NOT NULL,
  CONSTRAINT PK_WJCRM_DSO1 PRIMARY KEY (DocEntry, LineNum)
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_WJCRM_ODSO_DocDate')
  CREATE INDEX IX_WJCRM_ODSO_DocDate ON dbo.WJCRM_ODSO (DocDate) INCLUDE (DocTotal, Status);
GO

/* Sales Order converted from a Daily Sales Order. */
IF COL_LENGTH('dbo.WJCRM_ORDR', 'BaseDailyEntry') IS NULL
  ALTER TABLE dbo.WJCRM_ORDR ADD BaseDailyEntry INT NULL;
GO

/* =========================================================================
   2026-11 - SAP B1 style item types, BP accounts, Purchase Invoice, Journal Entry
   ========================================================================= */

/* ---------- Item Master: Sales / Purchase / Inventory item (none ticked = Service item) ----------
   Existing items were all stocked sales + purchase items. Only Inventory items move stock. */
IF COL_LENGTH('dbo.WJCRM_OITM', 'SellItem') IS NULL
  ALTER TABLE dbo.WJCRM_OITM ADD SellItem CHAR(1) NOT NULL CONSTRAINT DF_WJCRM_OITM_SellItem DEFAULT 'Y' WITH VALUES;
GO
IF COL_LENGTH('dbo.WJCRM_OITM', 'PrchseItem') IS NULL
  ALTER TABLE dbo.WJCRM_OITM ADD PrchseItem CHAR(1) NOT NULL CONSTRAINT DF_WJCRM_OITM_PrchseItem DEFAULT 'Y' WITH VALUES;
GO
IF COL_LENGTH('dbo.WJCRM_OITM', 'InvntItem') IS NULL
  ALTER TABLE dbo.WJCRM_OITM ADD InvntItem CHAR(1) NOT NULL CONSTRAINT DF_WJCRM_OITM_InvntItem DEFAULT 'Y' WITH VALUES;
GO

/* ---------- Account Master: "Vendor Account" is now "BP Account" (column IsVendor kept) ----------
   A BP account belongs to one Business Partner (OACT.CardCode <-> OCRD.AcctCode). */
IF COL_LENGTH('dbo.WJCRM_OACT', 'CardCode') IS NULL
  ALTER TABLE dbo.WJCRM_OACT ADD CardCode NVARCHAR(30) NULL;
GO

/* ---------- Purchase Order: SAP flow PO -> Purchase Invoice ----------
   POs added before Purchase Invoice existed took stock in / moved accounts themselves (StockPosted = 'Y').
   New POs (StockPosted = 'N') post nothing; the Purchase Invoice does. Status L = invoiced. */
IF COL_LENGTH('dbo.WJCRM_OPOR', 'StockPosted') IS NULL
  ALTER TABLE dbo.WJCRM_OPOR ADD StockPosted CHAR(1) NOT NULL CONSTRAINT DF_WJCRM_OPOR_StockPosted DEFAULT 'Y' WITH VALUES;
GO
IF COL_LENGTH('dbo.WJCRM_OPOR', 'TargetPIEntry') IS NULL
  ALTER TABLE dbo.WJCRM_OPOR ADD TargetPIEntry INT NULL;
GO

/* ---------- Purchase Invoice (A/P Invoice) ----------
   Stock IN (inventory items), Cash / UPI account - DocTotal, or Credit: vendor BP account + DocTotal.
   Status: O = posted, C = cancelled. */
IF OBJECT_ID('dbo.WJCRM_OPCH', 'U') IS NULL
CREATE TABLE dbo.WJCRM_OPCH (
  DocEntry     INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_WJCRM_OPCH PRIMARY KEY,
  DocNum       INT           NOT NULL CONSTRAINT UQ_WJCRM_OPCH_DocNum UNIQUE,
  DocDate      DATE          NOT NULL,
  BasePOEntry  INT           NULL CONSTRAINT FK_WJCRM_OPCH_PO REFERENCES dbo.WJCRM_OPOR(DocEntry),
  CardCode     NVARCHAR(30)  NOT NULL CONSTRAINT FK_WJCRM_OPCH_Card REFERENCES dbo.WJCRM_OCRD(CardCode),
  CardName     NVARCHAR(200) NOT NULL,
  PayType      NVARCHAR(10)  NOT NULL,          -- Cash / Card / UPI  (old rows: Credit)
  AcctCode     NVARCHAR(30)  NOT NULL CONSTRAINT FK_WJCRM_OPCH_Acct REFERENCES dbo.WJCRM_OACT(AcctCode),
  Remarks      NVARCHAR(500) NULL,
  SubTotal     DECIMAL(19,2) NOT NULL,
  Discount     DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OPCH_Disc DEFAULT 0,
  RoundOff     DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OPCH_Round DEFAULT 0,
  DocTotal     DECIMAL(19,2) NOT NULL,
  Status       CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OPCH_Status DEFAULT 'O',
  CreatedBy    NVARCHAR(50)  NULL,
  CreatedOn    DATETIME      NOT NULL CONSTRAINT DF_WJCRM_OPCH_CreatedOn DEFAULT GETDATE(),
  CancelledBy  NVARCHAR(50)  NULL,
  CancelledOn  DATETIME      NULL
);
GO

IF OBJECT_ID('dbo.WJCRM_PCH1', 'U') IS NULL
CREATE TABLE dbo.WJCRM_PCH1 (
  DocEntry   INT           NOT NULL CONSTRAINT FK_WJCRM_PCH1_Doc REFERENCES dbo.WJCRM_OPCH(DocEntry),
  LineNum    INT           NOT NULL,
  ItemCode   NVARCHAR(50)  NOT NULL CONSTRAINT FK_WJCRM_PCH1_Item REFERENCES dbo.WJCRM_OITM(ItemCode),
  ItemName   NVARCHAR(200) NOT NULL,
  WhsCode    NVARCHAR(20)  NOT NULL CONSTRAINT FK_WJCRM_PCH1_Whs REFERENCES dbo.WJCRM_OWHS(WhsCode),
  Quantity   DECIMAL(19,4) NOT NULL,
  Price      DECIMAL(19,4) NOT NULL,
  LineTotal  DECIMAL(19,2) NOT NULL,
  CONSTRAINT PK_WJCRM_PCH1 PRIMARY KEY (DocEntry, LineNum)
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_WJCRM_OPCH_DocDate')
  CREATE INDEX IX_WJCRM_OPCH_DocDate ON dbo.WJCRM_OPCH (DocDate) INCLUDE (DocTotal, Status);
GO

/* ---------- Sales Invoice: balance due goes on credit to the customer's BP account ---------- */
IF COL_LENGTH('dbo.WJCRM_OINV', 'BPAcctCode') IS NULL
  ALTER TABLE dbo.WJCRM_OINV ADD BPAcctCode NVARCHAR(30) NULL, BPAmount DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OINV_BPAmt DEFAULT 0 WITH VALUES;
GO

/* ---------- Payment Type = how the money is paid: Cash / Card (credit card) / UPI (2026-11) ----------
   Card accounts (IsCard) work like Cash / UPI accounts. Sales Order / Invoice get a Card payment next to UPI / Cash.
   A Purchase Invoice always posts twice: payment account - DocTotal and the vendor's BP Account + DocTotal
   (BPAcctCode / BPAmount keep what was posted so cancel can reverse it). */
IF COL_LENGTH('dbo.WJCRM_OACT', 'IsCard') IS NULL
  ALTER TABLE dbo.WJCRM_OACT ADD IsCard CHAR(1) NOT NULL CONSTRAINT DF_WJCRM_OACT_IsCard DEFAULT 'N' WITH VALUES;
GO
IF COL_LENGTH('dbo.WJCRM_ORDR', 'CardAcctCode') IS NULL
  ALTER TABLE dbo.WJCRM_ORDR ADD CardAcctCode NVARCHAR(30) NULL CONSTRAINT FK_WJCRM_ORDR_CardAcct REFERENCES dbo.WJCRM_OACT(AcctCode),
                                 CardAmount DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_ORDR_CardAmt DEFAULT 0 WITH VALUES;
GO
IF COL_LENGTH('dbo.WJCRM_OINV', 'CardAcctCode') IS NULL
  ALTER TABLE dbo.WJCRM_OINV ADD CardAcctCode NVARCHAR(30) NULL CONSTRAINT FK_WJCRM_OINV_CardAcct REFERENCES dbo.WJCRM_OACT(AcctCode),
                                 CardAmount DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OINV_CardAmt DEFAULT 0 WITH VALUES;
GO
IF COL_LENGTH('dbo.WJCRM_OPCH', 'BPAcctCode') IS NULL
  ALTER TABLE dbo.WJCRM_OPCH ADD BPAcctCode NVARCHAR(30) NULL, BPAmount DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OPCH_BPAmt DEFAULT 0 WITH VALUES;
GO

/* ---------- Journal Entry header (OJDT); the lines are WJCRM_JDT1 ----------
   Auto entries are created by every posting document (Origin PO / PI / SO / INV ...),
   manual entries (Origin JE) must balance: total Debit = total Credit.
   Status: O = posted, C = reversed (manual only). */
IF OBJECT_ID('dbo.WJCRM_OJDT', 'U') IS NULL
CREATE TABLE dbo.WJCRM_OJDT (
  JournalId    INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_WJCRM_OJDT PRIMARY KEY,
  RefDate      DATE          NOT NULL,
  Origin       NVARCHAR(20)  NOT NULL,
  BaseEntry    INT           NULL,
  BaseNum      INT           NULL,
  Ref1         NVARCHAR(50)  NULL,
  Remarks      NVARCHAR(300) NULL,
  IsManual     CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OJDT_IsManual DEFAULT 'N',
  TotalDebit   DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OJDT_Dr DEFAULT 0,
  TotalCredit  DECIMAL(19,2) NOT NULL CONSTRAINT DF_WJCRM_OJDT_Cr DEFAULT 0,
  Status       CHAR(1)       NOT NULL CONSTRAINT DF_WJCRM_OJDT_Status DEFAULT 'O',
  ReversalOf   INT           NULL,
  CreatedBy    NVARCHAR(50)  NULL,
  CreatedOn    DATETIME      NOT NULL CONSTRAINT DF_WJCRM_OJDT_CreatedOn DEFAULT GETDATE(),
  CancelledBy  NVARCHAR(50)  NULL,
  CancelledOn  DATETIME      NULL
);
GO

IF COL_LENGTH('dbo.WJCRM_JDT1', 'JournalId') IS NULL
  ALTER TABLE dbo.WJCRM_JDT1 ADD JournalId INT NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_WJCRM_JDT1_Journal')
  CREATE INDEX IX_WJCRM_JDT1_Journal ON dbo.WJCRM_JDT1 (JournalId);
GO
-- Plain (not filtered) index: a filtered index would make every JDT1 insert fail under QUOTED_IDENTIFIER OFF.
IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_WJCRM_JDT1_Doc' AND has_filter = 1)
  DROP INDEX IX_WJCRM_JDT1_Doc ON dbo.WJCRM_JDT1;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_WJCRM_JDT1_Doc')
  CREATE INDEX IX_WJCRM_JDT1_Doc ON dbo.WJCRM_JDT1 (DocEntry, TransType) INCLUDE (JournalId);
GO
