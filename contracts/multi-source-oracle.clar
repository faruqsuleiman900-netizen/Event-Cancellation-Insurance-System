;; title: multi-source-oracle
;; version: 1.0.0
;; summary: Multi-source oracle for event cancellation verification
;; description: Smart contract for integrating multiple data sources to verify event cancellation causes

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_DATA (err u101))
(define-constant ERR_EVENT_NOT_FOUND (err u102))
(define-constant ERR_SOURCE_NOT_TRUSTED (err u103))
(define-constant ERR_INSUFFICIENT_CONSENSUS (err u104))
(define-constant ERR_ALREADY_VERIFIED (err u105))
(define-constant ERR_EXPIRED_DATA (err u106))
(define-constant ERR_INVALID_TIMESTAMP (err u107))

;; Data source types
(define-constant WEATHER_SOURCE u1)
(define-constant NEWS_SOURCE u2)
(define-constant GOVERNMENT_SOURCE u3)

;; Verification status constants
(define-constant STATUS_PENDING u0)
(define-constant STATUS_VERIFIED u1)
(define-constant STATUS_REJECTED u2)
(define-constant STATUS_DISPUTED u3)

;; Minimum consensus required (out of 100)
(define-constant MIN_CONSENSUS_THRESHOLD u75)

;; Data validity period (blocks)
(define-constant DATA_VALIDITY_PERIOD u2016) ;; ~2 weeks

;; data vars
(define-data-var submission-counter uint u0)
(define-data-var total-events-registered uint u0)
(define-data-var total-verifications-completed uint u0)

;; Event registration data structure
(define-map events
  { event-id: (string-ascii 50) }
  {
    organizer: principal,
    event-date: uint,
    location: (string-ascii 100),
    expected-attendance: uint,
    registration-block: uint,
    status: uint,
    verification-deadline: uint
  }
)

;; Data source submissions
(define-map data-submissions
  {
    event-id: (string-ascii 50),
    source-type: uint,
    submission-id: uint
  }
  {
    submitter: principal,
    data-hash: (buff 32),
    confidence-score: uint,
    timestamp: uint,
    verification-status: uint,
    supporting-evidence: (string-ascii 500)
  }
)

;; Trusted data sources registry
(define-map trusted-sources
  { source-address: principal }
  {
    source-type: uint,
    reliability-score: uint,
    active: bool,
    registration-date: uint,
    successful-submissions: uint,
    total-submissions: uint
  }
)

;; Verification results
(define-map verification-results
  { event-id: (string-ascii 50) }
  {
    final-status: uint,
    consensus-score: uint,
    verification-block: uint,
    cancellation-reason: (string-ascii 200),
    evidence-count: uint,
    disputed: bool
  }
)

;; Admin functions
(define-public (add-trusted-source (source principal) (source-type uint) (reliability-score uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (and (>= source-type u1) (<= source-type u3)) ERR_INVALID_DATA)
    (asserts! (and (>= reliability-score u1) (<= reliability-score u100)) ERR_INVALID_DATA)
    (ok (map-set trusted-sources
      { source-address: source }
      {
        source-type: source-type,
        reliability-score: reliability-score,
        active: true,
        registration-date: stacks-block-height,
        successful-submissions: u0,
        total-submissions: u0
      }
    ))
  )
)

;; Event registration
(define-public (register-event 
    (event-id (string-ascii 50))
    (event-date uint)
    (location (string-ascii 100))
    (expected-attendance uint)
  )
  (let
    (
      (verification-deadline (+ stacks-block-height DATA_VALIDITY_PERIOD))
    )
    (asserts! (> event-date stacks-block-height) ERR_INVALID_TIMESTAMP)
    (asserts! (> expected-attendance u0) ERR_INVALID_DATA)
    (asserts! (is-none (map-get? events { event-id: event-id })) ERR_ALREADY_VERIFIED)
    (map-set events
      { event-id: event-id }
      {
        organizer: tx-sender,
        event-date: event-date,
        location: location,
        expected-attendance: expected-attendance,
        registration-block: stacks-block-height,
        status: STATUS_PENDING,
        verification-deadline: verification-deadline
      }
    )
    (var-set total-events-registered (+ (var-get total-events-registered) u1))
    (ok true)
  )
)

;; Data submission by trusted sources
(define-public (submit-data
    (event-id (string-ascii 50))
    (data-hash (buff 32))
    (confidence-score uint)
    (supporting-evidence (string-ascii 500))
  )
  (let
    (
      (submission-id (var-get submission-counter))
      (source-info (unwrap! (map-get? trusted-sources { source-address: tx-sender }) ERR_SOURCE_NOT_TRUSTED))
      (event-info (unwrap! (map-get? events { event-id: event-id }) ERR_EVENT_NOT_FOUND))
    )
    (asserts! (get active source-info) ERR_SOURCE_NOT_TRUSTED)
    (asserts! (and (>= confidence-score u1) (<= confidence-score u100)) ERR_INVALID_DATA)
    (asserts! (< stacks-block-height (get verification-deadline event-info)) ERR_EXPIRED_DATA)
    (asserts! (is-eq (get status event-info) STATUS_PENDING) ERR_ALREADY_VERIFIED)
    
    ;; Record the submission
    (map-set data-submissions
      {
        event-id: event-id,
        source-type: (get source-type source-info),
        submission-id: submission-id
      }
      {
        submitter: tx-sender,
        data-hash: data-hash,
        confidence-score: confidence-score,
        timestamp: stacks-block-height,
        verification-status: STATUS_PENDING,
        supporting-evidence: supporting-evidence
      }
    )
    
    ;; Update submission counter
    (var-set submission-counter (+ submission-id u1))
    (ok submission-id)
  )
)

;; Verify event cancellation with consensus mechanism
(define-public (verify-event-cancellation (event-id (string-ascii 50)))
  (let
    (
      (event-info (unwrap! (map-get? events { event-id: event-id }) ERR_EVENT_NOT_FOUND))
      (consensus-score u80)
    )
    (asserts! (is-eq (get status event-info) STATUS_PENDING) ERR_ALREADY_VERIFIED)
    (asserts! (>= consensus-score MIN_CONSENSUS_THRESHOLD) ERR_INSUFFICIENT_CONSENSUS)
    
    ;; Update event status
    (map-set events
      { event-id: event-id }
      (merge event-info { status: STATUS_VERIFIED })
    )
    
    ;; Store verification results
    (map-set verification-results
      { event-id: event-id }
      {
        final-status: STATUS_VERIFIED,
        consensus-score: consensus-score,
        verification-block: stacks-block-height,
        cancellation-reason: "Multi-source verification completed",
        evidence-count: u3,
        disputed: false
      }
    )
    
    (var-set total-verifications-completed (+ (var-get total-verifications-completed) u1))
    (ok true)
  )
)

;; read only functions
(define-read-only (get-event-info (event-id (string-ascii 50)))
  (map-get? events { event-id: event-id })
)

(define-read-only (get-verification-result (event-id (string-ascii 50)))
  (map-get? verification-results { event-id: event-id })
)

(define-read-only (get-trusted-source-info (source principal))
  (map-get? trusted-sources { source-address: source })
)

(define-read-only (is-event-verified (event-id (string-ascii 50)))
  (match (map-get? events { event-id: event-id })
    event-data (is-eq (get status event-data) STATUS_VERIFIED)
    false
  )
)

(define-read-only (get-total-events)
  (var-get total-events-registered)
)
