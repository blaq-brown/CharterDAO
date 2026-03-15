;; CharterDAO - Organizational Policy Approval, Bylaw Amendments, and Strategic-Mandate Ratification
;; Handles on-chain governance for organizational documents and mandates

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Proposal types
(define-constant PROPOSAL-TYPE-POLICY      u1)
(define-constant PROPOSAL-TYPE-BYLAW       u2)
(define-constant PROPOSAL-TYPE-MANDATE     u3)

;; Proposal statuses
(define-constant STATUS-ACTIVE             u1)
(define-constant STATUS-PASSED             u2)
(define-constant STATUS-REJECTED           u3)
(define-constant STATUS-CANCELLED          u4)
(define-constant STATUS-EXECUTED           u5)

;; Vote options
(define-constant VOTE-FOR                  u1)
(define-constant VOTE-AGAINST              u2)
(define-constant VOTE-ABSTAIN              u3)

;; Governance parameters (defaults)
(define-constant DEFAULT-VOTING-PERIOD     u1440)  ;; ~10 days in blocks (144 blocks/day)
(define-constant DEFAULT-QUORUM-THRESHOLD  u3000)  ;; 30.00% in basis points
(define-constant DEFAULT-APPROVAL-THRESHOLD u5001) ;; 50.01% in basis points
(define-constant DEFAULT-TIMELOCK-PERIOD   u288)   ;; ~2 days in blocks
(define-constant BASIS-POINTS              u10000)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED        (err u100))
(define-constant ERR-NOT-MEMBER            (err u101))
(define-constant ERR-ALREADY-MEMBER        (err u102))
(define-constant ERR-INVALID-PROPOSAL-TYPE (err u103))
(define-constant ERR-PROPOSAL-NOT-FOUND    (err u104))
(define-constant ERR-VOTING-CLOSED         (err u105))
(define-constant ERR-VOTING-OPEN           (err u106))
(define-constant ERR-ALREADY-VOTED         (err u107))
(define-constant ERR-INVALID-VOTE          (err u108))
(define-constant ERR-QUORUM-NOT-MET        (err u109))
(define-constant ERR-PROPOSAL-NOT-PASSED   (err u110))
(define-constant ERR-TIMELOCK-ACTIVE       (err u111))
(define-constant ERR-ALREADY-EXECUTED      (err u112))
(define-constant ERR-PROPOSAL-CANCELLED    (err u113))
(define-constant ERR-EMPTY-TITLE           (err u114))
(define-constant ERR-EMPTY-CONTENT-HASH    (err u115))
(define-constant ERR-ZERO-VOTING-POWER     (err u116))
(define-constant ERR-INVALID-PARAMETER     (err u117))
(define-constant ERR-PROPOSAL-NOT-ACTIVE   (err u118))

;; ============================================================
;; DATA VARIABLES
;; ============================================================

(define-data-var proposal-counter uint u0)
(define-data-var total-voting-power uint u0)
(define-data-var voting-period uint DEFAULT-VOTING-PERIOD)
(define-data-var quorum-threshold uint DEFAULT-QUORUM-THRESHOLD)
(define-data-var approval-threshold uint DEFAULT-APPROVAL-THRESHOLD)
(define-data-var timelock-period uint DEFAULT-TIMELOCK-PERIOD)
(define-data-var dao-name (string-ascii 64) "CharterDAO")
(define-data-var charter-version uint u1)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Member registry
(define-map members
  { member: principal }
  {
    voting-power:   uint,
    joined-at:      uint,
    is-active:      bool,
    proposals-made: uint
  }
)

;; Proposal storage
(define-map proposals
  { proposal-id: uint }
  {
    proposer:          principal,
    proposal-type:     uint,
    title:             (string-ascii 128),
    content-hash:      (string-ascii 64),   ;; IPFS or SHA-256 hash of full document
    description:       (string-ascii 256),
    status:            uint,
    votes-for:         uint,
    votes-against:     uint,
    votes-abstain:     uint,
    total-votes-cast:  uint,
    start-block:       uint,
    end-block:         uint,
    execution-delay:   uint,               ;; block at which timelock expires
    executed-at:       uint,
    created-at:        uint,
    supersedes:        (optional uint),    ;; prior proposal-id this replaces
    amendment-of:      (optional uint)     ;; proposal-id this amends
  }
)

;; Vote records - prevent double voting
(define-map votes
  { proposal-id: uint, voter: principal }
  {
    vote-option:  uint,
    voting-power: uint,
    cast-at:      uint
  }
)

