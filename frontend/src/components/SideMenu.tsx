import { NavLink } from 'react-router-dom';
import { useAuth } from 'react-oidc-context';

const AUTH_DISABLED = import.meta.env.VITE_DISABLE_AUTH === 'true';

export function SideMenu() {
  const auth = useAuth();
  const name = AUTH_DISABLED
    ? 'Local dev user'
    : (auth.user?.profile?.name || auth.user?.profile?.email || 'Signed in');
  return (
    <aside className="sidebar">
      <h1>Reports</h1>
      <nav>
        <NavLink to="/compensation" className={({ isActive }) => (isActive ? 'active' : '')}>
          Compensation Report
        </NavLink>
        <NavLink to="/instructions" className={({ isActive }) => (isActive ? 'active' : '')}>
          Instructions
        </NavLink>
      </nav>
      <div className="user">
        <div>{name}</div>
        {!AUTH_DISABLED && <button onClick={() => auth.signoutRedirect()}>Sign out</button>}
      </div>
    </aside>
  );
}
