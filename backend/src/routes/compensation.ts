import { Router } from 'express';
import { getPool } from '../db/sql';
import { requireAuth } from '../auth/jwt';
import { logger } from '../logger';

export const compensationRouter = Router();

compensationRouter.get('/', requireAuth, async (req, res) => {
  try {
    const pool = await getPool();
    const result = await pool.request().query(`
      SELECT EmployeeId, FullName, Email, Department, JobTitle,
             EffectiveDate, BaseSalary, Bonus, StockGrantValue,
             TotalCompensation, Currency, PayGrade
      FROM reports.vw_CurrentCompensation
      ORDER BY Department, FullName;
    `);
    res.json({ items: result.recordset });
  } catch (err) {
    logger.error({ err, user: req.user?.sub }, 'compensation query failed');
    res.status(500).json({ error: 'internal_error' });
  }
});
