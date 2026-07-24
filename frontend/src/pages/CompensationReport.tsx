import { useEffect, useState } from 'react';
import { useApi } from '../api/client';

interface Row {
  EmployeeId: number;
  FullName: string;
  Department: string;
  JobTitle: string;
  EffectiveDate: string;
  BaseSalary: number;
  Bonus: number;
  StockGrantValue: number;
  TotalCompensation: number;
  Currency: string;
  PayGrade: string | null;
}

const fmt = (n: number, ccy: string) =>
  new Intl.NumberFormat(undefined, { style: 'currency', currency: ccy, maximumFractionDigits: 0 }).format(n);

export function CompensationReport() {
  const api = useApi();
  const [rows, setRows] = useState<Row[] | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    api.request<{ items: Row[] }>('/api/compensation')
      .then(r => setRows(r.items))
      .catch(e => setError(String(e)));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  return (
    <div className="card">
      <h2>Compensation Report</h2>
      {error && <p className="error">{error}</p>}
      {!rows && !error && <p className="spinner">Loading…</p>}
      {rows && (
        <table>
          <thead>
            <tr>
              <th>Employee</th>
              <th>Department</th>
              <th>Title</th>
              <th>Grade</th>
              <th>Effective</th>
              <th className="num">Base</th>
              <th className="num">Bonus</th>
              <th className="num">Stock</th>
              <th className="num">Total</th>
            </tr>
          </thead>
          <tbody>
            {rows.map(r => (
              <tr key={r.EmployeeId}>
                <td>{r.FullName}</td>
                <td>{r.Department}</td>
                <td>{r.JobTitle}</td>
                <td>{r.PayGrade ?? '—'}</td>
                <td>{new Date(r.EffectiveDate).toLocaleDateString()}</td>
                <td className="num">{fmt(r.BaseSalary, r.Currency)}</td>
                <td className="num">{fmt(r.Bonus, r.Currency)}</td>
                <td className="num">{fmt(r.StockGrantValue, r.Currency)}</td>
                <td className="num"><strong>{fmt(r.TotalCompensation, r.Currency)}</strong></td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </div>
  );
}
