-- 02_seed_compensation.sql
-- Sample employee + compensation data

SET NOCOUNT ON;

DELETE FROM reports.Compensation;
DELETE FROM reports.Employee;

INSERT INTO reports.Employee (EmployeeId, FullName, Email, Department, JobTitle, HireDate, ManagerEmployeeId) VALUES
 (1001, N'Ava Thompson',    N'ava.thompson@example.com',    N'Engineering', N'VP Engineering',       '2016-03-14', NULL),
 (1002, N'Ben Nakamura',    N'ben.nakamura@example.com',    N'Engineering', N'Principal Engineer',   '2017-08-01', 1001),
 (1003, N'Carla Ruiz',      N'carla.ruiz@example.com',      N'Engineering', N'Senior Engineer',      '2019-05-20', 1002),
 (1004, N'David Chen',      N'david.chen@example.com',      N'Engineering', N'Engineer II',          '2021-11-02', 1002),
 (1005, N'Elena Petrova',   N'elena.petrova@example.com',   N'Product',     N'Director of Product',  '2018-01-09', NULL),
 (1006, N'Farid Khan',      N'farid.khan@example.com',      N'Product',     N'Senior PM',            '2020-04-27', 1005),
 (1007, N'Grace O''Connor', N'grace.oconnor@example.com',   N'Design',      N'Lead Designer',        '2019-09-15', NULL),
 (1008, N'Hiro Tanaka',     N'hiro.tanaka@example.com',     N'Data',        N'Data Scientist',       '2022-02-14', 1001),
 (1009, N'Isla Fernandez',  N'isla.fernandez@example.com',  N'Sales',       N'Regional Sales Lead',  '2015-06-30', NULL),
 (1010, N'Jamal Wright',    N'jamal.wright@example.com',    N'Sales',       N'Account Executive',    '2023-01-10', 1009);

INSERT INTO reports.Compensation (EmployeeId, EffectiveDate, BaseSalary, Bonus, StockGrantValue, Currency, PayGrade, Notes) VALUES
 (1001, '2024-04-01', 245000.00, 60000.00, 120000.00, 'USD', 'L8',  N'Annual review 2024'),
 (1001, '2025-04-01', 260000.00, 70000.00, 140000.00, 'USD', 'L8',  N'Annual review 2025'),
 (1002, '2024-04-01', 205000.00, 40000.00,  80000.00, 'USD', 'L7',  N'Annual review 2024'),
 (1002, '2025-04-01', 218000.00, 45000.00,  90000.00, 'USD', 'L7',  N'Annual review 2025'),
 (1003, '2024-04-01', 165000.00, 20000.00,  40000.00, 'USD', 'L6',  N'Annual review 2024'),
 (1003, '2025-04-01', 178000.00, 25000.00,  50000.00, 'USD', 'L6',  N'Promotion adjustment'),
 (1004, '2024-04-01', 132000.00, 12000.00,  20000.00, 'USD', 'L5',  N'Annual review 2024'),
 (1004, '2025-04-01', 142000.00, 15000.00,  25000.00, 'USD', 'L5',  N'Annual review 2025'),
 (1005, '2024-04-01', 220000.00, 55000.00,  95000.00, 'USD', 'D2',  N'Director band'),
 (1005, '2025-04-01', 232000.00, 60000.00, 110000.00, 'USD', 'D2',  N'Annual review 2025'),
 (1006, '2024-04-01', 175000.00, 25000.00,  50000.00, 'USD', 'M6',  N'Annual review 2024'),
 (1006, '2025-04-01', 186000.00, 30000.00,  60000.00, 'USD', 'M6',  N'Annual review 2025'),
 (1007, '2024-04-01', 160000.00, 18000.00,  35000.00, 'USD', 'D1',  N'Annual review 2024'),
 (1007, '2025-04-01', 172000.00, 22000.00,  45000.00, 'USD', 'D1',  N'Annual review 2025'),
 (1008, '2024-04-01', 148000.00, 15000.00,  30000.00, 'USD', 'DS3', N'Annual review 2024'),
 (1008, '2025-04-01', 158000.00, 18000.00,  38000.00, 'USD', 'DS3', N'Annual review 2025'),
 (1009, '2024-04-01', 155000.00, 90000.00,  25000.00, 'USD', 'S5',  N'OTE 245k'),
 (1009, '2025-04-01', 160000.00, 95000.00,  30000.00, 'USD', 'S5',  N'OTE 255k'),
 (1010, '2024-04-01', 105000.00, 55000.00,  10000.00, 'USD', 'S3',  N'OTE 160k'),
 (1010, '2025-04-01', 112000.00, 62000.00,  15000.00, 'USD', 'S3',  N'OTE 174k');

PRINT 'Seed complete.';
GO
