import { describe, it, expect } from "vitest";
import { resolveRoleRedirect } from "./resolveRoleRedirect";

describe("resolveRoleRedirect", () => {
  it("sends each role to its dashboard", () => {
    expect(resolveRoleRedirect(["student"])).toBe("/student");
    expect(resolveRoleRedirect(["parent"])).toBe("/portal");
    expect(resolveRoleRedirect(["teacher"])).toBe("/admin");
    expect(resolveRoleRedirect([])).toBeNull();
  });

  it("treats student as the lowest priority", () => {
    expect(resolveRoleRedirect(["student", "parent"])).toBe("/portal");
    expect(resolveRoleRedirect(["student", "principal"])).toBe("/admin");
  });
});
