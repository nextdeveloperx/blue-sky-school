import { describe, it, expect, vi, beforeEach } from "vitest";
import { render, screen, within } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { MemoryRouter } from "react-router-dom";
import TeacherDashboard from "./TeacherDashboard";

let tables: Record<string, unknown> = {};

// Every filter returns the same awaitable, whatever order they are chained in.
function result(data: unknown) {
  const chain: Record<string, unknown> = {};
  for (const method of ["select", "eq", "is", "in"]) chain[method] = () => chain;
  chain.maybeSingle = () => Promise.resolve({ data, error: null });
  chain.then = (resolve: (v: unknown) => unknown) => resolve({ data, error: null });
  return chain;
}

vi.mock("@/lib/supabase/client", () => ({
  getSupabaseClient: () => ({
    rpc: () => Promise.resolve({ data: "staff-1", error: null }),
    from: (table: string) => result(tables[table]),
  }),
}));

function renderDashboard() {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={client}>
      <MemoryRouter>
        <TeacherDashboard />
      </MemoryRouter>
    </QueryClientProvider>,
  );
}

const class1 = { name: "Class 1", sort_order: 1 };
const class2 = { name: "Class 2", sort_order: 2 };

describe("TeacherDashboard", () => {
  beforeEach(() => {
    tables = {
      academic_years: { id: "year" },
      sections: [{ id: "one-a", name: "A", classes: class1 }],
      teacher_subject_assignments: [
        { section_id: "one-a", sections: { name: "A", classes: class1 }, subjects: { name: "Hindi" } },
        { section_id: "two-b", sections: { name: "B", classes: class2 }, subjects: { name: "Science" } },
      ],
      students: [{ current_section_id: "one-a" }, { current_section_id: "one-a" }, { current_section_id: "two-b" }],
    };
  });

  it("lists the teacher's classes with their role and student count", async () => {
    renderDashboard();
    const own = (await screen.findByText("Class 1 - A")).closest("tr")!;
    expect(within(own).getByText("Class teacher, Hindi")).toBeInTheDocument();
    expect(within(own).getByText("2")).toBeInTheDocument();
    const other = screen.getByText("Class 2 - B").closest("tr")!;
    expect(within(other).getByText("Science")).toBeInTheDocument();
    expect(screen.getByText("My students").nextSibling).toHaveTextContent("3");
    expect(screen.queryByText("Active staff")).not.toBeInTheDocument();
  });

  it("tells a teacher with no class what to do", async () => {
    tables.sections = [];
    tables.teacher_subject_assignments = [];
    renderDashboard();
    expect(await screen.findByText(/No classes yet/)).toBeInTheDocument();
  });
});
