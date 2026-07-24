import { NavLink } from 'react-router-dom';
import { useAuth } from 'react-oidc-context';

export function SideMenu() {
  const auth = useAuth();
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
        <div>{auth.user?.profile?.name || auth.user?.profile?.email || 'Signed in'}</div>
        <button onClick={() => auth.signoutRedirect()}>Sign out</button>
      </div>
    </aside>
  );
}
