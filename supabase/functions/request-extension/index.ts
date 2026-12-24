import { handleCors, jsonResponse } from "../_shared/cors.ts";
import { parentIds, pushToUsers } from "../_shared/notify.ts";
import { handleRequestExtension, type RequestExtensionDeps } from "../_shared/request_extension.ts";
import { requireUser, serviceClient } from "../_shared/supabase.ts";

function depsFor(admin: ReturnType<typeof serviceClient>): RequestExtensionDeps {
  return {
    now: () => new Date(),
    getTeen: async (userId) => {
      const { data, error } = await admin
        .from("teens")
        .select("user_id, family_id, weeknight_curfew, weekend_curfew")
        .eq("user_id", userId)
        .maybeSingle();
      return { data, error };
    },
    getFamily: async (familyId) => {
      const { data, error } = await admin
        .from("families")
        .select("timezone")
        .eq("id", familyId)
        .maybeSingle();
      return { data, error };
    },
    getOverride: async (teenId, nightDate) => {
      const { data, error } = await admin
        .from("curfew_overrides")
        .select("curfew_time")
        .eq("teen_id", teenId)
        .eq("night_date", nightDate)
        .maybeSingle();
      return { data, error };
    },
    getNight: async (teenId, nightDate) => {
      const { data, error } = await admin
        .from("nights")
        .select("id")
        .eq("teen_id", teenId)
        .eq("night_date", nightDate)
        .maybeSingle();
      return { data, error };
    },
    insertNight: async (row) => {
      const { data, error } = await admin.from("nights").insert(row).select("id").single();
      return { data, error };
    },
    getPendingExtension: async (teenId, nightId) => {
      const { data, error } = await admin
        .from("extension_requests")
        .select("id, teen_id, night_id, requested_minutes, status")
        .eq("teen_id", teenId)
        .eq("night_id", nightId)
        .eq("status", "pending")
        .maybeSingle();
      return { data, error };
    },
    insertExtension: async (row) => {
      const { data, error } = await admin
        .from("extension_requests")
        .insert(row)
        .select("id, teen_id, night_id, requested_minutes, status")
        .single();
      return { data, error };
    },
    getDisplayName: async (userId) => {
      const { data, error } = await admin.from("profiles").select("display_name").eq("id", userId).maybeSingle();
      return { data: data?.display_name ?? null, error };
    },
    parentUserIds: async (familyId) => {
      try {
        const parents = await parentIds(admin, familyId);
        return { data: parents.map((parent) => parent.user_id), error: null };
      } catch (error) {
        return { data: [], error: { message: error instanceof Error ? error.message : String(error) } };
      }
    },
    pushParents: async (userIds, teenName, requestId, teenId) => {
      await pushToUsers(admin, userIds, {
        title: "Extension request",
        body: `${teenName} asked for 15 more minutes.`,
        category: "EXTENSION_REQUEST",
        interruptionLevel: "time-sensitive",
        data: { request_id: requestId, teen_id: teenId },
      });
    },
  };
}

Deno.serve(async (req) => {
  const cors = handleCors(req);
  if (cors) return cors;
  try {
    const { user } = await requireUser(req);
    const result = await handleRequestExtension(user.id, depsFor(serviceClient()));
    return jsonResponse(result.body, result.status);
  } catch (error) {
    if (error instanceof Response) return error;
    return jsonResponse({ error: String(error) }, 500);
  }
});
