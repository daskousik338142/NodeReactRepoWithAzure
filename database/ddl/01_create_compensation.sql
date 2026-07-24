-- 01_create_compensation.sql
-- Azure SQL DB schema for the Compensation Report

IF SCHEMA_ID('reports') IS NULL EXEC('CREATE SCHEMA reports');
GO

-- Drop in dependency order: view -> child table (Compensation) -> parent (Employee)
IF OBJECT_ID('reports.vw_CurrentCompensation', 'V') IS NOT NULL DROP VIEW reports.vw_CurrentCompensation;
IF OBJECT_ID('reports.Compensation', 'U') IS NOT NULL DROP TABLE reports.Compensation;
IF OBJECT_ID('reports.Employee', 'U') IS NOT NULL DROP TABLE reports.Employee;
GO

CREATE TABLE reports.Employee (
    EmployeeId       INT             NOT NULL PRIMARY KEY,
    FullName         NVARCHAR(200)   NOT NULL,
    Email            NVARCHAR(256)   NOT NULL UNIQUE,
    Department       NVARCHAR(100)   NOT NULL,
    JobTitle         NVARCHAR(150)   NOT NULL,
    HireDate         DATE            NOT NULL,
    ManagerEmployeeId INT            NULL,
    CreatedAt        DATETIME2(3)    NOT NULL CONSTRAINT DF_Employee_CreatedAt DEFAULT SYSUTCDATETIME()
);
GO

CREATE TABLE reports.Compensation (
    CompensationId   BIGINT          IDENTITY(1,1) NOT NULL PRIMARY KEY,
    EmployeeId       INT             NOT NULL,
    EffectiveDate    DATE            NOT NULL,
    BaseSalary       DECIMAL(12,2)   NOT NULL,
    Bonus            DECIMAL(12,2)   NOT NULL CONSTRAINT DF_Compensation_Bonus DEFAULT (0),
    StockGrantValue  DECIMAL(12,2)   NOT NULL CONSTRAINT DF_Compensation_Stock DEFAULT (0),
    Currency         CHAR(3)         NOT NULL CONSTRAINT DF_Compensation_Currency DEFAULT ('USD'),
    PayGrade         NVARCHAR(20)    NULL,
    Notes            NVARCHAR(500)   NULL,
    CreatedAt        DATETIME2(3)    NOT NULL CONSTRAINT DF_Compensation_CreatedAt DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_Compensation_Employee FOREIGN KEY (EmployeeId) REFERENCES reports.Employee(EmployeeId)
);
GO

CREATE INDEX IX_Compensation_EmployeeId_EffectiveDate
    ON reports.Compensation (EmployeeId, EffectiveDate DESC);
GO

-- View used by the API
IF OBJECT_ID('reports.vw_CurrentCompensation', 'V') IS NOT NULL DROP VIEW reports.vw_CurrentCompensation;
GO
CREATE VIEW reports.vw_CurrentCompensation
AS
    WITH latest AS (
        SELECT c.*,
               ROW_NUMBER() OVER (PARTITION BY c.EmployeeId ORDER BY c.EffectiveDate DESC, c.CompensationId DESC) AS rn
        FROM reports.Compensation c
    )
    SELECT
        e.EmployeeId,
        e.FullName,
        e.Email,
        e.Department,
        e.JobTitle,
        l.EffectiveDate,
        l.BaseSalary,
        l.Bonus,
        l.StockGrantValue,
        (l.BaseSalary + l.Bonus + l.StockGrantValue) AS TotalCompensation,
        l.Currency,
        l.PayGrade
    FROM reports.Employee e
    JOIN latest l ON l.EmployeeId = e.EmployeeId AND l.rn = 1;
GO
