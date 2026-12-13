import { useServerFn } from "@tanstack/react-start";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useState } from "react";
import { toast } from "sonner";
import {
  addWorkspaceCustomerByEmail,
  appointWorkspaceAdminByEmail,
  createWorkspace,
  getWorkspaceRegistrationLink,
  listPlatformWorkspaces,
  listWorkspaceCustomers,
  removeWorkspaceCustomer,
  rotateWorkspaceRegistrationLink,
  revokeWorkspaceAdminByEmail,
  type WorkspaceSummary,
} from "@/lib/admin.functions";
import { tenantQueryKey } from "@/integrations/supabase/workspace";
import { useAuth } from "@/hooks/useAuth";

function registrationUrl(token: string) {
  return `${window.location.origin}/signup?invite=${encodeURIComponent(token)}`;
}

export function WorkspaceAdministration() {
  const client = useQueryClient();
  const { user } = useAuth();
  const fetchWorkspaces = useServerFn(listPlatformWorkspaces);
  const create = useServerFn(createWorkspace);
  const [slug, setSlug] = useState("");
  const [name, setName] = useState("");
  const workspaces = useQuery({
    queryKey: ["platform-workspaces", user?.id],
    queryFn: () => fetchWorkspaces(),
    staleTime: 0,
    refetchOnMount: "always",
  });
  const createMutation = useMutation({
    mutationFn: () => create({ data: { slug: slug.trim().toLowerCase(), name: name.trim() } }),
    onSuccess: async () => {
      setSlug("");
      setName("");
      toast.success("Workspace created with its own settings and registration link.");
      await client.invalidateQueries({ queryKey: ["platform-workspaces", user?.id] });
      await client.invalidateQueries({ queryKey: ["my-workspaces", user?.id] });
    },
  });

  return (
    <section className="mt-8 space-y-6">
      <div className="panel p-6">
        <h2 className="font-semibold">Create workspace</h2>
        <p className="mt-1 text-sm text-muted-foreground">
          New workspaces start with independent settings and no copied customers or balances.
        </p>
        <div className="mt-4 grid gap-3 sm:grid-cols-[1fr_1fr_auto]">
          <input
            value={name}
            onChange={(event) => setName(event.target.value)}
            placeholder="Workspace name"
            aria-label="Workspace name"
            className="rounded-md border border-border bg-background px-3 py-2 text-sm"
          />
          <input
            value={slug}
            onChange={(event) => setSlug(event.target.value)}
            placeholder="workspace-slug"
            aria-label="Workspace slug"
            className="rounded-md border border-border bg-background px-3 py-2 text-sm"
          />
          <button
            type="button"
            disabled={createMutation.isPending || !name.trim() || !slug.trim()}
            onClick={() => createMutation.mutate()}
            className="rounded-md bg-gold px-4 py-2 text-sm font-semibold text-primary-foreground disabled:opacity-50"
          >
            {createMutation.isPending ? "Creating…" : "Create"}
          </button>
        </div>
        {createMutation.error && (
          <p role="alert" className="mt-3 text-sm text-bear">
            {createMutation.error.message}
          </p>
        )}
      </div>

      <div className="panel overflow-hidden">
        <div className="border-b border-border p-6">
          <h2 className="font-semibold">Platform workspaces</h2>
          <p className="mt-1 text-sm text-muted-foreground">
            WS-000 is permanent. Its identity and active state are protected by the database.
          </p>
        </div>
        {workspaces.isLoading ? (
          <p className="p-6 text-sm text-muted-foreground">Loading workspaces…</p>
        ) : workspaces.error ? (
          <p role="alert" className="p-6 text-sm text-bear">
            {workspaces.error.message}
          </p>
        ) : (
          <div className="divide-y divide-border">
            {(workspaces.data?.workspaces ?? []).map((workspace) => (
              <PlatformWorkspaceRow
                key={workspace.workspace_id}
                workspace={workspace}
                onChanged={() =>
                  client.invalidateQueries({ queryKey: ["platform-workspaces", user?.id] })
                }
              />
            ))}
          </div>
        )}
      </div>
    </section>
  );
}

