import { Routes, Route } from "react-router-dom";
import { RequireRole } from "@/lib/auth/RequireRole";
import PortalShell from "@/portal/layout/PortalShell";
import StudentDashboardPage from "./features/StudentDashboardPage";

const StudentApp = () => (
  <Routes>
    <Route
      path="/*"
      element={
        <RequireRole roles={["student"]} loginPath="/login">
          <PortalShell title="Blue Sky Student Dashboard" homePath="/student">
            <StudentDashboardPage />
          </PortalShell>
        </RequireRole>
      }
    />
  </Routes>
);

export default StudentApp;
