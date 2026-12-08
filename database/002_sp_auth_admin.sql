/* =========================================================================
   WJCRM - 002 Stored procedures: Auth, Sessions, OTP, Users, Company, License
   Every procedure is dropped and re-created, so the latest version is
   always deployed when the backend auto-runs this file on start.
   Business-rule errors are raised with THROW 50001..50099 - the Node
   backend turns those into HTTP 400 responses with the same message.
   ========================================================================= */

/* ---------------------------- AUTH ---------------------------- */
IF OBJECT_ID('dbo.WJCRM_SP_Auth_GetUser', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Auth_GetUser;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Auth_GetUser
  @UserCode NVARCHAR(50) = NULL,
  @UserId   INT = NULL
AS
BEGIN
  SET NOCOUNT ON;
  SELECT TOP 1 UserId, UserCode, UserName, Email, Mobile, PasswordHash, IsAdmin, Active, LastLoginOn
  FROM dbo.WJCRM_OUSR
  WHERE (@UserId IS NOT NULL AND UserId = @UserId)
     OR (@UserId IS NULL AND UserCode = @UserCode);
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Session_Start', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Session_Start;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Session_Start
  @SessionId NVARCHAR(64),
  @UserId    INT,
  @UserCode  NVARCHAR(50),
  @IPAddress NVARCHAR(64)  = NULL,
  @UserAgent NVARCHAR(300) = NULL
AS
BEGIN
  SET NOCOUNT ON;
  -- Single session per user: a new login ends every other active session of that user.
  UPDATE dbo.WJCRM_OSES SET Active = 'N', LogoutOn = GETDATE(), EndReason = 'Replaced'
  WHERE UserId = @UserId AND Active = 'Y';

  INSERT INTO dbo.WJCRM_OSES (SessionId, UserId, UserCode, IPAddress, UserAgent, LoginOn, Active)
  VALUES (@SessionId, @UserId, @UserCode, @IPAddress, LEFT(@UserAgent, 300), GETDATE(), 'Y');

  UPDATE dbo.WJCRM_OUSR SET LastLoginOn = GETDATE() WHERE UserId = @UserId;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Session_End', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Session_End;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Session_End
  @SessionId NVARCHAR(64),
  @Reason    NVARCHAR(20) = 'Logout'
AS
BEGIN
  SET NOCOUNT ON;
  UPDATE dbo.WJCRM_OSES SET Active = 'N', LogoutOn = GETDATE(), EndReason = @Reason
  WHERE SessionId = @SessionId AND Active = 'Y';
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Session_IsActive', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Session_IsActive;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Session_IsActive
  @SessionId NVARCHAR(64)
AS
BEGIN
  SET NOCOUNT ON;
  SELECT CAST(CASE WHEN EXISTS (
           SELECT 1 FROM dbo.WJCRM_OSES s
           INNER JOIN dbo.WJCRM_OUSR u ON u.UserId = s.UserId
           WHERE s.SessionId = @SessionId AND s.Active = 'Y' AND u.Active = 'Y'
         ) THEN 1 ELSE 0 END AS BIT) AS IsActive,
         (SELECT EndReason FROM dbo.WJCRM_OSES WHERE SessionId = @SessionId) AS EndReason;
END
GO

/* ------------------------- FORGOT PASSWORD ------------------------- */
IF OBJECT_ID('dbo.WJCRM_SP_Otp_Create', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Otp_Create;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Otp_Create
  @UserCode      NVARCHAR(50),
  @Email         NVARCHAR(150),
  @OTP           NVARCHAR(10),
  @ExpiryMinutes INT = 10
AS
BEGIN
  SET NOCOUNT ON;
  DECLARE @UserId INT, @UserName NVARCHAR(150);

  SELECT @UserId = UserId, @UserName = UserName
  FROM dbo.WJCRM_OUSR
  WHERE UserCode = @UserCode AND LOWER(LTRIM(RTRIM(Email))) = LOWER(LTRIM(RTRIM(@Email))) AND Active = 'Y';

  IF @UserId IS NULL
    THROW 50001, 'Login ID and Gmail Id do not match any active user.', 1;

  -- Any older unused OTP for this user is invalidated.
  UPDATE dbo.WJCRM_OTP SET IsUsed = 'Y' WHERE UserId = @UserId AND IsUsed = 'N';

  INSERT INTO dbo.WJCRM_OTP (UserId, Email, OTP, ExpiresAt)
  VALUES (@UserId, @Email, @OTP, DATEADD(MINUTE, @ExpiryMinutes, GETDATE()));

  SELECT SCOPE_IDENTITY() AS OtpId, @UserName AS UserName;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Otp_Verify', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Otp_Verify;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Otp_Verify
  @UserCode NVARCHAR(50),
  @OTP      NVARCHAR(10)
AS
BEGIN
  SET NOCOUNT ON;
  DECLARE @OtpId INT, @UserId INT;

  SELECT TOP 1 @OtpId = o.OtpId, @UserId = o.UserId
  FROM dbo.WJCRM_OTP o
  INNER JOIN dbo.WJCRM_OUSR u ON u.UserId = o.UserId
  WHERE u.UserCode = @UserCode AND o.OTP = @OTP AND o.IsUsed = 'N' AND o.ExpiresAt > GETDATE()
  ORDER BY o.OtpId DESC;

  IF @OtpId IS NULL
    THROW 50002, 'OTP is invalid or has expired.', 1;

  UPDATE dbo.WJCRM_OTP SET VerifiedAt = GETDATE() WHERE OtpId = @OtpId;
  SELECT @OtpId AS OtpId, @UserId AS UserId;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Auth_ResetPassword', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Auth_ResetPassword;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Auth_ResetPassword
  @OtpId        INT,
  @PasswordHash NVARCHAR(200)
AS
BEGIN
  SET NOCOUNT ON;
  DECLARE @UserId INT;
  SELECT @UserId = UserId FROM dbo.WJCRM_OTP
  WHERE OtpId = @OtpId AND IsUsed = 'N' AND VerifiedAt IS NOT NULL;

  IF @UserId IS NULL
    THROW 50003, 'OTP already used or not verified. Please request a new OTP.', 1;

  BEGIN TRY
  BEGIN TRAN;
    UPDATE dbo.WJCRM_OUSR SET PasswordHash = @PasswordHash, UpdatedBy = 'FORGOT-PWD', UpdatedOn = GETDATE()
    WHERE UserId = @UserId;
    UPDATE dbo.WJCRM_OTP SET IsUsed = 'Y' WHERE OtpId = @OtpId;
    -- Force re-login everywhere after a password reset.
    UPDATE dbo.WJCRM_OSES SET Active = 'N', LogoutOn = GETDATE() WHERE UserId = @UserId AND Active = 'Y';
  COMMIT;
  END TRY
  BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
  END CATCH
END
GO

/* ------------------------------ USERS ------------------------------ */
IF OBJECT_ID('dbo.WJCRM_SP_User_List', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_User_List;
GO
CREATE PROCEDURE dbo.WJCRM_SP_User_List
  @Search NVARCHAR(100) = ''
AS
BEGIN
  SET NOCOUNT ON;
  SELECT UserId, UserCode, UserName, Email, Mobile, IsAdmin, Active, LastLoginOn, CreatedOn
  FROM dbo.WJCRM_OUSR
  WHERE @Search = '' OR UserCode LIKE '%' + @Search + '%' OR UserName LIKE '%' + @Search + '%'
        OR Email LIKE '%' + @Search + '%'
  ORDER BY UserId DESC;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_User_Save', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_User_Save;
GO
CREATE PROCEDURE dbo.WJCRM_SP_User_Save
  @UserId       INT = 0,             -- 0 = new user
  @UserCode     NVARCHAR(50),
  @UserName     NVARCHAR(150),
  @Email        NVARCHAR(150) = NULL,
  @Mobile       NVARCHAR(20)  = NULL,
  @PasswordHash NVARCHAR(200) = NULL, -- NULL on update = keep current password
  @IsAdmin      CHAR(1) = 'N',
  @Active       CHAR(1) = 'Y',
  @ActionBy     NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;

  IF EXISTS (SELECT 1 FROM dbo.WJCRM_OUSR WHERE UserCode = @UserCode AND UserId <> ISNULL(@UserId, 0))
    THROW 50010, 'Login ID already exists.', 1;

  -- License "Max Users" check (only counts active users).
  DECLARE @MaxUsers INT = (SELECT TOP 1 MaxUsers FROM dbo.WJCRM_OLIC WHERE Status = 'Active' ORDER BY LicenseId DESC);
  IF @Active = 'Y' AND @MaxUsers IS NOT NULL
     AND (SELECT COUNT(*) FROM dbo.WJCRM_OUSR WHERE Active = 'Y' AND UserId <> ISNULL(@UserId, 0)) >= @MaxUsers
    THROW 50011, 'Active user limit for this license has been reached.', 1;

  IF ISNULL(@UserId, 0) = 0
  BEGIN
    IF @PasswordHash IS NULL THROW 50012, 'Password is required for a new user.', 1;
    INSERT INTO dbo.WJCRM_OUSR (UserCode, UserName, Email, Mobile, PasswordHash, IsAdmin, Active, CreatedBy)
    VALUES (@UserCode, @UserName, @Email, @Mobile, @PasswordHash, @IsAdmin, @Active, @ActionBy);
    SET @UserId = SCOPE_IDENTITY();
  END
  ELSE
  BEGIN
    IF NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OUSR WHERE UserId = @UserId) THROW 50013, 'User not found.', 1;
    UPDATE dbo.WJCRM_OUSR SET
      UserCode = @UserCode, UserName = @UserName, Email = @Email, Mobile = @Mobile,
      PasswordHash = ISNULL(@PasswordHash, PasswordHash),
      IsAdmin = @IsAdmin, Active = @Active, UpdatedBy = @ActionBy, UpdatedOn = GETDATE()
    WHERE UserId = @UserId;

    IF @Active = 'N'
      UPDATE dbo.WJCRM_OSES SET Active = 'N', LogoutOn = GETDATE() WHERE UserId = @UserId AND Active = 'Y';
  END

  SELECT @UserId AS UserId;
END
GO

/* ----------------------------- COMPANY ----------------------------- */
IF OBJECT_ID('dbo.WJCRM_SP_Company_List', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Company_List;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Company_List
  @Search NVARCHAR(100) = ''
AS
BEGIN
  SET NOCOUNT ON;
  SELECT CompanyId, CompanyName, GSTIN, Address, Phone, Email, LogoBase64, Active, CreatedOn, UpdatedOn
  FROM dbo.WJCRM_OCMP
  WHERE @Search = '' OR CompanyId LIKE '%' + @Search + '%' OR CompanyName LIKE '%' + @Search + '%'
        OR GSTIN LIKE '%' + @Search + '%'
  ORDER BY CompanyName;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Company_GetPublic', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Company_GetPublic;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Company_GetPublic
AS
BEGIN
  SET NOCOUNT ON;
  -- Shown on the Login screen ("Client Name and Icon") - no auth required.
  SELECT TOP 1 CompanyId, CompanyName, LogoBase64
  FROM dbo.WJCRM_OCMP WHERE Active = 'Y'
  ORDER BY CreatedOn;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Company_GetCurrent', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Company_GetCurrent;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Company_GetCurrent
AS
BEGIN
  SET NOCOUNT ON;
  -- Letterhead for printed / PDF documents (any signed-in user).
  SELECT TOP 1 CompanyId, CompanyName, GSTIN, Address, Phone, Email, LogoBase64
  FROM dbo.WJCRM_OCMP WHERE Active = 'Y'
  ORDER BY CreatedOn;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Company_Save', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Company_Save;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Company_Save
  @IsNew       BIT,
  @CompanyId   NVARCHAR(20),
  @CompanyName NVARCHAR(200),
  @GSTIN       NVARCHAR(20)  = NULL,
  @Address     NVARCHAR(500) = NULL,
  @Phone       NVARCHAR(20)  = NULL,
  @Email       NVARCHAR(150) = NULL,
  @LogoBase64  NVARCHAR(MAX) = NULL,
  @Active      CHAR(1) = 'Y',
  @ActionBy    NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  IF @IsNew = 1
  BEGIN
    IF EXISTS (SELECT 1 FROM dbo.WJCRM_OCMP WHERE CompanyId = @CompanyId)
      THROW 50020, 'Company ID already exists.', 1;
    INSERT INTO dbo.WJCRM_OCMP (CompanyId, CompanyName, GSTIN, Address, Phone, Email, LogoBase64, Active, CreatedBy)
    VALUES (@CompanyId, @CompanyName, @GSTIN, @Address, @Phone, @Email, @LogoBase64, @Active, @ActionBy);
  END
  ELSE
  BEGIN
    IF NOT EXISTS (SELECT 1 FROM dbo.WJCRM_OCMP WHERE CompanyId = @CompanyId)
      THROW 50021, 'Company not found.', 1;
    UPDATE dbo.WJCRM_OCMP SET
      CompanyName = @CompanyName, GSTIN = @GSTIN, Address = @Address, Phone = @Phone, Email = @Email,
      LogoBase64 = @LogoBase64, Active = @Active, UpdatedBy = @ActionBy, UpdatedOn = GETDATE()
    WHERE CompanyId = @CompanyId;
  END
  SELECT @CompanyId AS CompanyId;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_Company_Delete', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_Company_Delete;
GO
CREATE PROCEDURE dbo.WJCRM_SP_Company_Delete
  @CompanyId NVARCHAR(20)
AS
BEGIN
  SET NOCOUNT ON;
  DELETE FROM dbo.WJCRM_OCMP WHERE CompanyId = @CompanyId;
END
GO

/* ----------------------------- LICENSE ----------------------------- */
IF OBJECT_ID('dbo.WJCRM_SP_License_List', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_License_List;
GO
CREATE PROCEDURE dbo.WJCRM_SP_License_List
AS
BEGIN
  SET NOCOUNT ON;
  SELECT l.LicenseId, l.LicenseKey, l.CompanyId, c.CompanyName, l.LicenseType, l.MaxUsers,
         l.ValidFrom, l.ValidTo, l.Status, l.CreatedOn, l.UpdatedOn,
         CAST(CASE WHEN l.ValidTo < CAST(GETDATE() AS DATE) THEN 1 ELSE 0 END AS BIT) AS IsExpired,
         DATEDIFF(DAY, CAST(GETDATE() AS DATE), l.ValidTo) AS DaysLeft
  FROM dbo.WJCRM_OLIC l
  LEFT JOIN dbo.WJCRM_OCMP c ON c.CompanyId = l.CompanyId
  ORDER BY l.LicenseId DESC;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_License_Current', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_License_Current;
GO
CREATE PROCEDURE dbo.WJCRM_SP_License_Current
AS
BEGIN
  SET NOCOUNT ON;
  -- The latest license row is the one in force for the whole portal.
  SELECT TOP 1 LicenseId, LicenseKey, CompanyId, LicenseType, MaxUsers, ValidFrom, ValidTo, Status,
         CAST(CASE WHEN Status = 'Active' AND CAST(GETDATE() AS DATE) BETWEEN ValidFrom AND ValidTo
                   THEN 1 ELSE 0 END AS BIT) AS IsValid,
         DATEDIFF(DAY, CAST(GETDATE() AS DATE), ValidTo) AS DaysLeft,
         (SELECT COUNT(*) FROM dbo.WJCRM_OUSR WHERE Active = 'Y') AS ActiveUsers
  FROM dbo.WJCRM_OLIC
  ORDER BY LicenseId DESC;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_License_Save', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_License_Save;
GO
CREATE PROCEDURE dbo.WJCRM_SP_License_Save
  @LicenseId   INT = 0,
  @LicenseKey  NVARCHAR(100),
  @CompanyId   NVARCHAR(20) = NULL,
  @LicenseType NVARCHAR(30) = 'Standard',
  @MaxUsers    INT = NULL,
  @ValidFrom   DATE,
  @ValidTo     DATE,
  @Status      NVARCHAR(20) = 'Active',
  @ActionBy    NVARCHAR(50)
AS
BEGIN
  SET NOCOUNT ON;
  IF @ValidTo < @ValidFrom THROW 50030, 'Valid To must be on or after Valid From.', 1;

  IF ISNULL(@LicenseId, 0) = 0
  BEGIN
    INSERT INTO dbo.WJCRM_OLIC (LicenseKey, CompanyId, LicenseType, MaxUsers, ValidFrom, ValidTo, Status, CreatedBy)
    VALUES (@LicenseKey, @CompanyId, @LicenseType, @MaxUsers, @ValidFrom, @ValidTo, @Status, @ActionBy);
    SET @LicenseId = SCOPE_IDENTITY();
  END
  ELSE
    UPDATE dbo.WJCRM_OLIC SET
      LicenseKey = @LicenseKey, CompanyId = @CompanyId, LicenseType = @LicenseType, MaxUsers = @MaxUsers,
      ValidFrom = @ValidFrom, ValidTo = @ValidTo, Status = @Status, UpdatedBy = @ActionBy, UpdatedOn = GETDATE()
    WHERE LicenseId = @LicenseId;

  SELECT @LicenseId AS LicenseId;
END
GO

/* ------------------------- APPEARANCE (per user) ------------------------- */
IF OBJECT_ID('dbo.WJCRM_SP_User_GetAppearance', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_User_GetAppearance;
GO
CREATE PROCEDURE dbo.WJCRM_SP_User_GetAppearance
  @UserId INT
AS
BEGIN
  SET NOCOUNT ON;
  SELECT Appearance FROM dbo.WJCRM_OUSR WHERE UserId = @UserId;
END
GO

IF OBJECT_ID('dbo.WJCRM_SP_User_SaveAppearance', 'P') IS NOT NULL DROP PROCEDURE dbo.WJCRM_SP_User_SaveAppearance;
GO
CREATE PROCEDURE dbo.WJCRM_SP_User_SaveAppearance
  @UserId     INT,
  @Appearance NVARCHAR(MAX)
AS
BEGIN
  SET NOCOUNT ON;
  IF @Appearance IS NOT NULL AND ISJSON(@Appearance) = 0 THROW 50050, 'Appearance settings are not valid.', 1;
  UPDATE dbo.WJCRM_OUSR SET Appearance = @Appearance WHERE UserId = @UserId;
  SELECT Appearance FROM dbo.WJCRM_OUSR WHERE UserId = @UserId;
END
GO
