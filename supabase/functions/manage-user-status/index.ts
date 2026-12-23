import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { Refusal, serveStaff, staffToManage } from "../_shared/staff.ts";

const statuses = ["active", "inactive", "blocked", "deleted"];

serveStaff(async (admin, req, { userId, status }) => {
  const target = await staffToManage(admin, req, userId);
  if (!statuses.includes(status)) throw new Refusal("Unknown status");

  // Anything but active stops sign-in, for ten years.
  const { error: authError } = await admin.auth.admin.updateUserById(target.user_id, {
    ban_duration: status === "active" ? "none" : "87600h",
  });
  if (authError) throw authError;

  const { error } = await admin.from("profiles").update({ status }).eq("id", target.id);
  if (error) throw error;
  return { success: true };
});
