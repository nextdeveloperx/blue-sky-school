import { describe, it, expect, vi } from "vitest";
import { render, screen, fireEvent, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import DobCell from "./DobCell";

const rpc = vi.fn().mockResolvedValue({ error: null });
vi.mock("@/lib/supabase/client", () => ({ getSupabaseClient: () => ({ rpc }) }));

function renderCell(dob: string | null) {
  return render(
    <QueryClientProvider client={new QueryClient()}>
      <DobCell studentId="s1" name="Asha" dob={dob} />
    </QueryClientProvider>,
  );
}

describe("DobCell", () => {
  it("shows the date day first and saves a correction", async () => {
    renderCell("2016-03-04");
    expect(screen.getByText("04-03-2016")).toBeInTheDocument();

    fireEvent.click(screen.getByRole("button", { name: "Edit date of birth of Asha" }));
    fireEvent.change(screen.getByLabelText("Date of birth"), { target: { value: "2016-04-05" } });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));

    await waitFor(() =>
      expect(rpc).toHaveBeenCalledWith("set_student_dob", { p_student_id: "s1", p_dob: "2016-04-05" }),
    );
    await waitFor(() => expect(screen.queryByRole("dialog")).not.toBeInTheDocument());
  });

  it("says when there is no date yet", () => {
    renderCell(null);
    expect(screen.getByText("Not set")).toBeInTheDocument();
  });
});
