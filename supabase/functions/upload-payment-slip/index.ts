import { createClient } from "npm:@supabase/supabase-js@2";

const MAX_BODY_BYTES = 8 * 1024 * 1024;
const MAX_FILE_BYTES = 5 * 1024 * 1024;
const BUCKET = "payment-slips";

function allowedOrigin(origin: string): boolean {
  return origin === "https://mala-tang.pages.dev" ||
    /^https:\/\/[a-z0-9-]+\.mala-tang\.pages\.dev$/.test(origin);
}

function reply(data: Record<string, unknown>, status: number, origin: string) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      "Access-Control-Allow-Origin": origin,
      "Access-Control-Allow-Methods": "POST, OPTIONS",
      "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
      "Vary": "Origin",
    },
  });
}

async function readLimited(req: Request): Promise<Uint8Array> {
  const length = Number(req.headers.get("content-length") ?? 0);
  if (length > MAX_BODY_BYTES) throw new Error("BODY_TOO_LARGE");
  const reader = req.body?.getReader();
  if (!reader) throw new Error("MISSING_BODY");
  const parts: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > MAX_BODY_BYTES) {
      await reader.cancel();
      throw new Error("BODY_TOO_LARGE");
    }
    parts.push(value);
  }
  const output = new Uint8Array(total);
  let offset = 0;
  for (const part of parts) {
    output.set(part, offset);
    offset += part.byteLength;
  }
  return output;
}

function supportedImage(file: File, bytes: Uint8Array): boolean {
  if (file.type === "image/jpeg") return bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff;
  if (file.type === "image/png") {
    return bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e &&
      bytes[3] === 0x47 && bytes[4] === 0x0d && bytes[5] === 0x0a &&
      bytes[6] === 0x1a && bytes[7] === 0x0a;
  }
  if (file.type === "image/webp") {
    return String.fromCharCode(...bytes.slice(0, 4)) === "RIFF" &&
      String.fromCharCode(...bytes.slice(8, 12)) === "WEBP";
  }
  return false;
}

async function sha256(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
}

async function hashClientKey(ip: string): Promise<string> {
  const salt = Deno.env.get("RATE_LIMIT_SALT");
  if (!salt || salt.length < 32) throw new Error("Rate limit configuration missing");
  return sha256(`${salt}:${ip}`);
}

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("origin") ?? "";
  if (!allowedOrigin(origin)) return new Response(JSON.stringify({ error: "Origin not allowed" }), { status: 403 });
  if (req.method === "OPTIONS") return reply({ ok: true }, 200, origin);
  if (req.method !== "POST") return reply({ error: "Method not allowed" }, 405, origin);
  if (!(req.headers.get("content-type") ?? "").toLowerCase().startsWith("multipart/form-data;")) {
    return reply({ error: "Invalid content type" }, 415, origin);
  }

  try {
    const url = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !serviceKey) return reply({ error: "Server configuration error" }, 500, origin);
    const admin = createClient(url, serviceKey, { auth: { autoRefreshToken: false, persistSession: false } });

    const ip = req.headers.get("cf-connecting-ip");
    if (!ip) return reply({ error: "Request verification unavailable" }, 503, origin);
    const { data: permitted, error: limitError } = await admin.rpc("check_order_rate_limit", {
      p_client_key: await hashClientKey(ip),
    });
    if (limitError || permitted !== true) return reply({ error: "ส่งคำขอบ่อยเกินไป กรุณาลองใหม่ภายหลัง" }, 429, origin);

    const bytes = await readLimited(req);
    const contentType = req.headers.get("content-type")!;
    const form = await new Request(req.url, {
      method: "POST",
      headers: { "content-type": contentType },
      body: bytes,
    }).formData();

    const tokens = form.getAll("upload_token");
    const files = form.getAll("file");
    if (tokens.length !== 1 || files.length !== 1 || typeof tokens[0] !== "string" ||
        !/^[a-f0-9]{64}$/.test(tokens[0]) || !(files[0] instanceof File)) {
      return reply({ error: "ข้อมูลหลักฐานไม่ถูกต้อง" }, 400, origin);
    }
    const tokenHash = await sha256(tokens[0]);
    const file = files[0];
    if (file.size < 1 || file.size > MAX_FILE_BYTES) return reply({ error: "ไฟล์ต้องมีขนาดไม่เกิน 5 MB" }, 413, origin);
    if (!["image/jpeg", "image/png", "image/webp"].includes(file.type)) {
      return reply({ error: "รองรับเฉพาะ JPG, PNG หรือ WebP" }, 415, origin);
    }
    const imageBytes = new Uint8Array(await file.arrayBuffer());
    if (!supportedImage(file, imageBytes)) return reply({ error: "ชนิดข้อมูลไฟล์ไม่ตรงกับรูปภาพ" }, 415, origin);

    const { data: order, error: orderError } = await admin
      .from("orders")
      .select("id,payment_method,cod_payment_type,payment_status,slip_url,slip_mode_snapshot,upload_token_hash,cancelled_at,order_status,fulfillment_type,acceptance_required,accepted_at")
      .eq("upload_token_hash", tokenHash)
      .maybeSingle();
    if (orderError || !order || order.payment_status !== "pending" || order.slip_url ||
        order.cancelled_at || order.slip_mode_snapshot === "none" ||
        (order.acceptance_required && !order.accepted_at) ||
        !(order.payment_method === "promptpay" ||
          (order.payment_method === "cod" && order.cod_payment_type === "promptpay")) ||
        (order.payment_method === "promptpay" && order.order_status !== "pending") ||
        (order.payment_method === "cod" &&
          (order.fulfillment_type === "delivery" ? order.order_status !== "arrived" : order.order_status !== "ready"))) {
      return reply({ error: "ออเดอร์นี้ไม่สามารถส่งหลักฐานการชำระเงินได้" }, 409, origin);
    }

    const ext = file.type === "image/jpeg" ? "jpg" : file.type === "image/png" ? "png" : "webp";
    const path = `${order.id}/${crypto.randomUUID()}.${ext}`;
    const { error: uploadError } = await admin.storage.from(BUCKET).upload(path, new Blob([imageBytes], { type: file.type }), {
      contentType: file.type,
      upsert: false,
    });
    if (uploadError) return reply({ error: "บันทึกหลักฐานไม่สำเร็จ" }, 500, origin);

    const { data: updated, error: updateError } = await admin
      .from("orders")
      .update({ slip_url: path, payment_status: "reviewing", upload_token_hash: null })
      .eq("id", order.id)
      .eq("upload_token_hash", tokenHash)
      .eq("payment_status", "pending")
      .is("slip_url", null)
      .is("cancelled_at", null)
      .select("id")
      .maybeSingle();
    if (updateError || !updated) {
      await admin.storage.from(BUCKET).remove([path]);
      return reply({ error: "ออเดอร์เปลี่ยนสถานะแล้ว กรุณาตรวจสอบรายการติดตาม" }, 409, origin);
    }
    return reply({ success: true, payment_status: "reviewing" }, 200, origin);
  } catch (error) {
    const message = error instanceof Error ? error.message : "";
    if (message === "BODY_TOO_LARGE") return reply({ error: "ไฟล์ใหญ่เกินกำหนด" }, 413, origin);
    if (message === "MISSING_BODY") return reply({ error: "ไม่พบข้อมูล" }, 400, origin);
    return reply({ error: "ไม่สามารถบันทึกหลักฐานได้" }, 500, origin);
  }
});

