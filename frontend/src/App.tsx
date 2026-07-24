import { Navigate, Route, Routes } from 'react-router-dom';
import { useAuth } from 'react-oidc-context';
import { SideMenu } from './components/SideMenu';
import { CompensationReport } from './pages/CompensationReport';
import { Instructions } from './pages/Instructions';

const AUTH_DISABLED = import.meta.env.VITE_DISABLE_AUTH === 'true';

export default function App() {
  const auth = useAuth();

  if (!AUTH_DISABLED) {
    if (auth.isLoading) return <div className="spinner">Signing you in…</div>;
    if (auth.error) return <div className="error">Auth error: {auth.error.message}</div>;
    if (!auth.isAuthenticated) {
      void auth.signinRedirect();
      return <div className="spinner">Redirecting to sign-in…</div>;
    }
  }

  return (
    <div className="app">
      <SideMenu />
      <main className="content">
        <Routes>
          <Route path="/" element={<Navigate to="/compensation" replace />} />
          <Route path="/compensation" element={<CompensationReport />} />
          <Route path="/instructions" element={<Instructions />} />
          <Route path="*" element={<Navigate to="/compensation" replace />} />
        </Routes>
      </main>
    </div>
  );
}
