import { createFileRoute, Link, useNavigate } from "@tanstack/react-router";
import { useEffect, useState } from "react";
import { ensureSupabaseClient } from "@/integrations/supabase/client";
import { useAuth } from "@/hooks/useAuth";
import { toast } from "sonner";
import { Logo } from "@/components/site/Logo";
import { PRIMARY_WORKSPACE_ID, setActiveWorkspaceId } from "@/integrations/supabase/workspace";
import type { Json } from "@/integrations/supabase/types";

export const Route = createFileRoute("/signup")({
  head: () => ({
    meta: [
      { title: "Create Account — Elite Stocks" },
      { name: "description", content: "Open an Elite Stocks account in seconds." },
    ],
  }),
  component: SignupPage,
});

function authErrorMessage(error: unknown) {
  return error instanceof Error ? error.message : "Authentication is unavailable.";
}

type RegistrationWorkspace = { workspaceId: string; workspaceName: string; workspaceSlug: string };

function isJsonObject(value: Json | null): value is { [key: string]: Json | undefined } {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function SignupPage() {
  const { user, loading, configurationError } = useAuth();
  const navigate = useNavigate();
  const [name, setName] = useState("");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [confirmationEmail, setConfirmationEmail] = useState<string | null>(null);
  const [inviteToken, setInviteToken] = useState<string | null>(null);
  const [workspace, setWorkspace] = useState<RegistrationWorkspace | null>(null);
  const [inviteLoading, setInviteLoading] = useState(true);
  const [inviteError, setInviteError] = useState<string | null>(null);

  useEffect(() => {
    const token = new URLSearchParams(window.location.search).get("invite")?.trim() ?? "";
    if (!token) {
      setInviteLoading(false);
      return;
    }
    setInviteToken(token);
    let cancelled = false;
    void (async () => {
      try {
        const client = await ensureSupabaseClient();
        const { data, error } = await client.rpc("resolve_workspace_registration_link", {
          p_token: token,
        });
        if (
          error ||
          !isJsonObject(data) ||
          typeof data.workspaceId !== "string" ||
          typeof data.workspaceName !== "string" ||
          typeof data.workspaceSlug !== "string"
        )
          throw new Error("This workspace registration link is invalid or expired.");
        if (!cancelled) {
          setWorkspace({
            workspaceId: data.workspaceId,
            workspaceName: data.workspaceName,
            workspaceSlug: data.workspaceSlug,
          });
        }
      } catch (error) {
        if (!cancelled) setInviteError(authErrorMessage(error));
      } finally {
        if (!cancelled) setInviteLoading(false);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, []);

  useEffect(() => {
    if (user) void navigate({ to: "/wallet" });
  }, [user, navigate]);

  const handleSubmit = async (event: React.FormEvent) => {
    event.preventDefault();
    if (loading || configurationError || inviteLoading || inviteError) return;
    if (password.length < 8) return toast.error("Password must be at least 8 characters");

    setBusy(true);
    setConfirmationEmail(null);
    try {
      const client = await ensureSupabaseClient();
      let registrationClaim: string | undefined;
      if (inviteToken) {
        const { data: claim, error: claimError } = await client.rpc(
          "claim_workspace_registration",
          {
            p_token: inviteToken,
          },
        );
        if (
          claimError ||
          !isJsonObject(claim) ||
          typeof claim.claimToken !== "string" ||
          claim.workspaceId !== workspace?.workspaceId
        ) {
          throw new Error(
            claimError?.message ?? "The workspace registration link changed or expired.",
          );
        }
        registrationClaim = claim.claimToken;
      }
      const emailRedirect = new URL("/login", window.location.origin);
      if (workspace) emailRedirect.searchParams.set("workspace", workspace.workspaceId);
      const { data, error } = await client.auth.signUp({
        email: email.trim(),
        password,
        options: {
          emailRedirectTo: emailRedirect.toString(),
          data: {
            display_name: name.trim(),
            ...(registrationClaim ? { registration_claim: registrationClaim } : {}),
          },
        },
      });
      if (error) return toast.error(error.message);

      if (inviteToken && workspace) setActiveWorkspaceId(workspace.workspaceId);
      else setActiveWorkspaceId(PRIMARY_WORKSPACE_ID);
      if (data.session) {
        toast.success("Welcome to Elite Stocks! Your account has been created.");
        await navigate({ to: "/wallet" });
        return;
      }

      setConfirmationEmail(email.trim());
      toast.success("Account created. Check your email for the next step.");
    } catch (error) {
      toast.error(authErrorMessage(error));
    } finally {
      setBusy(false);
    }
  };

  const submitDisabled =
    busy || loading || inviteLoading || Boolean(configurationError) || Boolean(inviteError);

  return (
    <div className="flex min-h-screen items-center justify-center bg-background px-4">
      <div className="w-full max-w-sm panel p-8">
        <div className="flex justify-center">
          <Logo />
        </div>
        <h1 className="mt-4 text-center font-display text-2xl font-bold">Create your account</h1>
        {workspace && (
          <p className="mt-3 rounded-md border border-gold/30 bg-gold/5 px-3 py-2 text-center text-sm">
            Registering with{" "}
            <span className="font-semibold text-gold">{workspace.workspaceName}</span>
          </p>
        )}
        {inviteLoading && (
          <p className="mt-4 text-center text-xs text-muted-foreground">
            Checking workspace invitation…
          </p>
        )}
        {inviteError && (
          <p role="alert" className="mt-4 text-center text-sm text-bear">
            {inviteError}
          </p>
        )}
        {configurationError && (
          <p
            role="status"
            className="mt-4 rounded-md border border-border bg-muted/30 px-3 py-2 text-center text-xs text-muted-foreground"
          >
            {configurationError} Public browsing remains available.{" "}
            <Link to="/" className="text-gold hover:underline">
              Return home
            </Link>
          </p>
        )}
        {confirmationEmail && (
          <p
            role="status"
            className="mt-4 rounded-md border border-border bg-muted/30 px-3 py-2 text-center text-xs text-muted-foreground"
          >
            Your account was created for {confirmationEmail}. Check your inbox for any required
            confirmation before signing in.
          </p>
        )}
        <form onSubmit={handleSubmit} className="mt-6 space-y-4">
          <div>
            <label className="text-[11px] uppercase tracking-wider text-muted-foreground">
              Full name
            </label>
            <input
              required
              value={name}
              onChange={(event) => setName(event.target.value)}
              className="mt-1 w-full rounded-md border border-border bg-background px-3 py-2.5 text-sm outline-none focus:border-gold"
            />
          </div>
          <div>
            <label className="text-[11px] uppercase tracking-wider text-muted-foreground">
              Email
            </label>
            <input
              type="email"
              required
              value={email}
              onChange={(event) => setEmail(event.target.value)}
              className="mt-1 w-full rounded-md border border-border bg-background px-3 py-2.5 text-sm outline-none focus:border-gold"
            />
          </div>
          <div>
            <label className="text-[11px] uppercase tracking-wider text-muted-foreground">
              Password
            </label>
            <input
              type="password"
              required
              minLength={8}
              value={password}
              onChange={(event) => setPassword(event.target.value)}
              className="mt-1 w-full rounded-md border border-border bg-background px-3 py-2.5 text-sm outline-none focus:border-gold"
            />
            <p className="mt-1 text-[10px] text-muted-foreground">Minimum 8 characters</p>
          </div>
          <button
            disabled={submitDisabled}
            type="submit"
            className="w-full rounded-md bg-gold py-2.5 text-sm font-bold text-primary-foreground hover:brightness-110 disabled:opacity-60"
          >
            {busy
              ? "Creating account…"
              : loading || inviteLoading
                ? "Checking registration…"
                : "Create Account"}
          </button>
        </form>
        <p className="mt-6 text-center text-xs text-muted-foreground">
          Already have an account?{" "}
          <Link to="/login" className="text-gold hover:underline">
            Sign in
          </Link>
        </p>
      </div>
    </div>
  );
}
