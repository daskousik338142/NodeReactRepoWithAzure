import { useEffect, useState } from 'react';
import { useApi } from '../api/client';

interface Item { name: string; sizeBytes: number; lastModified?: string }

async function openPdf(url: string, token?: string) {
  const res = await fetch(url, { headers: token ? { Authorization: `Bearer ${token}` } : {} });
  if (!res.ok) throw new Error(`Download failed: ${res.status}`);
  const blob = await res.blob();
  const obj = URL.createObjectURL(blob);
  window.open(obj, '_blank', 'noopener');
  setTimeout(() => URL.revokeObjectURL(obj), 60_000);
}

export function Instructions() {
  const api = useApi();
  const [items, setItems] = useState<Item[] | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    api.request<{ items: Item[] }>('/api/instructions')
      .then(r => setItems(r.items))
      .catch(e => setError(String(e)));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  return (
    <div className="card">
      <h2>Instructions</h2>
      {error && <p className="error">{error}</p>}
      {!items && !error && <p className="spinner">Loading…</p>}
      {items && items.length === 0 && <p className="muted">No instruction documents available.</p>}
      {items && items.length > 0 && (
        <ul className="pdf-list">
          {items.map(it => (
            <li key={it.name}>
              <a
                href="#"
                onClick={e => {
                  e.preventDefault();
                  openPdf(api.fileUrl(`/api/instructions/${encodeURIComponent(it.name)}`), api.token)
                    .catch(err => setError(String(err)));
                }}
              >
                {it.name}
              </a>
              <span className="muted">
                {(it.sizeBytes / 1024).toFixed(0)} KB
                {it.lastModified ? ` · ${new Date(it.lastModified).toLocaleDateString()}` : ''}
              </span>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
