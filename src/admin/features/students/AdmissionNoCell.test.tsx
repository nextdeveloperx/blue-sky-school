import { describe, it, expect, vi, beforeEach } from "vitest";
import { render, screen, fireEvent, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import AdmissionNoCell from "./AdmissionNoCell";

const update = vi.fn();
let answer: { data: unknown; error: unknown } = { data: [{ id: "s1" }], error: null };
vi.mock("@/lib/supabase/client", () => ({
  getSupabaseClient: () => ({
    from: () => ({
      update: (values: unknown) => {
        update(values);
        return { eq: () => ({ select: () => Promise.resolve(answer) }) };
      },
    }),
  }),
}));

const toastError = vi.fn();
vi.mock("sonner", () => ({ toast: { error: (m: string) => toastError(m), success: vi.fn() } }));

function renderCell(canEdit: boolean) {
  return render(
    <QueryClientProvider client={new QueryClient()}>
      <AdmissionNoCell studentId="s1" name="Asha" admissionNo="ADM2027-0001" canEdit={canEdit} />
    </QueryClientProvider>,
  );
}

function changeTo(value: string) {
  fireEvent.click(screen.getByRole("button", { name: "Edit admission number of Asha" }));
  fireEvent.change(screen.getByLabelText("Admission number"), { target: { value } });
  fireEvent.click(screen.getByRole("button", { name: "Save" }));
}

describe("AdmissionNoCell", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    answer = { data: [{ id: "s1" }], error: null };
  });

  it("shows no edit button to anyone but the principal", () => {
    renderCell(false);
    expect(screen.getByText("ADM2027-0001")).toBeInTheDocument();
    expect(screen.queryByRole("button")).not.toBeInTheDocument();
  });

  it("saves a trimmed number", async () => {
    renderCell(true);
    changeTo("  1234 ");
    await waitFor(() => expect(update).toHaveBeenCalledWith({ admission_no: "1234" }));
    await waitFor(() => expect(screen.queryByRole("dialog")).not.toBeInTheDocument());
  });

  it("explains a number that is already used", async () => {
    answer = { data: null, error: { code: "23505", message: "duplicate key" } };
    renderCell(true);
    changeTo("ADM2027-0002");
    await waitFor(() =>
      expect(toastError).toHaveBeenCalledWith("Another student already has admission number ADM2027-0002"),
    );
    expect(screen.getByRole("dialog")).toBeInTheDocument();
  });
});
