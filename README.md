# CharterDAO

CharterDAO is a Clarity smart contract deployed on the Stacks blockchain that brings organizational governance entirely on-chain. It provides a structured, auditable workflow for submitting, debating, voting on, and ratifying organizational policies, bylaw amendments, and strategic mandates. Every governance action — from proposal creation through timelock expiry to document ratification — is recorded immutably on-chain, ensuring full transparency and tamper-proof history for any organization that relies on formal governing documents.

---

## Table of Contents

- [Features](#features)
- [Architecture Overview](#architecture-overview)
- [Governance Parameters](#governance-parameters)
- [Proposal Lifecycle](#proposal-lifecycle)
- [Contract Reference](#contract-reference)
  - [Read-Only Functions](#read-only-functions)
  - [Member Management](#member-management)
  - [Proposal Creation](#proposal-creation)
  - [Voting](#voting)
  - [Proposal Finalization and Execution](#proposal-finalization-and-execution)
  - [Governance Parameter Updates](#governance-parameter-updates)
- [Error Codes](#error-codes)
- [Installation](#installation)
- [Running Tests](#running-tests)
- [Deployment](#deployment)
- [Security Considerations](#security-considerations)

---

## Features

- **Three proposal types** — Policy, Bylaw Amendment, and Strategic Mandate, each representing a distinct class of organizational document.
- **Weighted voting** — Each member carries a configurable voting-power value, enabling representative or stake-weighted governance models.
- **Quorum and approval thresholds** — Configurable in basis points. A proposal must clear both a participation quorum and an approval majority before it can pass.
- **Timelock execution** — Passed proposals are held in a configurable delay period before they can be executed, providing a window to review or cancel prior to taking effect.
- **On-chain document ratification** — Upon execution, the proposal's IPFS or SHA-256 content hash is recorded in the `ratified-documents` map along with an auto-incremented version number and ratification block height.
- **Charter version tracking** — Every executed bylaw amendment increments a global `charter-version` counter, giving a canonical version history of the organizational charter.
- **Supersession and amendment references** — Proposals can reference a prior proposal they supersede or a proposal they amend, maintaining an auditable chain of document lineage.
- **Council role** — A privileged council tier can be granted to principals by the contract owner. Council members share most administrative capabilities without requiring full contract ownership.
- **Cancellation** — The original proposer, any council member, or the contract owner may cancel an active proposal.
- **Live evaluation** — `evaluate-proposal` returns real-time participation and approval percentages for any proposal without requiring finalization.

---

## Architecture Overview

```
CharterDAO
├── Member Registry        (members map)
├── Council Registry       (council-members map)
├── Proposals              (proposals map)
├── Vote Records           (votes map)
├── Ratified Documents     (ratified-documents map)
└── Document Versions      (document-versions map)
```

**Roles**

| Role | Description |
|---|---|
| Contract Owner | The `tx-sender` at deployment. Has full administrative authority including adding/removing council members and updating the DAO name. |
| Council Member | Added by the contract owner. Can manage members, create proposals, vote, finalize, execute, and update governance parameters. |
| Member | Added by the contract owner or council. Must be active to create proposals and cast votes. |

---

## Governance Parameters

All thresholds are expressed in **basis points** (1 basis point = 0.01%). Block estimates assume approximately 144 Stacks blocks per day.

| Parameter | Default | Default (human) | Description |
|---|---|---|---|
| `voting-period` | `1440` blocks | ~10 days | Duration of the voting window for each proposal. |
| `quorum-threshold` | `3000` bp | 30.00% | Minimum participation (votes cast / total voting power) required for a valid result. |
| `approval-threshold` | `5001` bp | 50.01% | Minimum share of FOR votes (votes-for / total-votes-cast) required for a proposal to pass. |
| `timelock-period` | `288` blocks | ~2 days | Delay between a proposal passing and becoming eligible for execution. |

---

## Proposal Lifecycle

```
[Created] --> STATUS-ACTIVE
                  |
         voting-period elapses
                  |
         finalize-proposal called
                  |
        +---------+---------+
        |                   |
   quorum + approval    quorum or approval
      both met              not met
        |                   |
  STATUS-PASSED       STATUS-REJECTED
        |
  timelock-period elapses
        |
  execute-proposal called
        |
  STATUS-EXECUTED
  (ratified-documents updated)

At any point while ACTIVE:
  cancel-proposal --> STATUS-CANCELLED
```

---

## Contract Reference

### Read-Only Functions

---

#### `get-dao-info`

Returns the current state of all DAO-level configuration variables.

**Parameters:** None

**Returns:**
```clarity
{
  name:               (string-ascii 64),
  charter-version:    uint,
  proposal-count:     uint,
  total-voting-power: uint,
  voting-period:      uint,
  quorum-threshold:   uint,
  approval-threshold: uint,
  timelock-period:    uint
}
```

---

#### `get-member`

Returns the full member record for a given principal, or `none` if not registered.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `addr` | `principal` | The principal to look up. |

**Returns:** `(optional { voting-power: uint, joined-at: uint, is-active: bool, proposals-made: uint })`

---

#### `get-proposal`

Returns the full proposal record for a given proposal ID, or `none` if not found.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `proposal-id` | `uint` | The proposal identifier. |

**Returns:** `(optional { ... })` — the full proposal tuple as stored in the `proposals` map.

---

#### `get-vote`

Returns the vote record cast by a specific voter on a specific proposal.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `proposal-id` | `uint` | The proposal identifier. |
| `voter` | `principal` | The voter principal. |

**Returns:** `(optional { vote-option: uint, voting-power: uint, cast-at: uint })`

---

#### `get-ratified-document`

Returns the current ratified document entry for a given document type and key.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `doc-type` | `uint` | Document type: `1` = Policy, `2` = Bylaw, `3` = Mandate. |
| `doc-key` | `(string-ascii 64)` | An application-defined key that identifies the document slot (e.g., `"code-of-conduct"` or `"article-ii"`). |

**Returns:** `(optional { proposal-id: uint, content-hash: (string-ascii 64), ratified-at: uint, version: uint })`

---

#### `is-member`

Returns `true` if the given principal is a currently active member.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `addr` | `principal` | The principal to check. |

**Returns:** `bool`

---

#### `is-council`

Returns `true` if the given principal is a registered council member.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `addr` | `principal` | The principal to check. |

**Returns:** `bool`

---

#### `evaluate-proposal`

Computes live governance metrics for a proposal. Can be called at any time, including while voting is still open.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `proposal-id` | `uint` | The proposal identifier. |

**Returns:**
```clarity
{
  proposal-id:      uint,
  quorum-met:       bool,
  approval-met:     bool,
  participation-bp: uint,   ;; basis points of total power that voted
  approval-rate-bp: uint,   ;; basis points of cast votes that are FOR
  votes-for:        uint,
  votes-against:    uint,
  votes-abstain:    uint,
  total-cast:       uint,
  total-power:      uint
}
```

---

#### `get-proposal-status-label`

Returns a human-readable string label for a proposal's current status.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `proposal-id` | `uint` | The proposal identifier. |

**Returns:** `(string-ascii 10)` — one of `"active"`, `"passed"`, `"rejected"`, `"cancelled"`, `"executed"`, `"unknown"`, or `"not-found"`.

---

### Member Management

---

#### `add-member`

Registers a new member and assigns their voting power. Callable by the contract owner or any council member.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `new-member` | `principal` | The principal to register. |
| `voting-power` | `uint` | The weight assigned to this member's votes. Must be greater than `0`. |

**Returns:** `(response true uint)`

**Authorization:** Contract owner or council member.

---

#### `deactivate-member`

Marks a member as inactive, stripping their voting rights and subtracting their power from `total-voting-power`. Historical data (proposals made, prior votes) is preserved.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `target` | `principal` | The member to deactivate. |

**Returns:** `(response true uint)`

**Authorization:** Contract owner or council member.

---

#### `reactivate-member`

Restores an inactive member to active status, re-adding their voting power to the total.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `target` | `principal` | The member to reactivate. |

**Returns:** `(response true uint)`

**Authorization:** Contract owner or council member.

---

#### `update-voting-power`

Changes the voting weight of an existing member. The `total-voting-power` variable is adjusted by the delta. Only affects the total if the member is currently active.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `target` | `principal` | The member whose weight is being updated. |
| `new-power` | `uint` | The new voting power. Must be greater than `0`. |

**Returns:** `(response true uint)`

**Authorization:** Contract owner or council member.

---

#### `add-council-member`

Grants council status to a principal. The principal does not need to be a voting member to hold a council role.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `new-council` | `principal` | The principal to add to the council. |

**Returns:** `(response true uint)`

**Authorization:** Contract owner only.

---

#### `remove-council-member`

Revokes council status from a principal.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `target` | `principal` | The principal to remove from the council. |

**Returns:** `(response true uint)`

**Authorization:** Contract owner only.

---

### Proposal Creation

All proposal creation functions require the caller to be an active member. The content hash should be the IPFS CID or SHA-256 hash of the full document stored off-chain.

---

#### `propose-policy`

Creates a new organizational policy proposal.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `title` | `(string-ascii 128)` | Short title for the proposal. Must be non-empty. |
| `description` | `(string-ascii 256)` | Plain-text summary of the proposal's purpose. |
| `content-hash` | `(string-ascii 64)` | IPFS CID or SHA-256 hash of the full policy document. Must be non-empty. |
| `supersedes` | `(optional uint)` | The proposal ID of a prior policy this replaces, or `none`. |

**Returns:** `(response uint uint)` — the new proposal ID on success.

---

#### `propose-bylaw-amendment`

Creates a new bylaw amendment proposal. A successfully executed bylaw amendment increments the global `charter-version` counter.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `title` | `(string-ascii 128)` | Short title for the amendment. Must be non-empty. |
| `description` | `(string-ascii 256)` | Plain-text summary of what is being amended and why. |
| `content-hash` | `(string-ascii 64)` | IPFS CID or SHA-256 hash of the full amended bylaw document. Must be non-empty. |
| `amendment-of` | `(optional uint)` | The proposal ID of the bylaw proposal this amends, or `none`. |

**Returns:** `(response uint uint)` — the new proposal ID on success.

---

#### `propose-mandate`

Creates a new strategic mandate ratification proposal.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `title` | `(string-ascii 128)` | Short title for the mandate. Must be non-empty. |
| `description` | `(string-ascii 256)` | Plain-text summary of the strategic mandate. |
| `content-hash` | `(string-ascii 64)` | IPFS CID or SHA-256 hash of the full mandate document. Must be non-empty. |
| `supersedes` | `(optional uint)` | The proposal ID of a prior mandate this replaces, or `none`. |

**Returns:** `(response uint uint)` — the new proposal ID on success.

---

### Voting

---

#### `cast-vote`

Records the caller's vote on an active proposal. Each member may vote only once per proposal. Votes are weighted by the member's `voting-power` at the time of casting.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `proposal-id` | `uint` | The proposal to vote on. |
| `vote-option` | `uint` | `1` = FOR, `2` = AGAINST, `3` = ABSTAIN. |

**Returns:** `(response true uint)`

**Preconditions:**
- Caller must be an active member with non-zero voting power.
- The proposal must have `STATUS-ACTIVE`.
- The current block height must be less than or equal to the proposal's `end-block`.
- The caller must not have already voted on this proposal.

---

### Proposal Finalization and Execution

---

#### `finalize-proposal`

Tallies the vote results after the voting period has ended. Sets the proposal status to either `STATUS-PASSED` (with a timelock delay set) or `STATUS-REJECTED`. Can be called by anyone once the voting period has elapsed.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `proposal-id` | `uint` | The proposal to finalize. |

**Returns:** `(response bool uint)` — `true` if the proposal passed, `false` if rejected.

**Preconditions:**
- The proposal must have `STATUS-ACTIVE`.
- The current block height must be strictly greater than the proposal's `end-block`.

---

#### `execute-proposal`

Executes a passed proposal after the timelock period has expired. Records the ratified document in the `ratified-documents` map, marks the proposal as `STATUS-EXECUTED`, and increments the `charter-version` if the proposal type is a bylaw amendment.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `proposal-id` | `uint` | The proposal to execute. |
| `doc-key` | `(string-ascii 64)` | The application-defined key identifying the document slot to update (e.g., `"code-of-conduct"`, `"article-iii"`). |

**Returns:** `(response uint uint)` — the new document version number on success.

**Preconditions:**
- Caller must be an active member or a council member.
- The proposal must have `STATUS-PASSED`.
- The current block height must be strictly greater than the proposal's `execution-delay`.
- The proposal must not have been previously executed (`executed-at` must be `0`).

---

#### `cancel-proposal`

Cancels an active proposal, setting its status to `STATUS-CANCELLED`. Cancelled proposals cannot be finalized or executed.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `proposal-id` | `uint` | The proposal to cancel. |

**Returns:** `(response true uint)`

**Authorization:** The original proposer, any council member, or the contract owner.

**Preconditions:**
- The proposal must have `STATUS-ACTIVE`.

---

### Governance Parameter Updates

All governance parameter updates require the contract owner or a council member.

---

#### `set-voting-period`

Updates the number of blocks a proposal's voting window remains open.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `new-period` | `uint` | New voting period in blocks. Must be greater than `0`. |

**Returns:** `(response true uint)`

---

#### `set-quorum-threshold`

Updates the minimum participation threshold required for a vote to be valid.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `new-threshold` | `uint` | New quorum threshold in basis points (1–10000). |

**Returns:** `(response true uint)`

---

#### `set-approval-threshold`

Updates the minimum FOR-vote share required for a proposal to pass. Must remain above a simple majority (greater than `5000` basis points).

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `new-threshold` | `uint` | New approval threshold in basis points (5001–10000). |

**Returns:** `(response true uint)`

---

#### `set-timelock-period`

Updates the number of blocks that must elapse between a proposal passing and becoming eligible for execution.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `new-period` | `uint` | New timelock period in blocks. |

**Returns:** `(response true uint)`

---

#### `set-dao-name`

Updates the display name of the DAO stored on-chain.

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `new-name` | `(string-ascii 64)` | The new DAO name. Must be non-empty. |

**Returns:** `(response true uint)`

**Authorization:** Contract owner only.

---

## Error Codes

| Constant | Code | Description |
|---|---|---|
| `ERR-NOT-AUTHORIZED` | `u100` | Caller lacks the required role for this action. |
| `ERR-NOT-MEMBER` | `u101` | Caller or target is not a registered active member. |
| `ERR-ALREADY-MEMBER` | `u102` | Target principal is already a registered member. |
| `ERR-INVALID-PROPOSAL-TYPE` | `u103` | The supplied proposal type is not one of the three valid values. |
| `ERR-PROPOSAL-NOT-FOUND` | `u104` | No proposal exists with the given ID. |
| `ERR-VOTING-CLOSED` | `u105` | The voting window for this proposal has ended. |
| `ERR-VOTING-OPEN` | `u106` | The voting window is still open; finalization is not yet permitted. |
| `ERR-ALREADY-VOTED` | `u107` | The caller has already cast a vote on this proposal. |
| `ERR-INVALID-VOTE` | `u108` | The supplied vote option is not `1`, `2`, or `3`. |
| `ERR-QUORUM-NOT-MET` | `u109` | Participation did not reach the quorum threshold. |
| `ERR-PROPOSAL-NOT-PASSED` | `u110` | The proposal has not reached `STATUS-PASSED`. |
| `ERR-TIMELOCK-ACTIVE` | `u111` | The timelock period has not yet elapsed. |
| `ERR-ALREADY-EXECUTED` | `u112` | The proposal has already been executed. |
| `ERR-PROPOSAL-CANCELLED` | `u113` | The proposal has been cancelled and cannot be acted upon. |
| `ERR-EMPTY-TITLE` | `u114` | The proposal title string is empty. |
| `ERR-EMPTY-CONTENT-HASH` | `u115` | The content hash string is empty. |
| `ERR-ZERO-VOTING-POWER` | `u116` | Voting power must be greater than zero. |
| `ERR-INVALID-PARAMETER` | `u117` | A governance parameter value is outside the permitted range. |
| `ERR-PROPOSAL-NOT-ACTIVE` | `u118` | The proposal is not in `STATUS-ACTIVE` state. |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for JavaScript/TypeScript test helpers, optional)
- [Git](https://git-scm.com/)

### Install Clarinet

**macOS (Homebrew)**
```bash
brew install clarinet
```

**Linux / macOS (direct binary)**
```bash
curl -L https://github.com/hirosystems/clarinet/releases/latest/download/clarinet-linux-x64-glibc.tar.gz | tar xz
sudo mv clarinet /usr/local/bin
```

**Windows**

Download the latest `.msi` installer from the [Clarinet releases page](https://github.com/hirosystems/clarinet/releases).

Verify the installation:
```bash
clarinet --version
```

### Clone and Set Up the Project

```bash
git clone https://github.com/your-org/charter-dao.git
cd charter-dao
```

If you are starting from scratch inside an existing Clarinet project, create the contract file at the expected path:

```bash
clarinet new charter-dao          # creates a new Clarinet project
cd charter-dao
clarinet contract new charter-dao # scaffolds contracts/charter-dao.clar
```

Copy the contract source into `contracts/charter-dao.clar`.

---

## Running Tests

Clarinet ships with an integrated testing console and a unit-test framework.

### Interactive Console

Launch a REPL session with the contract pre-deployed to a local simnet:

```bash
clarinet console
```

Inside the console you can call any public function directly:

```clarity
;; Add the deployer as a member with voting power 100
(contract-call? .charter-dao add-member tx-sender u100)

;; Create a policy proposal
(contract-call? .charter-dao propose-policy
  "Remote Work Policy v1"
  "Establishes rules for remote and hybrid work arrangements."
  "bafybeigdyrzt5sfp7udm7hu76uh7y26nf3efuylqabf3oclgtqy55fbzdi"
  none)

;; Cast a FOR vote on proposal 1
(contract-call? .charter-dao cast-vote u1 u1)

;; Check live evaluation
(contract-call? .charter-dao evaluate-proposal u1)
```

### Automated Unit Tests

Write unit tests in `tests/charter-dao_test.ts` (Deno/Vitest) using the Clarinet SDK:

```bash
clarinet test
```

To run a specific test file:

```bash
clarinet test tests/charter-dao_test.ts
```

### Check for Syntax and Analysis Errors

```bash
clarinet check
```

---

## Deployment

### Testnet Deployment

1. **Configure your deployer account.** Add a funded testnet private key to `~/.clarinet/mainnet.toml` or use the Stacks CLI to generate a wallet:

```bash
stx make_keychain -t
```

Fund the resulting testnet address using the [Stacks testnet faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

2. **Update `Clarinet.toml`** to include the contract:

```toml
[contracts.charter-dao]
path = "contracts/charter-dao.clar"
```

3. **Deploy to testnet** using the Stacks CLI or the Hiro Platform:

```bash
clarinet deployments generate --testnet
clarinet deployments apply -p deployments/testnet.yaml
```

Alternatively, use the `stacks-cli`:

```bash
stx deploy_contract contracts/charter-dao.clar charter-dao 2000 0 <private_key> -t
```

### Mainnet Deployment

1. Ensure your deployer account holds enough STX to cover transaction fees (deployment of a contract this size typically costs between 1–5 STX in fees).

2. Generate and review the deployment plan:

```bash
clarinet deployments generate --mainnet
```

3. Review the generated plan at `deployments/mainnet.yaml`, then apply it:

```bash
clarinet deployments apply -p deployments/mainnet.yaml
```

4. Confirm the deployment by looking up the contract on the [Stacks Explorer](https://explorer.hiro.so).

### Post-Deployment Setup

After deployment, the contract owner should perform the following initialization steps in order:

**Step 1 — Add founding council members**

```clarity
(contract-call? .charter-dao add-council-member 'SP_COUNCIL_MEMBER_1)
(contract-call? .charter-dao add-council-member 'SP_COUNCIL_MEMBER_2)
```

**Step 2 — Register founding members with voting weights**

```clarity
(contract-call? .charter-dao add-member 'SP_MEMBER_1 u100)
(contract-call? .charter-dao add-member 'SP_MEMBER_2 u75)
(contract-call? .charter-dao add-member 'SP_MEMBER_3 u50)
```

**Step 3 — Optionally adjust governance parameters**

```clarity
;; Set a 14-day voting period (~2016 blocks)
(contract-call? .charter-dao set-voting-period u2016)

;; Require 40% quorum (4000 basis points)
(contract-call? .charter-dao set-quorum-threshold u4000)

;; Require 66.67% approval (6667 basis points)
(contract-call? .charter-dao set-approval-threshold u6667)

;; Set a 3-day timelock (~432 blocks)
(contract-call? .charter-dao set-timelock-period u432)
```

**Step 4 — Update the DAO name if desired**

```clarity
(contract-call? .charter-dao set-dao-name "Acme Governance DAO")
```

---

## Security Considerations

- **Contract owner key custody.** The `CONTRACT-OWNER` is fixed at deploy time to the deployer's `tx-sender`. This key controls council management and the DAO name. Secure it with a multisig or hardware wallet.
- **Content hash integrity.** The contract stores only a hash of the governing document, not the document itself. It is the responsibility of the organization to maintain the off-chain document in a content-addressed storage system (IPFS recommended) and to verify the hash before executing a proposal.
- **Voting power centralization.** Because voting power is assigned by the owner/council rather than derived from a token, the integrity of the member registry depends entirely on the trustworthiness of those roles.
- **No vote delegation.** Voting power cannot be delegated to another principal. Inactive members automatically lose their voting influence when deactivated.
- **Finalization is permissionless.** Any principal may call `finalize-proposal` after the voting period ends. This is intentional to prevent griefing by omission but means organizations should monitor for premature or adversarial finalization attempts.
- **Timelock bypass.** The timelock can be set to `0` by a council member or owner, effectively removing the execution delay. Review this parameter carefully before mainnet deployment.
- **Integer arithmetic.** All percentage calculations use basis-point integer arithmetic. Rounding errors of one basis point are possible near threshold boundaries. The default `approval-threshold` of `5001` is deliberately set one basis point above 50% to avoid exact-tie ambiguity.