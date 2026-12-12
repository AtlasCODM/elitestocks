export const PRIMARY_WORKSPACE_ID = "00000000-0000-0000-0000-000000000001";
export const WORKSPACE_STORAGE_KEY = "elitestocks.active_workspace_id";
export const WORKSPACE_CHANGED_EVENT = "elitestocks:workspace-changed";
const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function getActiveWorkspaceId(): string {
  if (typeof window === "undefined") return PRIMARY_WORKSPACE_ID;
  try {
    const value = window.localStorage.getItem(WORKSPACE_STORAGE_KEY);
    return value && UUID_PATTERN.test(value) ? value : PRIMARY_WORKSPACE_ID;
  } catch {
    return PRIMARY_WORKSPACE_ID;
  }
}

export function setActiveWorkspaceId(workspaceId: string) {
  if (!UUID_PATTERN.test(workspaceId)) throw new Error("Invalid workspace identifier");
  if (typeof window === "undefined")
    throw new Error("Workspace selection is only available in the browser");
  window.localStorage.setItem(WORKSPACE_STORAGE_KEY, workspaceId);
  document.cookie = `elitestocks_workspace_id=${encodeURIComponent(workspaceId)}; Path=/; Max-Age=31536000; SameSite=Lax; Secure`;
  window.dispatchEvent(new CustomEvent(WORKSPACE_CHANGED_EVENT, { detail: workspaceId }));
}

export function tenantQueryKey(scope: string, userId?: string | null) {
  return [scope, userId ?? null, getActiveWorkspaceId()] as const;
}
