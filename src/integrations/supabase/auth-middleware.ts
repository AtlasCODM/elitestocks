/* eslint-disable @typescript-eslint/no-explicit-any -- authorization RPC is added by the forward migration. */
import { createMiddleware } from "@tanstack/react-start";
import { getRequest } from "@tanstack/react-start/server";
import { createClient } from "@supabase/supabase-js";
import type { Database } from "./types";
import { getServerSupabaseConfiguration } from "@/lib/config.server";
import { PRIMARY_WORKSPACE_ID } from "./workspace";

function requestedWorkspaceId(request: Request) {
  const header = request.headers.get("x-workspace-id")?.trim();
  if (header) return header;
  const cookie = request.headers.get("cookie") ?? "";
  const match = cookie.match(/(?:^|;\s*)elitestocks_workspace_id=([^;]+)/);
  if (!match) return PRIMARY_WORKSPACE_ID;
  try {
    return decodeURIComponent(match[1]);
  } catch {
    throw new Error("Invalid workspace context");
  }
}

async function resolveWorkspace(supabase: any, request: Request) {
  const workspaceId = requestedWorkspaceId(request);
  // RFC UUID shape only. Do not impose version/variant bits: the reserved WS-000
  // identifier intentionally uses zero-filled UUID fields.
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(workspaceId)) {
    throw new Error("Invalid workspace context");
  }
  const { data, error } = await supabase.rpc("resolve_workspace_access", {
    p_workspace_id: workspaceId,
  });
  if (error || !data) throw new Error(error?.message ?? "Workspace access denied");
  const access = data as {
    workspaceId: string;
    workspaceName: string;
    workspaceSlug: string;
    isSuperAdmin: boolean;
    isWorkspaceAdmin: boolean;
    isMember: boolean;
    role: string;
  };
  return {
    workspaceId: access.workspaceId,
    workspaceName: access.workspaceName,
    workspaceSlug: access.workspaceSlug,
    workspaceRole: access.role,
    isSuperAdmin: access.isSuperAdmin === true,
    isWorkspaceAdmin: access.isWorkspaceAdmin === true,
    isWorkspaceMember: access.isMember === true,
    isAdmin: access.isSuperAdmin === true || access.isWorkspaceAdmin === true,
  };
}

export const requireSupabaseAuth = createMiddleware({ type: "function" }).server(
  async ({ next }) => {
    const { supabaseUrl, supabasePublishableKey, missing } = getServerSupabaseConfiguration();
    if (!supabaseUrl || !supabasePublishableKey) {
      const message = `Missing Supabase environment variable(s): ${missing.join(", ")}.`;
      console.error(`[Supabase] ${message}`);
      throw new Error(message);
    }
    const request = getRequest();
    if (!request?.headers) throw new Error("Unauthorized: No request headers available");
    const authHeader = request.headers.get("authorization");
    if (!authHeader) throw new Error("Unauthorized: No authorization header provided");
    if (!authHeader.startsWith("Bearer "))
      throw new Error("Unauthorized: Only Bearer tokens are supported");
    const token = authHeader.slice("Bearer ".length);
    if (!token) throw new Error("Unauthorized: No token provided");

    const supabase = createClient<Database>(supabaseUrl, supabasePublishableKey, {
      global: { headers: { Authorization: `Bearer ${token}` } },
      auth: { storage: undefined, persistSession: false, autoRefreshToken: false },
    });
    const { data, error } = await supabase.auth.getClaims(token);
    if (error || !data?.claims) throw new Error("Unauthorized: Invalid token");
    if (!data.claims.sub) throw new Error("Unauthorized: No user ID found in token");
    const workspace = await resolveWorkspace(supabase, request);
    return next({
      context: {
        supabase,
        userId: data.claims.sub,
        claims: data.claims,
        ...workspace,
      },
    });
  },
);
