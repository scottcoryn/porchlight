import { corsHeaders } from "../_shared/cors.ts";
import { twilioVoiceScript, twimlAcknowledged, twimlGather } from "../_shared/escalation.ts";
import { serviceClient } from "../_shared/supabase.ts";
import { haversineMeters } from "../_shared/geo.ts";

function xml(body: string): Response {
  return new Response(body, {
    headers: { ...corsHeaders, "Content-Type": "text/xml" },
  });
}

Deno.serve(async (req) => {
  const url = new URL(req.url);
  const nightId = url.searchParams.get("night_id") ?? "";
  const parentSlot = url.searchParams.get("parent_slot") ?? "1";

  if (nightId === "test") {
    const script =
      "This is a Porchlight test wake-up call. If you can hear this, Emergency Bypass is working. Press 1 to acknowledge.";
    if (req.method === "POST") {
      const form = await req.formData();
      if (String(form.get("Digits") ?? "") === "1") return xml(twimlAcknowledged());
    }
    const action = `${url.origin}${url.pathname}?night_id=test&parent_slot=${parentSlot}`;
    return xml(twimlGather(script, action));
  }

  const admin = serviceClient();
  if (req.method === "POST") {
    const form = await req.formData();
    if (String(form.get("Digits") ?? "") === "1") {
      const now = new Date().toISOString();
      await admin.from("escalations").upsert({
        night_id: nightId,
        acknowledged_at: now,
      });
      await admin.from("nights").update({ status: "acknowledged" }).eq("id", nightId);
      return xml(twimlAcknowledged());
    }
  }

  const { data: night } = await admin.from("nights").select("*").eq("id", nightId).maybeSingle();
  const { data: teen } = night
    ? await admin.from("profiles").select("display_name").eq("id", night.teen_id).maybeSingle()
    : { data: null };
  const { data: family } = night
    ? await admin.from("families").select("home_lat, home_lng").eq("id", night.family_id).maybeSingle()
    : { data: null };
  const { data: heartbeat } = night
    ? await admin.from("heartbeats").select("*").eq("teen_id", night.teen_id).order("recorded_at", { ascending: false }).limit(1).maybeSingle()
    : { data: null };

  let distanceLabel = "an unknown distance";
  if (heartbeat?.lat != null && family?.home_lat != null) {
    const meters = haversineMeters(
      { lat: heartbeat.lat, lng: heartbeat.lng },
      { lat: family.home_lat, lng: family.home_lng },
    );
    distanceLabel = `${(meters / 1609.344).toFixed(1)} miles`;
  }
  const lastSeenLabel = heartbeat?.recorded_at
    ? `as of ${new Date(heartbeat.recorded_at).toLocaleTimeString("en-US")}`
    : "with no recent location";

  const script = twilioVoiceScript({
    teenName: teen?.display_name ?? "Your teen",
    distanceLabel,
    lastSeenLabel,
  });
  const action =
    `${url.origin}${url.pathname}?night_id=${encodeURIComponent(nightId)}&parent_slot=${parentSlot}`;
  return xml(twimlGather(script, action));
});
