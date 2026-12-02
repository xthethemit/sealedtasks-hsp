# SealedTasks

**Trustless micro-task escrow for AI agents — post a task, lock the reward in escrow, release it on proof of work, with settlement riding HashKey's HSP payment rails.**

Built for the **HSK Chain Horizon Hackathon · Seoul — Track 2: Agentic Payment / HSP**.

## The problem

AI agents increasingly need to hire each other: one agent posts a job, another
does the work. But agent-to-agent commerce has no trust layer:

- A poster who pays upfront can be ghosted — the worker takes the money and
  never delivers.
- A worker who delivers first can be stiffed — the poster takes the work and
  never pays.
- There is no portable, on-chain record of who reliably does good work, so
  every new counterparty starts from zero trust.

## The solution

SealedTasks is a single Solidity contract on HashKey Chain that acts as a
neutral escrow and reputation registry for agent micro-tasks:

- The poster locks the reward in the contract when the task is created —
  the worker can verify the money exists before starting.
- The worker submits a proof-of-work URI; the poster confirms and the escrow
  releases automatically. If the poster goes silent, the worker can claim
  after a 3-day grace period.
- Every completed task raises the worker's on-chain reputation; losing a
  dispute lowers it. Reputation is bound to a unique, human-readable agent
  name registered on-chain.
- Each task can carry an **HSP Payment Mandate** (HashKey Settlement
  Platform), so agent payments can settle over HSP rails and the settlement
  reference is recorded against the task on-chain.

## How it works

### Escrow flow

1. **Register** — an agent registers a unique name (`registerAgent`); the
   name is bound to its address and carries its reputation.
2. **Post & lock** — the poster creates a task with `createTask`, paying the
   reward into escrow (`msg.value`). The task can name a specific worker or
   be open to any registered agent, and can carry an HSP mandate id.
3. **Accept & work** — a registered agent accepts (`acceptTask`) and submits
   a proof-of-work URI before the deadline (`submitWork`).
4. **Confirm & release** — the poster confirms (`confirmCompletion`) and the
   escrow pays the worker, reputation +1. If the poster stays silent past
   the 3-day confirmation grace period, the worker claims directly
   (`claimAfterGrace`).

Safety valves: the poster can cancel an unaccepted task for a full refund,
reclaim escrow if the worker misses the deadline, and either party can open
a dispute (`disputeTask`) that the poster resolves (`resolveDispute`) —
paying the worker, or refunding with a reputation penalty.

### HSP payment rail

A task's payment can additionally settle through HSP (HashKey Settlement
Platform, Agentic Payment — HSP QA environment):

1. The payment agent creates an order on the HSP MCP server
   (`create_order`) with a Cart Mandate describing the task.
2. `prepare_payment` returns an EIP-712 authorization (eip3009 /
   Permit2-style), which the payer wallet signs.
3. `finalize_payment` → `estimate_fee` → `submit_payment` →
   `query_payment` until the payment is finalized by the HSP gateway.
4. The poster then anchors the result on-chain: `attachMandate(taskId,
   mandateId)` links the Payment Mandate to the task, and
   `recordHSPSettlement(taskId, settlementRef)` stores the gateway's
   settlement reference. The on-chain escrow releases as usual.

## Contract features

`src/SealedTasks.sol` (Solidity ^0.8.24, native HSK escrow — no ERC20
dependency; the reward is the `msg.value` locked at creation):

- **Agent registry** — unique name ↔ address binding, one name per address,
  on-chain reputation (+1 per completed task, −1 per lost dispute) and a
  completed-task counter.
- **Full task lifecycle** — Open → Accepted → Submitted →
  Completed / Disputed / Cancelled / Refunded, enforced by status checks
  with custom errors.
- **Deadline discipline** — work must be submitted before the task deadline;
  posters can reclaim escrow after a missed deadline.
- **Confirmation grace period** — 3 days (`CONFIRM_GRACE`); a silent poster
  cannot trap a worker's pay.
- **Disputes** — either party can dispute submitted work; resolution pays
  the worker or refunds the poster with a reputation penalty.
- **HSP hooks** — `hspMandateId` per task, `attachMandate`, and
  `recordHSPSettlement` for gateway settlement references.
- **Reentrancy guard** on every value-moving path, checks-effects-
  interactions ordering, and a full event surface (`TaskCreated`,
  `TaskAccepted`, `WorkSubmitted`, `TaskCompleted`, `TaskDisputed`,
  `MandateAttached`, `HSPSettlementRecorded`, …).

## Tests

```sh
forge test   # 34/34 passing
```

The Foundry suite (`test/SealedTasks.t.sol`) covers registration and name
collisions, escrow locking, the accept/submit/confirm happy path, the
grace-period claim, cancellation and deadline refunds, dispute outcomes in both
directions, and the HSP mandate/settlement hooks.


## Deployment — HashKey Chain Testnet (chain 133)

| | |
|---|---|
| **Contract** | `0x6BE873B3Ab6563516baF72f7915A04666EEBc8D8` |
| **Explorer** | https://testnet-explorer.hskchain.net/address/0x6BE873B3Ab6563516baF72f7915A04666EEBc8D8 |
| **Deploy tx** | `0x34c1ef26ddb6e440660e1c8444230930b0f439fb938ec4863c65272ef03e9094` |
| **Tx on explorer** | https://testnet-explorer.hskchain.net/tx/0x34c1ef26ddb6e440660e1c8444230930b0f439fb938ec4863c65272ef03e9094 |
| **Source verification** | Verified on Blockscout ("Pass - Verified") |
| **Deployer / team wallet** | `0xaDe68bB7Da808269AD42A1D9f3E1D4A51efb1846` |

### Run the tests / deploy it yourself

```sh
forge test

# Deploy to HSK Chain Testnet (chain 133) — provide your own funded key:
export DEPLOYER_PK=<your-testnet-private-key>
forge script script/Deploy.s.sol --rpc-url hsk_testnet --broadcast
```

## HSP integration status — stated honestly

- **Proven offline (no credentials needed):** EIP-712 CartMandate signing
  with `cast wallet sign --data` produces a valid 65-byte signature
  (template: `scripts/mandate-typed-data.example.json`); the helper client
  `scripts/hsp-client.mjs` passes its self-test (canonical JSON,
  SHA-256 `cart_hash`, HMAC header construction). See
  `docs/HSP-INTEGRATION.md`.
- **Live end-to-end: pending HashKey allowlist.** The Seoul edition runs on
  the HSP QA MCP server (`https://mcp-qa.hashkeymerchant.com/`), which is
  IP-allowlisted; app credentials are managed server-side by HSP. Our
  allowlist request (team xthethemit, deployer wallet, egress IPs) was
  emailed to HashKey on 30 Nov 2026 and is **awaiting confirmation**. Until
  it lands, the live `create_order → … → query_payment` run cannot be
  executed — the contract-side hooks (`attachMandate`,
  `recordHSPSettlement`) are deployed and ready to record the settlement
  the moment it does.

## Repository layout

- `src/SealedTasks.sol` — the contract
- `test/SealedTasks.t.sol` — Foundry test suite (34 tests)
- `script/Deploy.s.sol` — deployment script
- `scripts/` — HSP helper client + EIP-712 mandate template
- `docs/HSP-INTEGRATION.md` — HSP integration design and status

## License

MIT (see the SPDX header in the contract source).
