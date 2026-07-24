-- 00_create_db.sql — run first against the [master] DB
IF DB_ID('reportsdb') IS NULL
BEGIN
    PRINT 'Creating database reportsdb...';
    CREATE DATABASE reportsdb;
END
ELSE
    PRINT 'Database reportsdb already exists.';
GO
