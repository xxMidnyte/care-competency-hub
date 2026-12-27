// lib/policyFiles.ts — server-only helpers for the private "policies" bucket.
export const POLICY_BUCKET = "policies";

/**
 * Returns the storage object path for a policies.file_url value, or null if the
 * row has no file. Handles both formats:
 *   - legacy public URL: https://<ref>.supabase.co/storage/v1/object/public/policies/<org>/<file>
 *   - new format: the bare object path "<org>/<file>"
 */
export function policyStoragePath(fileUrl: string | null | undefined): string | null {
  if (!fileUrl || fileUrl === "processing") return null;

  let path = fileUrl;
  if (/^https?:\/\//i.test(fileUrl)) {
    const marker = `/storage/v1/object/public/${POLICY_BUCKET}/`;
    const i = fileUrl.indexOf(marker);
    if (i === -1) return null; // not one of our storage URLs
    path = fileUrl.slice(i + marker.length).split("?")[0];
    try {
      path = decodeURIComponent(path);
    } catch {
      return null;
    }
  }
  path = path.replace(/^\/+/, "").replace(new RegExp(`^${POLICY_BUCKET}/`), "");
  if (!path || path.includes("..")) return null;
  return path;
}

/** A path is only valid for an org if it lives under that org's folder. */
export function pathBelongsToOrg(path: string, orgId: string): boolean {
  return path.startsWith(`${orgId}/`);
}

export function sanitizeFileName(name: string): string {
  // collapse ".." so a stored name can never trip the path-traversal check when it is read back
  return name.replace(/[^\w.\-]+/g, "_").replace(/\.{2,}/g, ".").slice(-120);
}
