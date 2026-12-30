import { useEffect, useRef, useState, type ReactNode } from "react";
import { toast } from "sonner";
import { getSupabaseClient } from "@/lib/supabase/client";

// Public identifier (it is visible in every Google sign-in URL), not a secret.
// The same OAuth client is configured in Supabase's Google provider.
const GOOGLE_CLIENT_ID = "361767002219-j2vie0tvn4mv9m52idha97ruup1hk5kq.apps.googleusercontent.com";
const SCRIPT_SRC = "https://accounts.google.com/gsi/client";

interface GoogleIdentity {
  initialize: (options: {
    client_id: string;
    nonce: string;
    callback: (response: { credential: string }) => void;
  }) => void;
  renderButton: (parent: HTMLElement, options: Record<string, string | number>) => void;
}

declare global {
  interface Window {
    google?: { accounts: { id: GoogleIdentity } };
  }
}

function loadGoogleIdentity(): Promise<GoogleIdentity> {
  return new Promise((resolve, reject) => {
    if (window.google) return resolve(window.google.accounts.id);
    const script = document.createElement("script");
    script.src = SCRIPT_SRC;
    script.async = true;
    script.onload = () => (window.google ? resolve(window.google.accounts.id) : reject(new Error("unavailable")));
    script.onerror = () => {
      script.remove();
      reject(new Error("blocked"));
    };
    document.head.appendChild(script);
  });
}

/** Google gets the hash and Supabase gets the original, so a stolen token cannot be replayed. */
async function createNonce() {
  const raw = Array.from(crypto.getRandomValues(new Uint8Array(32)), (b) => b.toString(16).padStart(2, "0")).join("");
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(raw));
  const hashed = Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
  return { raw, hashed };
}

/**
 * Google's own button, shown on this site, so Google names this site (and not
 * the Supabase address) on its account screen. A successful sign-in raises
 * Supabase's SIGNED_IN event, which the login form already handles.
 *
 * `fallback` is shown if Google's script cannot load.
 */
export function GoogleSignInButton({ fallback }: { fallback: ReactNode }) {
  const container = useRef<HTMLDivElement>(null);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    let cancelled = false;
    (async () => {
      const [google, nonce] = await Promise.all([loadGoogleIdentity(), createNonce()]);
      if (cancelled || !container.current) return;
      google.initialize({
        client_id: GOOGLE_CLIENT_ID,
        nonce: nonce.hashed,
        callback: async ({ credential }) => {
          const { error } = await getSupabaseClient().auth.signInWithIdToken({
            provider: "google",
            token: credential,
            nonce: nonce.raw,
          });
          if (error) toast.error(error.message);
        },
      });
      google.renderButton(container.current, {
        type: "standard",
        theme: "outline",
        size: "large",
        text: "continue_with",
        width: Math.min(container.current.offsetWidth || 320, 400),
      });
    })().catch(() => {
      if (!cancelled) setFailed(true);
    });
    return () => {
      cancelled = true;
    };
  }, []);

  if (failed) return <>{fallback}</>;
  return <div ref={container} className="flex min-h-10 w-full justify-center" />;
}
