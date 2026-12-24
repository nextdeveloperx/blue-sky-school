import { describe, it, expect, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import StudentDashboardPage from "./StudentDashboardPage";

const rpc = vi.fn();
vi.mock("@/lib/supabase/client", () => ({ getSupabaseClient: () => ({ rpc }) }));

function renderPage() {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={client}>
      <StudentDashboardPage />
    </QueryClientProvider>,
  );
}

describe("StudentDashboardPage", () => {
  it("shows only the contact-the-office message when the login is not linked", async () => {
    rpc.mockResolvedValue({ data: null, error: null });
    renderPage();
    expect(await screen.findByText("Please contact the school office")).toBeInTheDocument();
    expect(screen.queryByText("Results")).not.toBeInTheDocument();
    expect(screen.queryByText("Outstanding Fees")).not.toBeInTheDocument();
  });

  it("shows the linked student's own record", async () => {
    rpc.mockResolvedValue({
      data: {
        full_name: "Test Student",
        admission_no: "ADM-1",
        class_name: "Class 1",
        section_name: "A",
        results: [],
        dues: [],
      },
      error: null,
    });
    renderPage();
    expect(await screen.findByText("Test Student")).toBeInTheDocument();
    expect(screen.getByText("No published results yet.")).toBeInTheDocument();
    expect(rpc).toHaveBeenCalledWith("get_my_student_record");
  });
});
