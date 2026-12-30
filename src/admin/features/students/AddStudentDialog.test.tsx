import { describe, it, expect, vi, beforeAll, beforeEach } from "vitest";
import { render, screen, fireEvent, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import AddStudentDialog from "./AddStudentDialog";

const rpc = vi.fn();
const sections = [
  { id: "own", name: "A", classes: { name: "Class 1" } },
  { id: "other", name: "B", classes: { name: "Class 2" } },
];
const from = () => ({ select: () => ({ eq: () => Promise.resolve({ data: sections, error: null }) }) });
vi.mock("@/lib/supabase/client", () => ({ getSupabaseClient: () => ({ rpc, from }) }));

function allow(ids: string[]) {
  rpc.mockImplementation((name: string) =>
    Promise.resolve({ data: name === "admit_student" ? "ADM2026-0001" : ids, error: null }),
  );
}

function renderDialog(isOffice: boolean) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={client}>
      <AddStudentDialog academicYearId="year" isOffice={isOffice} />
    </QueryClientProvider>,
  );
}

async function openForm() {
  fireEvent.click(await screen.findByRole("button", { name: "Add student" }));
}

async function pick(label: string, option: string) {
  fireEvent.keyDown(screen.getByRole("combobox", { name: label }), { key: "Enter" });
  fireEvent.keyDown(await screen.findByRole("option", { name: option }), { key: "Enter" });
}

describe("AddStudentDialog", () => {
  beforeAll(() => {
    // jsdom lacks what the select menu calls when it opens.
    window.HTMLElement.prototype.scrollIntoView = vi.fn();
    window.HTMLElement.prototype.hasPointerCapture = vi.fn(() => false);
  });

  beforeEach(() => rpc.mockReset());

  it("tells a teacher with no class why there is no button", async () => {
    allow([]);
    renderDialog(false);
    expect(await screen.findByText(/once the office assigns you a class/)).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Add student" })).not.toBeInTheDocument();
  });

  it("offers a teacher only their own sections", async () => {
    allow(["own"]);
    renderDialog(false);
    await openForm();
    fireEvent.keyDown(screen.getByRole("combobox", { name: "Section" }), { key: "Enter" });
    expect(await screen.findByRole("option", { name: "Class 1 - A" })).toBeInTheDocument();
    expect(screen.queryByRole("option", { name: "Class 2 - B" })).not.toBeInTheDocument();
  });

  it("admits with the chosen gender", async () => {
    allow(["own"]);
    renderDialog(false);
    await openForm();
    fireEvent.change(screen.getByLabelText("Full name"), { target: { value: "Test Student" } });
    await pick("Gender", "Female");
    await pick("Section", "Class 1 - A");
    fireEvent.click(screen.getByRole("button", { name: "Admit student" }));
    await waitFor(() =>
      expect(rpc).toHaveBeenCalledWith(
        "admit_student",
        expect.objectContaining({ p_section_id: "own", p_full_name: "Test Student", p_gender: "Female" }),
      ),
    );
  });

  it("does not drop a guardian phone entered without a name", async () => {
    allow(["own", "other"]);
    renderDialog(true);
    await openForm();
    fireEvent.change(screen.getByLabelText("Full name"), { target: { value: "Test Student" } });
    await pick("Section", "Class 1 - A");
    fireEvent.change(screen.getByLabelText("Guardian phone"), { target: { value: "9000000000" } });
    fireEvent.click(screen.getByRole("button", { name: "Admit student" }));
    expect(await screen.findByText(/Enter a guardian name/)).toBeInTheDocument();
    expect(rpc).not.toHaveBeenCalledWith("admit_student", expect.anything());
  });
});
