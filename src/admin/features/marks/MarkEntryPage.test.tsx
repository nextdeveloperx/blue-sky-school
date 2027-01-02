import { describe, it, expect, vi, beforeEach } from "vitest";
import { render, screen, within, fireEvent } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import MarkEntryPage from "./MarkEntryPage";

let tables: Record<string, unknown> = {};

// Every filter returns the same awaitable, whatever order they are chained in.
function result(data: unknown) {
  const chain: Record<string, unknown> = {};
  for (const method of ["select", "eq", "is", "order"]) chain[method] = () => chain;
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

function renderPage() {
  Element.prototype.scrollIntoView = vi.fn();
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={client}>
      <MarkEntryPage />
    </QueryClientProvider>,
  );
}

const class1 = { name: "Class 1", sort_order: 1 };

describe("MarkEntryPage", () => {
  beforeEach(() => {
    tables = {
      academic_years: { id: "year" },
      exam_terms: [{ id: "term", name: "Half Yearly" }],
      sections: [{ id: "one-a", name: "A", classes: class1 }],
      subjects: [
        { id: "hin", name: "Hindi" },
        { id: "mat", name: "Maths" },
      ],
      teacher_subject_assignments: [
        { section_id: "two-b", subject_id: "sci", sections: { name: "B", classes: { name: "Class 2", sort_order: 2 } }, subjects: { name: "Science" } },
      ],
    };
  });

  it("offers a class teacher every subject of their class, plus assigned ones", async () => {
    renderPage();
    const trigger = await screen.findByRole("combobox", { name: "Section and subject" });
    await vi.waitFor(() => expect(trigger).toBeEnabled());
    fireEvent.keyDown(trigger, { key: "Enter" });
    const options = within(await screen.findByRole("listbox")).getAllByRole("option");
    expect(options.map((o) => o.textContent)).toEqual([
      "Class 1 - A · Hindi",
      "Class 1 - A · Maths",
      "Class 2 - B · Science",
    ]);
  });

  it("says why the lists are empty", async () => {
    tables.exam_terms = [];
    tables.sections = [];
    tables.teacher_subject_assignments = [];
    renderPage();
    expect(await screen.findByText(/adds an exam term/)).toBeInTheDocument();
    expect(await screen.findByText(/no class or subject yet/)).toBeInTheDocument();
    expect(screen.getByRole("combobox", { name: "Exam term" })).toBeDisabled();
  });
});
