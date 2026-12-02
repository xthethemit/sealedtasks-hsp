// HSP Merchant Gateway client helpers — Node 24, tanpa dependensi eksternal.
// Bukti yang sudah jalan hari ini (30 Nov 2026):
//   - canonicalJSON + cartHash (SHA-256) — teruji di bawah (node scripts/hsp-client.mjs --selftest)
//   - header HMAC-SHA256 (X-App-Id / X-Timestamp / X-Signature / X-Idempotency-Key)
//     sesuai skema dokumen Merchant v2.3.0: STRING_TO_SIGN = METHOD\nPATH\nTIMESTAMP\nBODY_HASH,
//     BODY_HASH = hex(HMAC_SHA256(secret, canonicalJSON(body))).
//   - penandatanganan EIP-712 CartMandate — terbukti lewat `cast wallet sign --data`
//     (domain "HSK Payment Mandate" v1, chainId 133, verifyingContract 0x0...0;
//     signature 65 byte, format OK). Lihat scripts/mandate-typed-data.example.json.
// BELUM terbukti: panggilan HTTP ke gateway — butuh APP_ID/APP_KEY/HMAC_SECRET
// (diterbitkan tim HSP sesudah pendaftaran; gerbang masih diperjuangkan,
// lihat ../HSP-GATE.md). Gateway testnet tidak terjangkau dari egress VM
// (koneksi putus; DNS 198.18.102.220) — uji dari browser cloud menyusul.
import { createHash, createHmac, randomUUID } from "node:crypto";

// Canonical JSON: kunci objek diurutkan leksikografis, array tetap urut, tanpa spasi.
export function canonicalJSON(value) {
  if (value === null || typeof value !== "object") return JSON.stringify(value);
  if (Array.isArray(value)) return "[" + value.map(canonicalJSON).join(",") + "]";
  const keys = Object.keys(value).sort();
  return "{" + keys.map((k) => JSON.stringify(k) + ":" + canonicalJSON(value[k])).join(",") + "}";
}

// cart_hash = 0x + hex(SHA-256(canonicalJSON(cart))) — 32 byte, sesuai docs Merchant.
export function cartHash(cart) {
  return "0x" + createHash("sha256").update(canonicalJSON(cart), "utf8").digest("hex");
}

export function hmacHeaders({ appId, appSecret, method, path, body = {} }) {
  const timestamp = Math.floor(Date.now() / 1000).toString();
  const bodyHash = createHmac("sha256", appSecret).update(canonicalJSON(body), "utf8").digest("hex");
  const stringToSign = `${method}\n${path}\n${timestamp}\n${bodyHash}`;
  const signature = createHmac("sha256", appSecret).update(stringToSign, "utf8").digest("hex");
  return {
    "Content-Type": "application/json",
    "X-App-Id": appId,
    "X-Timestamp": timestamp,
    "X-Signature": signature,
    "X-Idempotency-Key": randomUUID(),
  };
}

export const GATEWAY_TESTNET = "https://hsp-gateway-testnet.hashkey.com";
export const GATEWAY_MAINNET = "https://hsp-gateway.hashkey.com";

// Panggilan uji paling ringan (butuh kredensial): GET /v1/payment-requests?page=1&page_size=1
export async function listPaymentRequests({ baseUrl, appId, appSecret }) {
  const path = "/v1/payment-requests?page=1&page_size=1";
  const headers = hmacHeaders({ appId, appSecret, method: "GET", path, body: {} });
  const res = await fetch(baseUrl + path, { headers });
  return { status: res.status, body: await res.text() };
}

// Self-test tanpa kredensial: hanya menguji fungsi lokal (hash + header).
if (process.argv.includes("--selftest")) {
  const cart = {
    cart_id: "cart_001",
    currency: "USDC",
    items: [
      { item_id: "SKU-1001", name: "Demo Hoodie", price: "10.50", quantity: 2 },
      { item_id: "SKU-1002", name: "Demo Cap", price: "5.00", quantity: 1 },
    ],
    total_amount: "26.00",
  };
  const hash = cartHash(cart);
  console.log("canonical:", canonicalJSON(cart));
  console.log("cart_hash:", hash);
  if (!/^0x[0-9a-f]{64}$/.test(hash)) throw new Error("cart_hash format FAIL");
  const h = hmacHeaders({
    appId: "test-app",
    appSecret: "test-secret",
    method: "GET",
    path: "/v1/payment-requests?page=1&page_size=1",
    body: {},
  });
  console.log("hmac headers:", Object.keys(h).join(", "));
  if (!/^[0-9a-f]{64}$/.test(h["X-Signature"])) throw new Error("hmac signature format FAIL");
  if (!/^\d+$/.test(h["X-Timestamp"])) throw new Error("timestamp format FAIL");
  console.log("SELFTEST OK");
}
