import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, x-bake-hook-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const hookSecret = req.headers.get("x-bake-hook-secret") ?? "";
  const url = Deno.env.get("SUPABASE_URL");
  const secretKeysRaw = Deno.env.get("SUPABASE_SECRET_KEYS");
  const serviceKey = (secretKeysRaw ? JSON.parse(secretKeysRaw).default : null) ??
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !serviceKey) return json({ error: "server_configuration_error" }, 500);

  const admin = createClient(url, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  try {
    const configResult = await admin.rpc("get_green_api_config", {
      p_hook_secret: hookSecret,
    });
    if (configResult.error || !configResult.data) return json({ error: "unauthorized" }, 401);

    const body = await req.json().catch(() => ({}));
    const outboxId = Number(body?.outbox_id);
    if (!Number.isSafeInteger(outboxId) || outboxId <= 0) {
      return json({ error: "invalid_outbox_id" }, 400);
    }

    const { data: row, error: readError } = await admin
      .from("whatsapp_outbox")
      .select("id, phone, message_text, status, attempts")
      .eq("id", outboxId)
      .maybeSingle();
    if (readError) throw readError;
    if (!row) return json({ error: "outbox_row_not_found" }, 404);
    if (row.status === "sent") return json({ success: true, duplicate: true });
    if (row.status !== "queued" && row.status !== "failed") {
      return json({ success: false, error: "row_not_sendable", status: row.status }, 409);
    }

    const { data: claimed, error: claimError } = await admin
      .from("whatsapp_outbox")
      .update({
        status: "processing",
        attempts: Number(row.attempts ?? 0) + 1,
        last_error: null,
        processed_at: null,
      })
      .eq("id", outboxId)
      .in("status", ["queued", "failed"])
      .select("id")
      .maybeSingle();
    if (claimError) throw claimError;
    if (!claimed) return json({ success: true, duplicate: true });

    const cfg = configResult.data as {
      api_url: string;
      instance_id: string;
      instance_token: string;
    };
    const digits = String(row.phone).replace(/\D/g, "");
    const normalized = digits.length === 11 && digits.startsWith("8")
      ? "7" + digits.slice(1)
      : digits.startsWith("7") ? digits : "7" + digits;
    if (!/^7\d{10}$/.test(normalized)) {
      await admin.from("whatsapp_outbox").update({
        status: "failed", last_error: "Invalid Kazakhstan phone number",
        processed_at: new Date().toISOString(),
      }).eq("id", outboxId);
      return json({ error: "invalid_phone" }, 422);
    }

    const baseUrl = cfg.api_url.replace(/\\/$/, "");
    const stateEndpoint = `${baseUrl}/waInstance${cfg.instance_id}/getStateInstance/${cfg.instance_token}`;
    let instanceState: string;
    try {
      const stateResponse = await fetch(stateEndpoint, {
        method: "GET",
        signal: AbortSignal.timeout(10000),
      });
      const stateText = await stateResponse.text();
      if (!stateResponse.ok) {
        throw new Error(`GREEN-API state check HTTP ${stateResponse.status}`);
      }
      const stateData = JSON.parse(stateText) as { stateInstance?: string };
      instanceState = String(stateData.stateInstance ?? "unknown");
    } catch (stateError) {
      const message = String(stateError).slice(0, 500);
      await admin.from("whatsapp_outbox").update({
        status: "failed",
        last_error: `GREEN-API state check failed: ${message}`,
        processed_at: new Date().toISOString(),
      }).eq("id", outboxId);
      return json({ error: "green_api_state_check_failed" }, 503);
    }

    if (instanceState !== "authorized") {
      await admin.from("whatsapp_outbox").update({
        status: "failed",
        last_error: `GREEN-API instance is not authorized (state: ${instanceState})`,
        processed_at: new Date().toISOString(),
      }).eq("id", outboxId);
      return json({ error: "green_api_instance_not_authorized", state: instanceState }, 503);
    }

    const endpoint = `${baseUrl}/waInstance${cfg.instance_id}/sendMessage/${cfg.instance_token}`;
    let response: Response;
    try {
      response = await fetch(endpoint, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          chatId: `${normalized}@c.us`,
          message: String(row.message_text),
        }),
        signal: AbortSignal.timeout(20000),
      });
    } catch (sendError) {
      await admin.from("whatsapp_outbox").update({
        status: "failed",
        last_error: String(sendError).slice(0, 1000),
        processed_at: new Date().toISOString(),
      }).eq("id", outboxId);
      return json({ error: "green_api_network_error" }, 502);
    }
    const responseText = await response.text();
    if (!response.ok) {
      const safeError = `GREEN-API HTTP ${response.status}: ${responseText}`.slice(0, 1000);
      await admin.from("whatsapp_outbox").update({
        status: "failed", last_error: safeError,
        processed_at: new Date().toISOString(),
      }).eq("id", outboxId);
      return json({ error: "green_api_send_failed", status: response.status }, 502);
    }

    let providerResult: Record<string, unknown> = {};
    try { providerResult = JSON.parse(responseText); } catch { /* provider response may be empty */ }
    const { error: updateError } = await admin.from("whatsapp_outbox").update({
      status: "sent",
      last_error: null,
      processed_at: new Date().toISOString(),
    }).eq("id", outboxId);
    if (updateError) throw updateError;

    return json({
      success: true,
      accepted_by_green_api: true,
      provider_message_id: providerResult.idMessage ?? null,
    });
  } catch (error) {
    console.error("green-api-whatsapp-send failed", error);
    return json({ error: "whatsapp_delivery_failed" }, 500);
  }
});
