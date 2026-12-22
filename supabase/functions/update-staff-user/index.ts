import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { Refusal, serveStaff, staffToManage } from "../_shared/staff.ts";

serveStaff(async (admin, req, { user_id, name, role = "Cashier", branch_id, branch_ids }) => {
  const target = await staffToManage(admin, req, user_id);
  if (!["Manager", "Cashier"].includes(role)) throw new Refusal("Unknown role");

  // The app saves the profile and its branches itself.
  const { error } = await admin.auth.admin.updateUserById(target.user_id, {
    user_metadata: { role, display_name: name },
    app_metadata: { role, branch_id, branch_ids },
  });
  if (error) throw error;
  return { message: "Staff details updated" };
});
