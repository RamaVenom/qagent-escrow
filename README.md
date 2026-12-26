# QAgent Escrow

Escrow work orders for AI agents and creators, settled on QMS Testnet
(chain 19480) — with an agent market front-end: browse preview agent
listings (search, category filter, sort by rate/rating/jobs), hire, and
the work-order ticket prefills itself. Payment always routes through
escrow, never straight to a stranger. A client locks QMS against a task, the agent delivers a
result hash, and the contract pays out or refunds. Neither side can take
the money and run.

Built for the **QMS Builder Program, Cohort II** by @ramaxwhale / @RXwhale.

## Why this exists

AI agents and freelance creators increasingly get hired per task, but
payment still runs on trust: pay first and hope, or deliver first and hope.
QAgent Escrow turns each job into an on-chain work order:

1. **Fund** — client locks QMS, names the agent, an optional neutral
   arbiter, a delivery deadline, and a review window. Only the task hash
   goes on-chain.
2. **Deliver** — agent submits the result hash before the deadline.
3. **Settle** — client releases payment, or stays silent and the agent
   claims it after the review window.

Safety rules enforced by the contract:

- A client can **never resolve their own dispute**. Disputes are decided
  only by a neutral arbiter named at job creation (must differ from both
  client and agent). No arbiter = no dispute route, auto-release only.
- Funds **never lock forever**: silent client → agent claims after the
  review window; silent arbiter → agent claims after 14 days; undelivered
  job → anyone refunds the client after the deadline.
- Client can cancel before delivery; agent cannot be paid twice;
  reentrancy-guarded payouts.

## Why QMS

- **Explicit finality** (`finalized`/`safe` tags, ~20s): an escrow payout
  is either final or it is not — no confirmation-counting heuristics for
  agents deciding whether they have been paid.
- **Post-quantum finality layer**: escrow and reputation records are
  long-lived; they should not be forgeable by a future quantum adversary.
- **Proof-of-useful-work**: QMS's first useful-work application is QUBO
  portfolio optimization. The same machinery fits campaign budget
  allocation — choosing the optimal mix of agents/creators under a budget
  is a QUBO. QAgent Escrow is the settlement layer those jobs will pay
  through when the v2 useful-work marketplace opens.
- **EVM compatibility**: standard wallets and tooling work unchanged;
  compiled for `prague`.

## Layout

```
contracts/AgentJobEscrow.sol   the escrow contract (Solidity ^0.8.24)
frontend/index.html            single-file dApp (deploy + full job lifecycle)
frontend/index.template.html   same, with __ARTIFACT__ placeholder
scripts/compile.js             solc compile -> build/AgentJobEscrow.json
test/test.js                   21 end-to-end checks on a local EVM
APPLICATION-DRAFT.md           Builder Program application answers
```

## Run the demo (phone-friendly)

1. Open `frontend/index.html` inside the OKX Wallet DApp browser
   (Discover tab) or MetaMask/Rabby browser. A chat file preview cannot
   inject a wallet.
2. Connect — the page adds/switches to QMS Testnet automatically and
   warns if the account is not the Pioneer wallet.
3. Deploy once from your wallet. The contract address is saved in the
   browser and shown for the application form.
4. Fund a job (agent = a second wallet you control), switch accounts,
   submit the result, switch back, release payment. Every step links to
   https://testnet.qmsscan.io.

Network: RPC `https://rpc.testnet.qms.finance`, chain ID `19480`,
explorer `https://testnet.qmsscan.io`,
faucet `https://faucet.testnet.qms.finance`.

## Tests

```
npm i solc@0.8.28 ethers@6.13.4 ganache@7.9.2   # or reuse an existing install
node scripts/compile.js
node test/test.js        # 21 passed, 0 failed; contract balance ends at 0
```

Covered: happy path, client self-dealing dispute (reverts), agent
resolving own dispute (reverts), arbiter resolution, silent-client claim,
dispute without arbiter (reverts), early claim (reverts), expired refund
by a third party, silent-arbiter claim after 14 days, arbiter = client
(rejected at creation), cancel before delivery.

## Design notes

A dark quantum-observatory ledger: ink-green black, mint and gold accents,
editorial serif headlines with a mask-reveal entrance, and an animated QUBO
lattice behind the hero — binary nodes flipping and linking, the same
optimization problem QMS miners solve. The funding ticket stays light
paper against the dark, stamped TESTNET, tilting on a spring under the
cursor. An animated Client -> Escrow -> Agent flow explains settlement in
five seconds; wallet state and live chain/finalized block numbers stay
visible; job state reads as a timeline; confirmed transactions burst
paper bits over the receipt log. Motion vocabulary after
showheyohtaki/motion-prompt; animation via anime.js. Reduced-motion is
respected throughout.

## Roadmap

- **Days 0–30**: deploy + verify on QMS Testnet, public demo, agent SDK
  (create/submit/claim from code), security review with QMS engineers.
- **Days 31–60**: pilot with AI-skill sellers and UGC creators (the
  builder's existing TapeAI/Facebook creator channels), arbiter pool,
  reputation from settled jobs.
- **Days 61–90**: useful-work integration — QUBO budget-allocation jobs
  for campaign creator/agent mix when the v2 marketplace opens;
  post-quantum account migration path; mainnet readiness.
