import { describe, expect, it } from "vitest";
import { firstEmbedded } from "./embedded";

describe("firstEmbedded", () => {
  it("reads a one-to-one relation returned as an object", () => {
    expect(firstEmbedded({ id: "a" })).toEqual({ id: "a" });
  });

  it("reads a relation returned as a list", () => {
    expect(firstEmbedded([{ id: "a" }])).toEqual({ id: "a" });
  });

  it("returns null when there is no related row", () => {
    expect(firstEmbedded(null)).toBeNull();
    expect(firstEmbedded(undefined)).toBeNull();
    expect(firstEmbedded([])).toBeNull();
  });
});
