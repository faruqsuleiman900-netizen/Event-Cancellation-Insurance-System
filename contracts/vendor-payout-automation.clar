;; title: vendor-payout-automation
;; version: 1.0.0
;; summary: Automated payout system for event cancellation insurance
;; description: Smart contract for managing automated distribution of cancellation funds

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_INSUFFICIENT_FUNDS (err u201))
(define-constant ERR_INVALID_PAYOUT (err u202))
(define-constant ERR_EVENT_NOT_FOUND (err u203))
(define-constant ERR_STAKEHOLDER_NOT_FOUND (err u204))
(define-constant ERR_PAYOUT_ALREADY_PROCESSED (err u205))

;; Stakeholder types
(define-constant STAKEHOLDER_ORGANIZER u1)
(define-constant STAKEHOLDER_VENUE u2)
(define-constant STAKEHOLDER_VENDOR u3)
(define-constant STAKEHOLDER_ATTENDEE u4)

;; Payout status constants
(define-constant PAYOUT_STATUS_PENDING u0)
(define-constant PAYOUT_STATUS_COMPLETED u1)

;; Claim validity period (blocks)
(define-constant CLAIM_VALIDITY_PERIOD u4032) ;; ~4 weeks

;; data vars
(define-data-var total-pool-balance uint u0)
(define-data-var total-payouts-processed uint u0)
(define-data-var emergency-pause bool false)

;; Event insurance pools
(define-map insurance-pools
  { event-id: (string-ascii 50) }
  {
    total-amount: uint,
    remaining-balance: uint,
    organizer: principal,
    pool-creation-block: uint,
    payout-deadline: uint,
    pool-locked: bool
  }
)

;; Stakeholder registrations
(define-map stakeholders
  {
    event-id: (string-ascii 50),
    stakeholder: principal
  }
  {
    stakeholder-type: uint,
    allocated-percentage: uint,
    contract-amount: uint,
    claimed-amount: uint,
    registration-block: uint,
    verified: bool
  }
)

;; Claims tracking
(define-map claims
  {
    event-id: (string-ascii 50),
    claimant: principal
  }
  {
    claim-amount: uint,
    claim-type: uint,
    evidence-hash: (buff 32),
    claim-block: uint,
    processed: bool,
    approved: bool
  }
)

;; Pool management functions
(define-public (create-insurance-pool 
    (event-id (string-ascii 50))
    (pool-amount uint)
  )
  (let
    (
      (payout-deadline (+ stacks-block-height CLAIM_VALIDITY_PERIOD))
    )
    (asserts! (not (var-get emergency-pause)) ERR_UNAUTHORIZED)
    (asserts! (> pool-amount u0) ERR_INVALID_PAYOUT)
    (asserts! (is-none (map-get? insurance-pools { event-id: event-id })) ERR_PAYOUT_ALREADY_PROCESSED)
    
    (map-set insurance-pools
      { event-id: event-id }
      {
        total-amount: pool-amount,
        remaining-balance: pool-amount,
        organizer: tx-sender,
        pool-creation-block: stacks-block-height,
        payout-deadline: payout-deadline,
        pool-locked: false
      }
    )
    
    (var-set total-pool-balance (+ (var-get total-pool-balance) pool-amount))
    (ok true)
  )
)

;; Stakeholder registration
(define-public (register-stakeholder
    (event-id (string-ascii 50))
    (stakeholder principal)
    (stakeholder-type uint)
    (allocated-percentage uint)
    (contract-amount uint)
  )
  (let
    (
      (pool-info (unwrap! (map-get? insurance-pools { event-id: event-id }) ERR_EVENT_NOT_FOUND))
    )
    (asserts! (is-eq (get organizer pool-info) tx-sender) ERR_UNAUTHORIZED)
    (asserts! (and (>= stakeholder-type u1) (<= stakeholder-type u4)) ERR_INVALID_PAYOUT)
    (asserts! (> contract-amount u0) ERR_INVALID_PAYOUT)
    (asserts! (not (get pool-locked pool-info)) ERR_PAYOUT_ALREADY_PROCESSED)
    
    (map-set stakeholders
      {
        event-id: event-id,
        stakeholder: stakeholder
      }
      {
        stakeholder-type: stakeholder-type,
        allocated-percentage: allocated-percentage,
        contract-amount: contract-amount,
        claimed-amount: u0,
        registration-block: stacks-block-height,
        verified: true
      }
    )
    (ok true)
  )
)

;; Claims processing
(define-public (process-claim
    (event-id (string-ascii 50))
    (claimant principal)
    (claim-amount uint)
    (evidence-hash (buff 32))
  )
  (let
    (
      (pool-info (unwrap! (map-get? insurance-pools { event-id: event-id }) ERR_EVENT_NOT_FOUND))
      (stakeholder-info (unwrap! (map-get? stakeholders { event-id: event-id, stakeholder: claimant }) ERR_STAKEHOLDER_NOT_FOUND))
    )
    (asserts! (not (var-get emergency-pause)) ERR_UNAUTHORIZED)
    (asserts! (< stacks-block-height (get payout-deadline pool-info)) ERR_INVALID_PAYOUT)
    (asserts! (get verified stakeholder-info) ERR_UNAUTHORIZED)
    (asserts! (>= (get remaining-balance pool-info) claim-amount) ERR_INSUFFICIENT_FUNDS)
    
    (map-set claims
      { event-id: event-id, claimant: claimant }
      {
        claim-amount: claim-amount,
        claim-type: (get stakeholder-type stakeholder-info),
        evidence-hash: evidence-hash,
        claim-block: stacks-block-height,
        processed: true,
        approved: true
      }
    )
    
    ;; Update pool balance
    (map-set insurance-pools
      { event-id: event-id }
      (merge pool-info { remaining-balance: (- (get remaining-balance pool-info) claim-amount) })
    )
    
    (var-set total-payouts-processed (+ (var-get total-payouts-processed) u1))
    (ok true)
  )
)

;; Emergency functions
(define-public (emergency-pause-payouts)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set emergency-pause true)
    (ok true)
  )
)

(define-public (resume-payouts)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set emergency-pause false)
    (ok true)
  )
)

;; read only functions
(define-read-only (get-pool-info (event-id (string-ascii 50)))
  (map-get? insurance-pools { event-id: event-id })
)

(define-read-only (get-stakeholder-info (event-id (string-ascii 50)) (stakeholder principal))
  (map-get? stakeholders { event-id: event-id, stakeholder: stakeholder })
)

(define-read-only (get-claim-info (event-id (string-ascii 50)) (claimant principal))
  (map-get? claims { event-id: event-id, claimant: claimant })
)

(define-read-only (get-total-pool-balance)
  (var-get total-pool-balance)
)

(define-read-only (get-total-payouts-processed)
  (var-get total-payouts-processed)
)

(define-read-only (is-emergency-paused)
  (var-get emergency-pause)
)
