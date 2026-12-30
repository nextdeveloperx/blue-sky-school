import { describe, it, expect, vi, afterEach } from "vitest";
import { render, screen, waitFor } from "@testing-library/react";
import { GoogleSignInButton } from "./GoogleSignInButton";

const signInWithIdToken = vi.fn().mockResolvedValue({ error: null });
vi.mock("@/lib/supabase/client", () => ({
  getSupabaseClient: () => ({ auth: { signInWithIdToken } }),
}));

describe("GoogleSignInButton", () => {
  afterEach(() => {
    delete window.google;
    vi.restoreAllMocks();
  });

  it("gives Google the hashed nonce and Supabase the original", async () => {
    const initialize = vi.fn();
    const renderButton = vi.fn();
    window.google = { accounts: { id: { initialize, renderButton } } };

    render(<GoogleSignInButton fallback={<button>Fallback</button>} />);
    await waitFor(() => expect(renderButton).toHaveBeenCalled());

    const options = initialize.mock.calls[0][0];
    await options.callback({ credential: "id-token" });

    const sent = signInWithIdToken.mock.calls[0][0];
    expect(sent).toMatchObject({ provider: "google", token: "id-token" });
    const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(sent.nonce));
    const hex = Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
    expect(options.nonce).toBe(hex);
  });

  it("shows the fallback when Google's script cannot load", async () => {
    vi.spyOn(document.head, "appendChild").mockImplementation((node) => {
      queueMicrotask(() => (node as HTMLScriptElement).onerror?.(new Event("error")));
      return node;
    });

    render(<GoogleSignInButton fallback={<button>Fallback</button>} />);
    expect(await screen.findByRole("button", { name: "Fallback" })).toBeInTheDocument();
  });
});