function PlatformWorkspaceRow({
  workspace,
  onChanged,
}: {
  workspace: WorkspaceSummary;
  onChanged: () => void;
}) {
  const client = useQueryClient();
  const { user } = useAuth();
  const fetchLink = useServerFn(getWorkspaceRegistrationLink);
  const rotateLink = useServerFn(rotateWorkspaceRegistrationLink);
  const fetchRoster = useServerFn(listWorkspaceCustomers);
  const appoint = useServerFn(appointWorkspaceAdminByEmail);
  const revoke = useServerFn(revokeWorkspaceAdminByEmail);
  const [email, setEmail] = useState("");
  const link = useQuery({
    queryKey: ["workspace-registration-link", user?.id, workspace.workspace_id],
    queryFn: () => fetchLink({ data: { workspaceId: workspace.workspace_id } }),
  });
  const rotateMutation = useMutation({
    mutationFn: () => rotateLink({ data: { workspaceId: workspace.workspace_id } }),
    onSuccess: async () => {
      toast.success("Registration link rotated. The previous link is revoked.");
      await link.refetch();
    },
  });
  const roster = useQuery({
    queryKey: ["workspace-roster", user?.id, workspace.workspace_id],
    queryFn: () => fetchRoster({ data: { workspaceId: workspace.workspace_id } }),
  });
  const appointMutation = useMutation({
    mutationFn: () => appoint({ data: { workspaceId: workspace.workspace_id, email } }),
    onSuccess: async () => {
      setEmail("");
      toast.success("Workspace administrator appointed.");
      await roster.refetch();
      onChanged();
    },
  });
  const revokeMutation = useMutation({
    mutationFn: (adminEmail: string) =>
      revoke({ data: { workspaceId: workspace.workspace_id, email: adminEmail } }),
    onSuccess: async () => {
      toast.success("Workspace administrator access revoked.");
      await roster.refetch();
      onChanged();
    },
  });
  const invite = link.data?.token ? registrationUrl(link.data.token) : "";

  return (
    <article className="p-5 sm:p-6">
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div>
          <h3 className="font-semibold">
            {workspace.name}{" "}
            {workspace.slug === "elitestocks-primary" && (
              <span className="ml-2 rounded bg-gold/15 px-2 py-0.5 text-[10px] uppercase text-gold">
                WS-000 · permanent
              </span>
            )}
          </h3>
          <p className="mt-1 font-mono text-xs text-muted-foreground">
            {workspace.slug} · {workspace.workspace_id}
          </p>
          <p className="mt-1 text-xs text-muted-foreground">
            {workspace.customer_count} customers · {workspace.admin_count} administrators ·{" "}
            {workspace.is_active ? "active" : "inactive"}
          </p>
        </div>
      </div>
      <div className="mt-4">
        <label className="text-xs font-medium">Registration link</label>
        {link.isLoading ? (
          <p className="mt-1 text-xs text-muted-foreground">Loading link…</p>
        ) : link.error ? (
          <p className="mt-1 text-xs text-bear">{link.error.message}</p>
        ) : invite ? (
          <div className="mt-1 flex gap-2">
            <input
              readOnly
              value={invite}
              aria-label={`Registration link for ${workspace.name}`}
              className="min-w-0 flex-1 rounded-md border border-border bg-background px-2 py-2 font-mono text-xs"
            />
            <button
              type="button"
              onClick={() =>
                void navigator.clipboard.writeText(invite).then(
                  () => toast.success("Registration link copied."),
                  () => toast.error("Select and copy the link manually."),
                )
              }
              className="rounded-md border border-border px-3 text-xs font-semibold"
            >
              Copy
            </button>
            <button
              type="button"
              disabled={rotateMutation.isPending}
              onClick={() => rotateMutation.mutate()}
              className="rounded-md border border-border px-3 text-xs font-semibold disabled:opacity-50"
            >
              {rotateMutation.isPending ? "Rotating…" : "Rotate"}
            </button>
          </div>
        ) : (
          <p className="mt-1 text-xs text-muted-foreground">No active link.</p>
        )}
        {rotateMutation.error && (
          <p role="alert" className="mt-1 text-xs text-bear">
            {rotateMutation.error.message}
          </p>
        )}
      </div>
      <div className="mt-5">
        <h4 className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">
          Workspace administrators
        </h4>
        {roster.isLoading ? (
          <p className="mt-2 text-xs text-muted-foreground">Loading administrators…</p>
        ) : (
          <div className="mt-2 space-y-2">
            {(roster.data?.customers ?? [])
              .filter((member) => member.role === "workspace_admin")
              .map((member) => (
                <div
                  key={member.user_id}
                  className="flex flex-wrap items-center justify-between gap-2 rounded-md border border-border px-3 py-2 text-sm"
                >
                  <span>{member.email || member.display_name || member.user_id}</span>
                  <button
                    type="button"
                    disabled={
                      workspace.slug === "elitestocks-primary" ||
                      !member.email ||
                      revokeMutation.isPending
                    }
                    title={
                      workspace.slug === "elitestocks-primary"
                        ? "WS-000 administrator access cannot be revoked here"
                        : "Revoke workspace administrator"
                    }
                    onClick={() => {
                      if (member.email) revokeMutation.mutate(member.email);
                    }}
                    className="rounded border border-bear/40 px-2 py-1 text-xs text-bear disabled:opacity-40"
                  >
                    Revoke
                  </button>
                </div>
              ))}
          </div>
        )}
        <form
          onSubmit={(event) => {
            event.preventDefault();
            appointMutation.mutate();
          }}
          className="mt-3 flex gap-2"
        >
          <input
            type="email"
            required
            value={email}
            onChange={(event) => setEmail(event.target.value)}
            placeholder="Existing account email"
            aria-label="Existing account email"
            className="min-w-0 flex-1 rounded-md border border-border bg-background px-3 py-2 text-sm"
          />
          <button
            type="submit"
            disabled={appointMutation.isPending}
            className="rounded-md border border-border px-3 py-2 text-xs font-semibold disabled:opacity-50"
          >
            {appointMutation.isPending ? "Saving…" : "Appoint"}
          </button>
        </form>
        {appointMutation.error && (
          <p role="alert" className="mt-2 text-xs text-bear">
            {appointMutation.error.message}
          </p>
        )}
        {revokeMutation.error && (
          <p role="alert" className="mt-2 text-xs text-bear">
            {revokeMutation.error.message}
          </p>
        )}
      </div>
    </article>
  );
}

