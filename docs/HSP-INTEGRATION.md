# Integrasi HSP — SealedTasks-on-HSP (Track 2)

Sumber utama: panduan DoraHacks Seoul "HSP Agentic Payment — Setup and
Execution Guide" (Environment: HSP QA, revisi 2026-10-30), terverifikasi
verbatim 30 Nov 2026. Sumber pendukung: panduan edisi India + HashKey
Merchant API Documentation v2.3.0 (2026-10-16),
`https://hashkey-merchant.github.io/#/`.

## Jalur yang benar untuk Seoul: MCP QA (bukan Merchant Gateway)

- Endpoint: `https://mcp-qa.hashkeymerchant.com/` (Streamable HTTP),
  kunci konfigurasi `hsp-agentic-payment`.
  Health check: `GET /health` → `{"status":"ok"}`.
- **Prasyarat: IP allowlist.** Tim memberikan public egress IP ke HSP;
  HSP Operations menambahkannya ke QA allowlist; tunggu konfirmasi sebelum
  konek. Bila allowlist belum dikonfirmasi, JANGAN retry endpoint terblokir
  berulang (perintah panduan).
- **Kredensial dikelola server.** "App Key and App Secret are centrally
  managed by the HSP server. Hackathon participants do not need to provide
  or configure them." — tidak ada APP_ID/APP_KEY/HMAC_SECRET per tim.
- **8 tool MCP:** `get_chain_config` (rantai/token/protokol yang didukung),
  `create_order` (`merchant_name` = nama tim persis, `pay_to`, `cart_mandate`;
  `amount.currency` harus `USD`), `get_order` (via `flow_id`),
  `prepare_payment` (protokol `eip3009`/`permit2` dari `get_chain_config`;
  mengembalikan otorisasi untuk ditandatangani), `finalize_payment`
  (kirim signature + `payment_payload`, `payment_mandate_contents`, `cart_hash`),
  `estimate_fee` (panggil dengan payment payload sebelum submit),
  `submit_payment` (kirim mandate final; mengembalikan respons Gateway),
  `query_payment` (status via `flow_id` / `payment_request_id`, polling tiap
  15 detik). Status: `payment-submitted`, `payment-verified`,
  `payment-processing`, `payment-included`, `payment-safe`,
  `payment-finalized`, `payment-failed`, `payment-timeout`. Quote berlaku
  5 menit; `token_total_raw` dipakai apa adanya.
- **Penandatanganan:** EIP-712 `TransferWithAuthorization` (eip3009) atau
  `PermitTransferFrom` (permit2). Terbukti offline 30 Nov 2026 untuk bentuk
  CartMandate: `cast wallet sign --data` menghasilkan signature 65 byte
  format OK (template: `scripts/mandate-typed-data.example.json`).
- **Aturan panduan yang mengikat agen:** "The agent must not perform these
  preparation transactions or obtain/fund test tokens on the team's behalf."
  — pendanaan wallet test (HSK + USDC) adalah tangan tim/imam.
- **Token test:** USDC test = Circle faucet Sepolia
  (`https://faucet.circle.com/`, butuh Sepolia ETH untuk gas) →
  bridge `https://bridge.hsk.xyz/` ke HSK Chain Testnet. Wallet payer harus
  memegang token di alamat kontrak PERSIS yang dikembalikan
  `get_chain_config` (USDC lain dengan simbol sama tidak bisa mengganti).
  Gas: ikut field `gas_fee_advanced` pada order (`true` = platform
  menalangi fee; `false` = payer menanggung, termasuk dalam otorisasi).

## Alur end-to-end (MCP QA) — dipetakan ke SealedTasks

1. **Akses** — draf email allowlist ke HSP tersimpan (lihat `../HSP-GATE.md`
   R11); kirim sesudah persetujuan imam. Tunggu konfirmasi allowlist.
2. **`get_chain_config`** → catat chain_id (133), alamat kontrak USDC testnet,
   protokol (`eip3009`/`permit2`).
3. **Order** — Payment Agent memanggil `create_order` dengan cart = task
   (item: taskId, judul, reward USDC). Simpan `flow_id`.
4. **`prepare_payment`** (`flow_id` + payer) → terima otorisasi → tanda
   tangani EIP-712 dengan wallet payer (GEN2) → `finalize_payment` →
   `estimate_fee` → `submit_payment` → polling `query_payment` sampai
   `payment-finalized`.
5. **Catat settlement** — sesudah final, panggil
   `SealedTasks.recordHSPSettlement(taskId, settlementRef)` dan tempel
   mandate via `attachMandate(taskId, mandateId)`; escrow on-chain lalu
   dilepas lewat `confirmCompletion` / `claimAfterGrace` seperti biasa.

## Jalur Merchant Gateway (edisi India) — terdokumentasi, bukan jalur Seoul

Alur Cart Mandate EIP-712 + JWT merchant ES256K + HMAC-SHA256, endpoint
`POST /v1/cart-mandates` dan `/v1/payment-requests` di
`https://hsp-gateway-testnet.hashkey.com`. Host ini TIDAK terjangkau dari VM
maupun browser cloud, dan panduan Seoul menyatakan kredensial dikelola
server — jadi jalur ini TIDAK dipakai untuk Seoul. Detail lengkap +
skrip helper (`scripts/hsp-client.mjs`, self-test OK: canonical JSON,
cart_hash SHA-256, header HMAC) tetap tersimpan sebagai cadangan/bukti
komponen (penandatanganan EIP-712 + cart_hash + HMAC sudah terbukti).

## Status gerbang

Lihat `../HSP-GATE.md`. Per 30 Nov 2026 pagi: menunggu (1) persetujuan imam
untuk mengirim draf email allowlist, (2) pendanaan wallet test oleh imam,
(3) konfirmasi allowlist dari HSP. Gateway testnet tidak terjangkau dari
egress VM (koneksi putus, DNS 198.18.102.220); MCP QA menjawab Cloudflare
403 sampai IP di-allowlist.
