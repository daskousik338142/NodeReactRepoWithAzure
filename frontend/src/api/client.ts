import { useAuth } from 'react-oidc-context';

const base = (import.meta.env.VITE_API_BASE_URL as string) || '';

export function useApi() {
  const auth = useAuth();

  async function request<T>(path: string, init: RequestInit = {}): Promise<T> {
    const token = auth.user?.access_token;
    const headers = new Headers(init.headers);
    headers.set('Accept', 'application/json');
    if (token) headers.set('Authorization', `Bearer ${token}`);
    const res = await fetch(`${base}${path}`, { ...init, headers });
    if (!res.ok) {
      const text = await res.text().catch(() => '');
      throw new Error(`API ${res.status}: ${text || res.statusText}`);
    }
    return res.json() as Promise<T>;
  }

  function fileUrl(path: string): string {
    return `${base}${path}`;
  }

  return { request, fileUrl, token: auth.user?.access_token };
}