export function WorkspaceCustomerAdministration() {
  const { user } = useAuth();
  const client = useQueryClient();
  const getLink = useServerFn(getWorkspaceRegistrationLink);
  const rotateLink = useServerFn(rotateWorkspaceRegistrationLink);
  const getCustomers = useServerFn(listWorkspaceCustomers);
  const add = useServerFn(addWorkspaceCustomerByEmail);
  const remove = useServerFn(removeWorkspaceCustomer);
  const [email, setEmail] = useState("");
  const link = useQuery({
    queryKey: tenantQueryKey("workspace-registration-link", user?.id),
    queryFn: () => getLink({ data: {} }),
    enabled: Boolean(user),
  });
  const customers = useQuery({
    queryKey: tenantQueryKey("workspace-customers", user?.id),
    queryFn: () => getCustomers({ data: {} }),
    enabled: Boolean(user),
    staleTime: 0,
  });
  const rotateMutation = useMutation({
    mutationFn: () => rotateLink({ data: {} }),
    onSuccess: async () => {
      toast.success("Registration link rotated. The previous link is revoked.");
      await link.refetch();
    },
  });
  const addMutation = useMutation({
    mutationFn: () => add({ data: { email } }),
    onSuccess: async () => {
      setEmail("");
      toast.success("Customer added to this workspace.");
      await client.invalidateQueries({ queryKey: ["workspace-customers"] });
    },
  });
  const removeMutation = useMutation({
    mutationFn: (userId: string) => remove({ data: { userId } }),
    onSuccess: async () => {
      toast.success("Customer removed from this workspace. Financial history was retained.");
      await client.invalidateQueries({ queryKey: ["workspace-customers"] });
    },
  });
  const invite = link.data?.token ? registrationUrl(link.data.token) : "";
  return (
    <section className="mt-8 space-y-6">
      <div className="panel p-6">
        <h2 className="font-semibold">Workspace registration link</h2>
        <p className="mt-1 text-sm text-muted-foreground">
          New signups through this link join your workspace. The database validates and consumes a
          short-lived claim during account creation.
        </p>
        {link.isLoading ? (
          <p className="mt-3 text-sm text-muted-foreground">Loading link…</p>
        ) : link.error ? (
          <p role="alert" className="mt-3 text-sm text-bear">
            {link.error.message}
          </p>
        ) : (
          invite && (
            <div className="mt-3 flex gap-2">
              <input
                readOnly
                value={invite}
                aria-label="Workspace registration link"
                className="min-w-0 flex-1 rounded-md border border-border bg-background px-3 py-2 font-mono text-xs"
              />
              <button
                type="button"
                onClick={() =>
                  void navigator.clipboard.writeText(invite).then(
                    () => toast.success("Registration link copied."),
                    () => toast.error("Select and copy the link manually."),
                  )
                }
                className="rounded-md border border-border px-3 text-xs font-semibold"
              >
                Copy
              </button>
              <button
                type="button"
                disabled={rotateMutation.isPending}
                onClick={() => rotateMutation.mutate()}
                className="rounded-md border border-border px-3 text-xs font-semibold disabled:opacity-50"
              >
                {rotateMutation.isPending ? "Rotating…" : "Rotate"}
              </button>
            </div>
          )
        )}
        {rotateMutation.error && (
          <p role="alert" className="mt-2 text-sm text-bear">
            {rotateMutation.error.message}
          </p>
        )}
      </div>
      <div className="panel p-6">
        <h2 className="font-semibold">Customers</h2>
        <p className="mt-1 text-sm text-muted-foreground">
          Enroll an existing Elite Stocks account by email or remove workspace access. Removing
          access does not delete the Auth account or financial records.
        </p>
        <form
          onSubmit={(event) => {
            event.preventDefault();
            addMutation.mutate();
          }}
          className="mt-4 flex gap-2"
        >
          <input
            type="email"
            required
            value={email}
            onChange={(event) => setEmail(event.target.value)}
            placeholder="Existing account email"
            aria-label="Existing account email"
            className="min-w-0 flex-1 rounded-md border border-border bg-background px-3 py-2 text-sm"
          />
          <button
            type="submit"
            disabled={addMutation.isPending}
            className="rounded-md bg-gold px-3 py-2 text-xs font-semibold text-primary-foreground disabled:opacity-50"
          >
            {addMutation.isPending ? "Adding…" : "Add customer"}
          </button>
        </form>
        {addMutation.error && (
          <p role="alert" className="mt-2 text-sm text-bear">
            {addMutation.error.message}
          </p>
        )}
        <div className="mt-4 divide-y divide-border">
          {customers.isLoading ? (
            <p className="py-5 text-sm text-muted-foreground">Loading customers…</p>
          ) : (
            (customers.data?.customers ?? [])
              .filter((member) => member.role === "customer")
              .map((member) => (
                <div
                  key={member.user_id}
                  className="flex flex-wrap items-center justify-between gap-2 py-3 text-sm"
                >
                  <span>
                    {member.display_name || member.email || member.user_id}{" "}
                    <span className="ml-2 text-xs text-muted-foreground">{member.email}</span>
                  </span>
                  <button
                    type="button"
                    disabled={removeMutation.isPending}
                    onClick={() => {
                      if (
                        window.confirm(
                          `Remove ${member.email || "this customer"} from this workspace? Financial history will be retained.`,
                        )
                      )
                        removeMutation.mutate(member.user_id);
                    }}
                    className="rounded border border-bear/40 px-2 py-1 text-xs text-bear disabled:opacity-50"
                  >
                    Remove access
                  </button>
                </div>
              ))
          )}
        </div>
        {customers.error && (
          <p role="alert" className="mt-3 text-sm text-bear">
            {customers.error.message}
          </p>
        )}
        {removeMutation.error && (
          <p role="alert" className="mt-3 text-sm text-bear">
            {removeMutation.error.message}
          </p>
        )}
      </div>
    </section>
  );
}
