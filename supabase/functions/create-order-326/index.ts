
import { createClient } from "npm:@supabase/supabase-js@2";

const SITE = "https://mala-tang.pages.dev";
const MAX_BODY_BYTES = 128 * 1024;

function allowedOrigin(origin: string): boolean {
  return origin === SITE ||
    /^https:\/\/[a-z0-9-]+\.mala-tang\.pages\.dev$/.test(origin);
}

function reply(
  data: Record<string, unknown>,
  status: number,
  origin: string,
): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      "Access-Control-Allow-Origin": origin,
      "Access-Control-Allow-Methods": "POST, OPTIONS",
      "Access-Control-Allow-Headers":
        "authorization, apikey, content-type, x-client-info",
      "Vary": "Origin",
    },
  });
}

async function hashClientKey(ip: string): Promise<string> {
  const salt = Deno.env.get("RATE_LIMIT_SALT");

  if (!salt || salt.length < 32) {
    throw new Error("Rate limit configuration missing");
  }

  const bytes = new TextEncoder().encode(`${salt}:${ip}`);
  const digest = await crypto.subtle.digest("SHA-256", bytes);

  return Array.from(new Uint8Array(digest))
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

Deno.serve(async (req) => {
  const origin = req.headers.get("origin") ?? "";

  if (!allowedOrigin(origin)) {
    return new Response(
      JSON.stringify({ error: "Origin not allowed" }),
      { status: 403 },
    );
  }

  if (req.method === "OPTIONS") {
    return reply({ ok: true }, 200, origin);
  }

  if (req.method !== "POST") {
    return reply({ error: "Method not allowed" }, 405, origin);
  }

  try {
    const contentType = req.headers.get("content-type") ?? "";

    if (!contentType.toLowerCase().includes("application/json")) {
      return reply({ error: "Invalid content type" }, 415, origin);
    }

    const length = Number(req.headers.get("content-length") ?? 0);

    if (length > MAX_BODY_BYTES) {
      return reply({ error: "Request too large" }, 413, origin);
    }

    const reader = req.body?.getReader();

    if (!reader) {
      return reply({ error: "Missing request body" }, 400, origin);
    }

    const decoder = new TextDecoder();
    let raw = "";
    let received = 0;

    while (true) {
      const { done, value } = await reader.read();

      if (done) break;

      received += value.byteLength;

      if (received > MAX_BODY_BYTES) {
        await reader.cancel();
        return reply({ error: "Request too large" }, 413, origin);
      }

      raw += decoder.decode(value, { stream: true });
    }

    raw += decoder.decode();

    let payload: Record<string, unknown>;

    try {
      const parsed = JSON.parse(raw);

      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        throw new Error("Invalid JSON");
      }

      payload = parsed;
    } catch {
      return reply({ error: "Invalid JSON" }, 400, origin);
    }

   if (
  payload.payment_method !== "cash" &&
  payload.payment_method !== "promptpay" &&
  payload.payment_method !== "cod"
) {
  return reply({ error: "Invalid payment method" }, 400, origin);
}

    if (payload.fulfillment_type === "delivery") {
      const name = typeof payload.customer_name === "string" ? payload.customer_name.trim() : "";
      const phone = typeof payload.customer_phone === "string" ? payload.customer_phone.trim() : "";
      const phoneDigits = phone.replace(/\D/g, "");
      const address = typeof payload.delivery_address === "string" ? payload.delivery_address.trim() : "";
      const latitude = Number(payload.delivery_latitude);
      const longitude = Number(payload.delivery_longitude);
      if (name.length < 2 || name.length > 100) {
        return reply({ error: "กรุณากรอกชื่อผู้สั่ง 2 ถึง 100 ตัวอักษร" }, 400, origin);
      }
      if (!/^\+?[0-9\s().-]{8,30}$/.test(phone) || phoneDigits.length < 8 || phoneDigits.length > 15) {
        return reply({ error: "กรุณากรอกเบอร์โทรศัพท์ให้ถูกต้อง" }, 400, origin);
      }
      if (!address || address.length > 500) {
        return reply({ error: "กรุณาระบุที่อยู่ ชื่อสถานที่ หรือจุดสังเกต" }, 400, origin);
      }
      if (!Number.isFinite(latitude) || !Number.isFinite(longitude) || latitude < -90 || latitude > 90 || longitude < -180 || longitude > 180) {
        return reply({ error: "กรุณาระบุพิกัด GPS ที่ถูกต้อง" }, 400, origin);
      }
    }

    if (
      typeof payload.idempotency_key !== "string" ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
        .test(payload.idempotency_key)
    ) {
      return reply({ error: "Invalid idempotency key" }, 400, origin);
    }

    if (
      !Array.isArray(payload.bowls) ||
      payload.bowls.length > 10
    ) {
      return reply({ error: "Invalid bowl count" }, 400, origin);
    }

    for (const bowl of payload.bowls) {
      if (!bowl || typeof bowl !== "object" || Array.isArray(bowl)) {
        return reply({ error: "Invalid bowl" }, 400, origin);
      }

      if (
        bowl.cooking_method !== "soup" &&
        bowl.cooking_method !== "dry"
      ) {
        return reply({ error: "Invalid cooking method" }, 400, origin);
      }

      if (
        !Array.isArray(bowl.items) ||
        bowl.items.length < 1 ||
        bowl.items.length > 40
      ) {
        return reply({ error: "Invalid bowl items" }, 400, origin);
      }

      if (
        bowl.cooking_method === "soup" &&
        (
          typeof bowl.soup_name !== "string" ||
          !bowl.soup_name.trim()
        )
      ) {
        return reply({ error: "Please select soup" }, 400, origin);
      }

      if (
        bowl.cooking_method === "dry" &&
        bowl.soup_name != null
      ) {
        return reply({ error: "Dry bowl cannot contain soup" }, 400, origin);
      }

      if (
        bowl.sauces !== undefined &&
        !Array.isArray(bowl.sauces)
      ) {
        return reply({ error: "Invalid sauces" }, 400, origin);
      }
    }


    if (
      typeof payload.request_token !== "string" ||
      !/^[a-f0-9]{64}$/.test(payload.request_token)
    ) {
      return reply(
        { error: "Invalid request token" },
        400,
        origin,
      );
    }


    const url = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

    if (!url || !serviceKey) {
      return reply({ error: "Server configuration error" }, 500, origin);
    }

    const admin = createClient(url, serviceKey, {
      auth: {
        autoRefreshToken: false,
        persistSession: false,
      },
    });

    const clientIp = req.headers.get("cf-connecting-ip");

    if (!clientIp) {
      return reply(
        { error: "Request verification unavailable" },
        503,
        origin,
      );
    }

    const clientKey = await hashClientKey(clientIp);

    const { data: permitted, error: limitError } = await admin.rpc(
      "check_order_rate_limit",
      {
        p_client_key: clientKey,
      },
    );

    if (limitError) {
      return reply(
        { error: "Request verification unavailable" },
        503,
        origin,
      );
    }

    if (permitted !== true) {
      return reply(
        { error: "Too many requests. Please try again later." },
        429,
        origin,
      );
    }

    const { data, error } = await admin.rpc(
      "create_customer_order_326",
      {
        p_payload: payload,
      },
    );

    if (error) {
      if (error.code === "P0326") {
        return reply({ rejected: true, message: error.message }, 200, origin);
      }
      console.error("Create multi-bowl order failed", error.code);

      return reply(
        { error: "Unable to create order" },
        400,
        origin,
      );
    }

    if (!data || data.success !== true) {
      return reply({ error: "Order creation failed" }, 500, origin);
    }

    return reply(data, 200, origin);

  } catch {
    console.error("Unexpected customer order 326 error");

    return reply(
      { error: "Internal server error" },
      500,
      origin,
    );
  }
});
