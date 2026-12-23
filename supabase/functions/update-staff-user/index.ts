import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { Refusal, serveStaff, staffToManage } from "../_shared/staff.ts";

serveStaff(async (admin, req, body) => {
  const { user_id, role, branch_id, branch_ids, permissions } = body;
  const target = await staffToManage(admin, req, user_id);

  const name = String(body.name ?? "").trim();
  if (!name) throw new Refusal("Enter a name");
  if (!["Manager", "Cashier"].includes(role)) throw new Refusal("Unknown role");
  if (!Array.isArray(permissions) || permissions.some((p) => typeof p !== "string")) {
    throw new Refusal("Unknown permissions");
  }

  const branchIds = [...new Set([branch_id, ...(branch_ids ?? [])])];
  const { data: branches, error: branchError } = await admin.from("branches")
    .select("id").eq("tenant_id", target.tenant_id).in("id", branchIds);
  if (branchError || branches.length !== branchIds.length) {
    throw new Refusal("Choose a branch of your shop");
  }

  // The app saves the list of branches itself, once this has succeeded.
  const { error } = await admin.from("profiles").update({
    display_name: name,
    role,
    permissions,
    branch_id,
    phone: body.phone || null,
    address: body.address || null,
    updated_at: new Date().toISOString(),
  }).eq("id", target.id);
  if (error) throw error;

  // The profile decides what they may do. If this fails, saving again is safe.
  const { error: authError } = await admin.auth.admin.updateUserById(target.user_id, {
    user_metadata: { role, display_name: name },
    app_metadata: { role, branch_id, branch_ids: branchIds },
  });
  if (authError) throw authError;
  return { message: "Staff details updated" };
});