;; Ratified charter documents (latest approved per type + reference key)
(define-map ratified-documents
  { doc-type: uint, doc-key: (string-ascii 64) }
  {
    proposal-id:  uint,
    content-hash: (string-ascii 64),
    ratified-at:  uint,
    version:      uint
  }
)

;; Document version counters
(define-map document-versions
  { doc-type: uint, doc-key: (string-ascii 64) }
  { version: uint }
)

;; Council / admin list for privileged operations
(define-map council-members
  { member: principal }
  { added-at: uint, added-by: principal }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-council-member (addr principal))
  (is-some (map-get? council-members { member: addr }))
)

(define-private (is-active-member (addr principal))
  (match (map-get? members { member: addr })
    m (get is-active m)
    false
  )
)

(define-private (get-voting-power (addr principal))
  (match (map-get? members { member: addr })
    m (if (get is-active m) (get voting-power m) u0)
    u0
  )
)

(define-private (proposal-exists (proposal-id uint))
  (is-some (map-get? proposals { proposal-id: proposal-id }))
)

(define-private (is-valid-proposal-type (pt uint))
  (or (is-eq pt PROPOSAL-TYPE-POLICY)
      (or (is-eq pt PROPOSAL-TYPE-BYLAW)
          (is-eq pt PROPOSAL-TYPE-MANDATE)))
)

(define-private (is-valid-vote-option (v uint))
  (or (is-eq v VOTE-FOR)
      (or (is-eq v VOTE-AGAINST)
          (is-eq v VOTE-ABSTAIN)))
)

;; Compute percentage in basis points: (numerator * 10000) / denominator
(define-private (basis-points-of (numerator uint) (denominator uint))
  (if (is-eq denominator u0)
    u0
    (/ (* numerator BASIS-POINTS) denominator)
  )
)

(define-private (next-proposal-id)
  (let ((current (var-get proposal-counter)))
    (var-set proposal-counter (+ current u1))
    (+ current u1)
  )
)

(define-private (next-document-version (doc-type uint) (doc-key (string-ascii 64)))
  (let ((current (default-to { version: u0 }
                   (map-get? document-versions { doc-type: doc-type, doc-key: doc-key }))))
    (let ((new-version (+ (get version current) u1)))
      (map-set document-versions
        { doc-type: doc-type, doc-key: doc-key }
        { version: new-version }
      )
      new-version
    )
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

(define-read-only (get-dao-info)
  {
    name:               (var-get dao-name),
    charter-version:    (var-get charter-version),
    proposal-count:     (var-get proposal-counter),
    total-voting-power: (var-get total-voting-power),
    voting-period:      (var-get voting-period),
    quorum-threshold:   (var-get quorum-threshold),
    approval-threshold: (var-get approval-threshold),
    timelock-period:    (var-get timelock-period)
  }
)

(define-read-only (get-member (addr principal))
  (map-get? members { member: addr })
)

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-ratified-document (doc-type uint) (doc-key (string-ascii 64)))
  (map-get? ratified-documents { doc-type: doc-type, doc-key: doc-key })
)

(define-read-only (is-member (addr principal))
  (is-active-member addr)
)

(define-read-only (is-council (addr principal))
  (is-council-member addr)
)

