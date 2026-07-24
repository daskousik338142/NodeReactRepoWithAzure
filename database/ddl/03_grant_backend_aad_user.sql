-- 03_grant_backend_aad_user.sql
-- Run against the reportsdb database as the AAD admin of the SQL server.
--
-- Pre-requisite:
--   1. Set the AAD admin on the SQL server (a security group is best):
--        az sql server ad-admin create -g <rg> -s <sql-server> `
--          --display-name "SQL AAD Admins" --object-id <group-object-id>
--   2. Add the backend UAMI's principal (or a group containing it) as a member of that AAD group.
--
-- Then run this script — parameterized on the UAMI display name (default: mi-backend-repts-prod).

DECLARE @backend_identity_name sysname = N'mi-backend-repts-prod';

DECLARE @sql nvarchar(max);

-- Create the user backed by the managed identity (idempotent)
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = @backend_identity_name)
BEGIN
    SET @sql = N'CREATE USER [' + @backend_identity_name + N'] FROM EXTERNAL PROVIDER;';
    EXEC (@sql);
END

-- Grant least-privilege read for the compensation view
IF NOT EXISTS (
    SELECT 1
    FROM sys.database_role_members drm
    JOIN sys.database_principals r ON r.principal_id = drm.role_principal_id
    JOIN sys.database_principals m ON m.principal_id = drm.member_principal_id
    WHERE r.name = 'db_datareader' AND m.name = @backend_identity_name
)
BEGIN
    SET @sql = N'ALTER ROLE db_datareader ADD MEMBER [' + @backend_identity_name + N'];';
    EXEC (@sql);
END

PRINT 'Backend AAD user configured: ' + @backend_identity_name;
GO
