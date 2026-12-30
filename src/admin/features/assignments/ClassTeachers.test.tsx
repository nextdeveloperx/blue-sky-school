import { describe, it, expect, vi, beforeAll, beforeEach } from "vitest";
import { render, screen, fireEvent, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import ClassTeachers from "./ClassTeachers";

const section = (id: string, name: string, teacher: string | null) => ({
  id,
  name,
  class_teacher_staff_id: teacher,
  classes: { name: "Class 1", sort_order: 1 },
});
const staffMember = (id: string, full_name: string, roles: string[]) => ({
  id,
  profiles: {
    email: `${id}@example.test`,
    full_name,
    is_active: true,
    user_roles: roles.map((role) => ({ role })),
  },
});

const sections = [section("s-b", "B", "former"), section("s-a", "A", null)];
const staff = [
  staffMember("krishna", "Krishna", ["teacher"]),
  staffMember("office", "Office Person", ["accountant"]),
  staffMember("former", "Former Teacher", []),
];

const update = vi.fn();
const from = (table: string) => ({
  select: () =>
    table === "sections"
      ? { eq: () => Promise.resolve({ data: [...sections], error: null }) }
      : Promise.resolve({ data: staff, error: null }),
  update,
});
vi.mock("@/lib/supabase/client", () => ({ getSupabaseClient: () => ({ from }) }));

function renderCard() {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={client}>
      <ClassTeachers academicYearId="year" />
    </QueryClientProvider>,
  );
}

describe("ClassTeachers", () => {
  beforeAll(() => {
    // jsdom lacks what the select menu calls when it opens.
    window.HTMLElement.prototype.scrollIntoView = vi.fn();
    window.HTMLElement.prototype.hasPointerCapture = vi.fn(() => false);
  });

  beforeEach(() => {
    update.mockReset();
    update.mockReturnValue({ eq: () => ({ select: () => Promise.resolve({ data: [{}], error: null }) }) });
  });

  it("offers only teachers and saves the chosen one", async () => {
    renderCard();
    const select = await screen.findByRole("combobox", { name: "Class teacher of Class 1 - A" });
    fireEvent.keyDown(select, { key: "Enter" });
    const option = await screen.findByRole("option", { name: "Krishna (krishna@example.test)" });
    expect(screen.queryByRole("option", { name: /Office Person/ })).not.toBeInTheDocument();
    fireEvent.keyDown(option, { key: "Enter" });
    await waitFor(() => expect(update).toHaveBeenCalledWith({ class_teacher_staff_id: "krishna" }));
  });

  it("flags a class teacher who has lost the teacher role", async () => {
    renderCard();
    await waitFor(() =>
      expect(
        screen.getByRole("combobox", { name: "Class teacher of Class 1 - B" }),
      ).toHaveTextContent("no longer a teacher"),
    );
  });
});
