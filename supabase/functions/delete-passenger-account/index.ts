import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return Response.json({ error: "method_not_allowed" }, { status: 405, headers: cors });

  const authHeader = req.headers.get("Authorization") ?? "";
  const token = authHeader.replace(/^Bearer\s+/i, "").trim();
  if (!token) return Response.json({ error: "unauthorized" }, { status: 401, headers: cors });

  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ??
    (Deno.env.get("SUPABASE_SECRET_KEYS") ? JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS")!).default : undefined);
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ??
    (Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") ? JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS")!).default : undefined);
  if (!url || !serviceKey || !anonKey) {
    return Response.json({ error: "server_configuration_error" }, { status: 500, headers: cors });
  }

  const userClient = createClient(url, anonKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: `Bearer ${token}` } },
  });
  const admin = createClient(url, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  try {
    const { data: { user }, error: userError } = await userClient.auth.getUser(token);
    if (userError || !user) return Response.json({ error: "unauthorized" }, { status: 401, headers: cors });
    const uid = user.id;

    const [passenger, driver, taxiAdmin, roadAdmin] = await Promise.all([
      admin.from("taxi_passengers").select("user_id").eq("user_id", uid).maybeSingle(),
      admin.from("taxi_drivers").select("user_id").eq("user_id", uid).maybeSingle(),
      admin.from("taxi_admins").select("user_id").eq("user_id", uid).maybeSingle(),
      admin.from("road_admins").select("user_id").eq("user_id", uid).maybeSingle(),
    ]);
    if (driver.data || taxiAdmin.data || roadAdmin.data || !passenger.data) {
      return Response.json({ error: "passenger_account_required" }, { status: 403, headers: cors });
    }
    if (passenger.error || driver.error || taxiAdmin.error || roadAdmin.error) {
      return Response.json({ error: "account_check_failed" }, { status: 500, headers: cors });
    }

    const { data: orders, error: orderReadError } = await admin
      .from("taxi_orders").select("id").eq("passenger_id", uid);
    if (orderReadError) throw orderReadError;
    const orderIds = (orders ?? []).map((row: { id: string }) => row.id);

    if (orderIds.length) {
      const [messages, events] = await Promise.all([
        admin.from("taxi_order_messages").delete().in("order_id", orderIds),
        admin.from("taxi_order_events").delete().in("order_id", orderIds),
      ]);
      if (messages.error) throw messages.error;
      if (events.error) throw events.error;
    }
    const [senderMessages, tickets, reads, codes, outbox, ordersDelete, profileDelete] = await Promise.all([
      admin.from("taxi_order_messages").delete().eq("sender_id", uid),
      admin.from("support_tickets").delete().eq("sender_id", uid).eq("sender_role", "passenger"),
      admin.from("announcement_reads").delete().eq("user_id", uid),
      admin.from("phone_verification_codes").delete().eq("user_id", uid),
      admin.from("whatsapp_outbox").delete().eq("user_id", uid),
      admin.from("taxi_orders").delete().eq("passenger_id", uid),
      admin.from("taxi_passengers").delete().eq("user_id", uid),
    ]);
    for (const result of [senderMessages, tickets, reads, codes, outbox, ordersDelete, profileDelete]) {
      if (result.error) throw result.error;
    }

    const { error: authDeleteError } = await admin.auth.admin.deleteUser(uid);
    if (authDeleteError) throw authDeleteError;

    return Response.json({ success: true, deleted: true }, { status: 200, headers: cors });
  } catch (error) {
    console.error("delete-passenger-account failed", error);
    return Response.json({ error: "account_deletion_failed" }, { status: 500, headers: cors });
  }
});