;; Evaluate whether a proposal currently passes based on live vote tallies
(define-read-only (evaluate-proposal (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    p (let (
        (total-power  (var-get total-voting-power))
        (votes-for    (get votes-for p))
        (total-cast   (get total-votes-cast p))
        (quorum-bp    (var-get quorum-threshold))
        (approval-bp  (var-get approval-threshold))
        (participation (basis-points-of total-cast total-power))
        (approval-rate (basis-points-of votes-for total-cast))
      )
      {
        proposal-id:      proposal-id,
        quorum-met:       (>= participation quorum-bp),
        approval-met:     (>= approval-rate approval-bp),
        participation-bp: participation,
        approval-rate-bp: approval-rate,
        votes-for:        votes-for,
        votes-against:    (get votes-against p),
        votes-abstain:    (get votes-abstain p),
        total-cast:       total-cast,
        total-power:      total-power
      }
    )
    {
      proposal-id:      proposal-id,
      quorum-met:       false,
      approval-met:     false,
      participation-bp: u0,
      approval-rate-bp: u0,
      votes-for:        u0,
      votes-against:    u0,
      votes-abstain:    u0,
      total-cast:       u0,
      total-power:      u0
    }
  )
)

(define-read-only (get-proposal-status-label (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    p (let ((s (get status p)))
        (if (is-eq s STATUS-ACTIVE)    "active"
        (if (is-eq s STATUS-PASSED)    "passed"
        (if (is-eq s STATUS-REJECTED)  "rejected"
        (if (is-eq s STATUS-CANCELLED) "cancelled"
        (if (is-eq s STATUS-EXECUTED)  "executed"
          "unknown")))))
      )
    "not-found"
  )
)

;; ============================================================
;; MEMBER MANAGEMENT
;; ============================================================

;; Contract owner or council adds a new member with voting power
(define-public (add-member (new-member principal) (voting-power uint))
  (begin
    (asserts! (or (is-contract-owner) (is-council-member tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? members { member: new-member })) ERR-ALREADY-MEMBER)
    (asserts! (> voting-power u0) ERR-ZERO-VOTING-POWER)
    (map-set members
      { member: new-member }
      {
        voting-power:   voting-power,
        joined-at:      stacks-block-height,
        is-active:      true,
        proposals-made: u0
      }
    )
    (var-set total-voting-power (+ (var-get total-voting-power) voting-power))
    (ok true)
  )
)

;; Deactivate a member (preserves history but removes voting rights)
(define-public (deactivate-member (target principal))
  (begin
    (asserts! (or (is-contract-owner) (is-council-member tx-sender)) ERR-NOT-AUTHORIZED)
    (match (map-get? members { member: target })
      m (begin
          (asserts! (get is-active m) ERR-NOT-MEMBER)
          (map-set members
            { member: target }
            (merge m { is-active: false })
          )
          (var-set total-voting-power
            (- (var-get total-voting-power) (get voting-power m)))
          (ok true)
        )
      ERR-NOT-MEMBER
    )
  )
)

;; Reactivate a previously deactivated member
(define-public (reactivate-member (target principal))
  (begin
    (asserts! (or (is-contract-owner) (is-council-member tx-sender)) ERR-NOT-AUTHORIZED)
    (match (map-get? members { member: target })
      m (begin
          (asserts! (not (get is-active m)) ERR-ALREADY-MEMBER)
          (map-set members
            { member: target }
            (merge m { is-active: true })
          )
          (var-set total-voting-power
            (+ (var-get total-voting-power) (get voting-power m)))
          (ok true)
        )
      ERR-NOT-MEMBER
    )
  )
)

;; Update a member's voting weight
(define-public (update-voting-power (target principal) (new-power uint))
  (begin
    (asserts! (or (is-contract-owner) (is-council-member tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (> new-power u0) ERR-ZERO-VOTING-POWER)
    (match (map-get? members { member: target })
      m (let (
          (old-power (get voting-power m))
          (active    (get is-active m))
        )
          (map-set members
            { member: target }
            (merge m { voting-power: new-power })
          )
          (if active
            (if (>= new-power old-power)
              (var-set total-voting-power
                (+ (var-get total-voting-power) (- new-power old-power)))
              (var-set total-voting-power
                (- (var-get total-voting-power) (- old-power new-power)))
            )
            true
          )
          (ok true)
        )
      ERR-NOT-MEMBER
    )
  )
)

;; Add a council member (privileged governance role)
(define-public (add-council-member (new-council principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set council-members
      { member: new-council }
      { added-at: stacks-block-height, added-by: tx-sender }
    )
    (ok true)
  )
)

;; Remove a council member
(define-public (remove-council-member (target principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-delete council-members { member: target })
    (ok true)
  )
)

;; ============================================================
;; PROPOSAL CREATION
;; ============================================================

;; Create a policy proposal (organizational rules and procedures)
(define-public (propose-policy
  (title        (string-ascii 128))
  (description  (string-ascii 256))
  (content-hash (string-ascii 64))
  (supersedes   (optional uint))
)
  (create-proposal
    PROPOSAL-TYPE-POLICY title description content-hash supersedes none)
)

;; Create a bylaw amendment proposal
(define-public (propose-bylaw-amendment
  (title        (string-ascii 128))
  (description  (string-ascii 256))
  (content-hash (string-ascii 64))
  (amendment-of (optional uint))
)
  (create-proposal
    PROPOSAL-TYPE-BYLAW title description content-hash none amendment-of)
)

;; Create a strategic mandate ratification proposal
(define-public (propose-mandate
  (title        (string-ascii 128))
  (description  (string-ascii 256))
  (content-hash (string-ascii 64))
  (supersedes   (optional uint))
)
  (create-proposal
    PROPOSAL-TYPE-MANDATE title description content-hash supersedes none)
)

;; Internal proposal creation
(define-private (create-proposal
  (proposal-type uint)
  (title         (string-ascii 128))
  (description   (string-ascii 256))
  (content-hash  (string-ascii 64))
  (supersedes    (optional uint))
  (amendment-of  (optional uint))
)
  (let (
    (proposer tx-sender)
    (vp (get-voting-power tx-sender))
  )
    (asserts! (is-active-member proposer) ERR-NOT-MEMBER)
    (asserts! (is-valid-proposal-type proposal-type) ERR-INVALID-PROPOSAL-TYPE)
    (asserts! (> (len title) u0) ERR-EMPTY-TITLE)
    (asserts! (> (len content-hash) u0) ERR-EMPTY-CONTENT-HASH)

    ;; Validate supersedes reference if provided
    (match supersedes
      sid (asserts! (proposal-exists sid) ERR-PROPOSAL-NOT-FOUND)
      true
    )
    ;; Validate amendment-of reference if provided
    (match amendment-of
      aid (asserts! (proposal-exists aid) ERR-PROPOSAL-NOT-FOUND)
      true
    )

    (let (
      (new-id    (next-proposal-id))
      (start-blk stacks-block-height)
      (end-blk   (+ stacks-block-height (var-get voting-period)))
    )
      (map-set proposals
        { proposal-id: new-id }
        {
          proposer:          proposer,
          proposal-type:     proposal-type,
          title:             title,
          content-hash:      content-hash,
          description:       description,
          status:            STATUS-ACTIVE,
          votes-for:         u0,
          votes-against:     u0,
          votes-abstain:     u0,
          total-votes-cast:  u0,
          start-block:       start-blk,
          end-block:         end-blk,
          execution-delay:   u0,
          executed-at:       u0,
          created-at:        stacks-block-height,
          supersedes:        supersedes,
          amendment-of:      amendment-of
        }
      )
      ;; Increment proposals-made for proposer
      (match (map-get? members { member: proposer })
        m (map-set members
            { member: proposer }
            (merge m { proposals-made: (+ (get proposals-made m) u1) })
          )
        true
      )
      (ok new-id)
    )
  )
)

;; ============================================================
;; VOTING
;; ============================================================

(define-public (cast-vote (proposal-id uint) (vote-option uint))
  (let (
    (voter tx-sender)
    (vp    (get-voting-power tx-sender))
  )
    (asserts! (is-active-member voter) ERR-NOT-MEMBER)
    (asserts! (> vp u0) ERR-ZERO-VOTING-POWER)
    (asserts! (is-valid-vote-option vote-option) ERR-INVALID-VOTE)
    (asserts! (is-none (map-get? votes { proposal-id: proposal-id, voter: voter })) ERR-ALREADY-VOTED)

    (match (map-get? proposals { proposal-id: proposal-id })
      p (begin
          (asserts! (is-eq (get status p) STATUS-ACTIVE) ERR-PROPOSAL-NOT-ACTIVE)
          (asserts! (<= stacks-block-height (get end-block p)) ERR-VOTING-CLOSED)

          ;; Record the vote
          (map-set votes
            { proposal-id: proposal-id, voter: voter }
            { vote-option: vote-option, voting-power: vp, cast-at: stacks-block-height }
          )

          ;; Update proposal tallies
          (map-set proposals
            { proposal-id: proposal-id }
            (merge p {
              votes-for:       (if (is-eq vote-option VOTE-FOR)
                                 (+ (get votes-for p) vp)
                                 (get votes-for p)),
              votes-against:   (if (is-eq vote-option VOTE-AGAINST)
                                 (+ (get votes-against p) vp)
                                 (get votes-against p)),
              votes-abstain:   (if (is-eq vote-option VOTE-ABSTAIN)
                                 (+ (get votes-abstain p) vp)
                                 (get votes-abstain p)),
              total-votes-cast: (+ (get total-votes-cast p) vp)
            })
          )
          (ok true)
        )
      ERR-PROPOSAL-NOT-FOUND
    )
  )
)

;; ============================================================
;; PROPOSAL FINALIZATION
;; ============================================================

;; After voting ends, tally results and set final status
(define-public (finalize-proposal (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    p (begin
        (asserts! (is-eq (get status p) STATUS-ACTIVE) ERR-PROPOSAL-NOT-ACTIVE)
        (asserts! (> stacks-block-height (get end-block p)) ERR-VOTING-OPEN)

        (let (
          (total-power   (var-get total-voting-power))
          (votes-for     (get votes-for p))
          (total-cast    (get total-votes-cast p))
          (quorum-bp     (var-get quorum-threshold))
          (approval-bp   (var-get approval-threshold))
          (participation (basis-points-of total-cast total-power))
          (approval-rate (if (> total-cast u0)
                           (basis-points-of votes-for total-cast)
                           u0))
          (quorum-met    (>= participation quorum-bp))
          (approval-met  (>= (if (> total-cast u0)
                               (basis-points-of votes-for total-cast)
                               u0)
                             approval-bp))
        )
          (if (and quorum-met approval-met)
            ;; Passed - set timelock delay
            (map-set proposals
              { proposal-id: proposal-id }
              (merge p {
                status:          STATUS-PASSED,
                execution-delay: (+ stacks-block-height (var-get timelock-period))
              })
            )
            ;; Failed
            (map-set proposals
              { proposal-id: proposal-id }
              (merge p { status: STATUS-REJECTED })
            )
          )
          (ok (and quorum-met approval-met))
        )
      )
    ERR-PROPOSAL-NOT-FOUND
  )
)

;; Execute a passed proposal after timelock expires and ratify the document
(define-public (execute-proposal (proposal-id uint) (doc-key (string-ascii 64)))
  (begin
    (asserts! (or (is-active-member tx-sender) (is-council-member tx-sender)) ERR-NOT-MEMBER)
    (match (map-get? proposals { proposal-id: proposal-id })
      p (begin
          (asserts! (is-eq (get status p) STATUS-PASSED) ERR-PROPOSAL-NOT-PASSED)
          (asserts! (> stacks-block-height (get execution-delay p)) ERR-TIMELOCK-ACTIVE)
          (asserts! (is-eq (get executed-at p) u0) ERR-ALREADY-EXECUTED)

          (let (
            (doc-type (get proposal-type p))
            (new-ver  (next-document-version doc-type doc-key))
          )
            ;; Record ratified document
            (map-set ratified-documents
              { doc-type: doc-type, doc-key: doc-key }
              {
                proposal-id:  proposal-id,
                content-hash: (get content-hash p),
                ratified-at:  stacks-block-height,
                version:      new-ver
              }
            )
            ;; Mark proposal as executed
            (map-set proposals
              { proposal-id: proposal-id }
              (merge p {
                status:      STATUS-EXECUTED,
                executed-at: stacks-block-height
              })
            )
            ;; Bump charter version on bylaw amendments
            (if (is-eq doc-type PROPOSAL-TYPE-BYLAW)
              (var-set charter-version (+ (var-get charter-version) u1))
              true
            )
            (ok new-ver)
          )
        )
      ERR-PROPOSAL-NOT-FOUND
    )
  )
)

;; Cancel an active proposal (proposer or council only)
(define-public (cancel-proposal (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    p (begin
        (asserts!
          (or (is-eq tx-sender (get proposer p))
              (or (is-contract-owner) (is-council-member tx-sender)))
          ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status p) STATUS-ACTIVE) ERR-PROPOSAL-NOT-ACTIVE)
        (map-set proposals
          { proposal-id: proposal-id }
          (merge p { status: STATUS-CANCELLED })
        )
        (ok true)
      )
    ERR-PROPOSAL-NOT-FOUND
  )
)

;; ============================================================
;; GOVERNANCE PARAMETER UPDATES
;; ============================================================

;; Update voting period (in blocks)
(define-public (set-voting-period (new-period uint))
  (begin
    (asserts! (or (is-contract-owner) (is-council-member tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (> new-period u0) ERR-INVALID-PARAMETER)
    (var-set voting-period new-period)
    (ok true)
  )
)

;; Update quorum threshold in basis points (0-10000)
(define-public (set-quorum-threshold (new-threshold uint))
  (begin
    (asserts! (or (is-contract-owner) (is-council-member tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (and (> new-threshold u0) (<= new-threshold BASIS-POINTS)) ERR-INVALID-PARAMETER)
    (var-set quorum-threshold new-threshold)
    (ok true)
  )
)

;; Update approval threshold in basis points (must be majority: > 5000)
(define-public (set-approval-threshold (new-threshold uint))
  (begin
    (asserts! (or (is-contract-owner) (is-council-member tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (and (> new-threshold u5000) (<= new-threshold BASIS-POINTS)) ERR-INVALID-PARAMETER)
    (var-set approval-threshold new-threshold)
    (ok true)
  )
)

;; Update timelock period (in blocks)
(define-public (set-timelock-period (new-period uint))
  (begin
    (asserts! (or (is-contract-owner) (is-council-member tx-sender)) ERR-NOT-AUTHORIZED)
    (var-set timelock-period new-period)
    (ok true)
  )
)

;; Update DAO display name
(define-public (set-dao-name (new-name (string-ascii 64)))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (> (len new-name) u0) ERR-INVALID-PARAMETER)
    (var-set dao-name new-name)
    (ok true)
  )
)
