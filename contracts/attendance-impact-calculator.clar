;; title: attendance-impact-calculator
;; version: 1.0.0
;; summary: Dynamic payout calculator based on attendance impact analysis
;; description: Smart contract for calculating event cancellation payouts based on predicted vs actual attendance impact

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u300))
(define-constant ERR_INVALID_INPUT (err u301))
(define-constant ERR_EVENT_NOT_FOUND (err u302))
(define-constant ERR_PREDICTION_EXISTS (err u303))
(define-constant ERR_IMPACT_ALREADY_CALCULATED (err u304))
(define-constant ERR_INVALID_PERCENTAGE (err u306))

;; Impact severity levels
(define-constant IMPACT_MINIMAL u1)
(define-constant IMPACT_LOW u2)
(define-constant IMPACT_MODERATE u3)
(define-constant IMPACT_HIGH u4)
(define-constant IMPACT_SEVERE u5)

;; Event categories
(define-constant CATEGORY_OUTDOOR u1)
(define-constant CATEGORY_INDOOR u2)
(define-constant CATEGORY_HYBRID u3)
(define-constant CATEGORY_VIRTUAL u4)

;; Base multipliers for different impact levels
(define-constant BASE_MULTIPLIER_MINIMAL u10)
(define-constant BASE_MULTIPLIER_LOW u25)
(define-constant BASE_MULTIPLIER_MODERATE u50)
(define-constant BASE_MULTIPLIER_HIGH u75)
(define-constant BASE_MULTIPLIER_SEVERE u100)

;; data vars
(define-data-var total-calculations uint u0)
(define-data-var global-adjustment-factor uint u100)

;; Event predictions and actual data
(define-map event-predictions
  { event-id: (string-ascii 50) }
  {
    predicted-attendance: uint,
    predicted-revenue: uint,
    weather-factor: uint,
    seasonal-factor: uint,
    event-category: uint,
    prediction-block: uint,
    predictor: principal,
    confidence-level: uint
  }
)

;; Actual event outcomes (for cancelled/modified events)
(define-map event-outcomes
  { event-id: (string-ascii 50) }
  {
    actual-attendance: uint,
    actual-revenue: uint,
    cancellation-block: uint,
    cancellation-reason: (string-ascii 200),
    partial-event: bool,
    refund-percentage: uint,
    outcome-recorder: principal
  }
)

;; Impact calculations and results
(define-map impact-calculations
  { event-id: (string-ascii 50) }
  {
    attendance-impact-score: uint,
    revenue-impact-score: uint,
    final-impact-level: uint,
    calculation-block: uint,
    calculated-payout-multiplier: uint,
    calculation-confidence: uint
  }
)

;; Prediction functions
(define-public (submit-event-prediction
    (event-id (string-ascii 50))
    (predicted-attendance uint)
    (predicted-revenue uint)
    (weather-factor uint)
    (seasonal-factor uint)
    (event-category uint)
    (confidence-level uint)
  )
  (begin
    (asserts! (> predicted-attendance u0) ERR_INVALID_INPUT)
    (asserts! (> predicted-revenue u0) ERR_INVALID_INPUT)
    (asserts! (and (>= weather-factor u50) (<= weather-factor u150)) ERR_INVALID_PERCENTAGE)
    (asserts! (and (>= seasonal-factor u50) (<= seasonal-factor u150)) ERR_INVALID_PERCENTAGE)
    (asserts! (and (>= event-category u1) (<= event-category u4)) ERR_INVALID_INPUT)
    (asserts! (and (>= confidence-level u60) (<= confidence-level u100)) ERR_INVALID_PERCENTAGE)
    (asserts! (is-none (map-get? event-predictions { event-id: event-id })) ERR_PREDICTION_EXISTS)
    
    (map-set event-predictions
      { event-id: event-id }
      {
        predicted-attendance: predicted-attendance,
        predicted-revenue: predicted-revenue,
        weather-factor: weather-factor,
        seasonal-factor: seasonal-factor,
        event-category: event-category,
        prediction-block: stacks-block-height,
        predictor: tx-sender,
        confidence-level: confidence-level
      }
    )
    (ok true)
  )
)

(define-public (record-event-outcome
    (event-id (string-ascii 50))
    (actual-attendance uint)
    (actual-revenue uint)
    (cancellation-reason (string-ascii 200))
    (partial-event bool)
    (refund-percentage uint)
  )
  (let
    (
      (prediction-data (unwrap! (map-get? event-predictions { event-id: event-id }) ERR_EVENT_NOT_FOUND))
    )
    (asserts! (>= actual-attendance u0) ERR_INVALID_INPUT)
    (asserts! (>= actual-revenue u0) ERR_INVALID_INPUT)
    (asserts! (and (>= refund-percentage u0) (<= refund-percentage u100)) ERR_INVALID_PERCENTAGE)
    (asserts! (is-eq (get predictor prediction-data) tx-sender) ERR_UNAUTHORIZED)
    
    (map-set event-outcomes
      { event-id: event-id }
      {
        actual-attendance: actual-attendance,
        actual-revenue: actual-revenue,
        cancellation-block: stacks-block-height,
        cancellation-reason: cancellation-reason,
        partial-event: partial-event,
        refund-percentage: refund-percentage,
        outcome-recorder: tx-sender
      }
    )
    
    ;; Trigger impact calculation
    (try! (calculate-impact-score event-id))
    (ok true)
  )
)

;; Impact calculation functions
(define-public (calculate-impact-score (event-id (string-ascii 50)))
  (let
    (
      (prediction-data (unwrap! (map-get? event-predictions { event-id: event-id }) ERR_EVENT_NOT_FOUND))
      (outcome-data (unwrap! (map-get? event-outcomes { event-id: event-id }) ERR_EVENT_NOT_FOUND))
    )
    (asserts! (is-none (map-get? impact-calculations { event-id: event-id })) ERR_IMPACT_ALREADY_CALCULATED)
    
    (let
      (
        (attendance-impact (calculate-attendance-impact
          (get predicted-attendance prediction-data)
          (get actual-attendance outcome-data)
        ))
        (revenue-impact (calculate-revenue-impact
          (get predicted-revenue prediction-data)
          (get actual-revenue outcome-data)
        ))
      )
      (let
        (
          (combined-impact-score (/ (+ attendance-impact revenue-impact) u2))
          (final-impact-level (determine-impact-level combined-impact-score))
          (payout-multiplier (get-base-multiplier final-impact-level))
        )
        (map-set impact-calculations
          { event-id: event-id }
          {
            attendance-impact-score: attendance-impact,
            revenue-impact-score: revenue-impact,
            final-impact-level: final-impact-level,
            calculation-block: stacks-block-height,
            calculated-payout-multiplier: payout-multiplier,
            calculation-confidence: (get confidence-level prediction-data)
          }
        )
        
        (var-set total-calculations (+ (var-get total-calculations) u1))
        (ok payout-multiplier)
      )
    )
  )
)

;; Dynamic payout calculation
(define-public (calculate-dynamic-payout
    (event-id (string-ascii 50))
    (base-payout-amount uint)
  )
  (let
    (
      (impact-data (unwrap! (map-get? impact-calculations { event-id: event-id }) ERR_EVENT_NOT_FOUND))
    )
    (let
      (
        (base-multiplier (get calculated-payout-multiplier impact-data))
        (global-factor (var-get global-adjustment-factor))
        (final-multiplier (/ (* base-multiplier global-factor) u100))
        (calculated-payout (/ (* base-payout-amount final-multiplier) u100))
      )
      (ok calculated-payout)
    )
  )
)

;; Private calculation helpers
(define-private (calculate-attendance-impact (predicted uint) (actual uint))
  (if (> actual u0)
    (let
      (
        (difference (if (>= predicted actual) (- predicted actual) (- actual predicted)))
        (percentage-diff (/ (* difference u100) predicted))
      )
      (if (>= percentage-diff u80)
        u100
        percentage-diff
      )
    )
    u100  ;; Complete cancellation = 100% impact
  )
)

(define-private (calculate-revenue-impact (predicted uint) (actual uint))
  (if (> actual u0)
    (let
      (
        (difference (if (>= predicted actual) (- predicted actual) (- actual predicted)))
        (percentage-diff (/ (* difference u100) predicted))
      )
      (if (>= percentage-diff u90)
        u100
        percentage-diff
      )
    )
    u100  ;; Complete cancellation = 100% revenue impact
  )
)

(define-private (determine-impact-level (impact-score uint))
  (if (< impact-score u20)
    IMPACT_MINIMAL
    (if (< impact-score u40)
      IMPACT_LOW
      (if (< impact-score u60)
        IMPACT_MODERATE
        (if (< impact-score u80)
          IMPACT_HIGH
          IMPACT_SEVERE
        )
      )
    )
  )
)

(define-private (get-base-multiplier (impact-level uint))
  (if (is-eq impact-level IMPACT_MINIMAL)
    BASE_MULTIPLIER_MINIMAL
    (if (is-eq impact-level IMPACT_LOW)
      BASE_MULTIPLIER_LOW
      (if (is-eq impact-level IMPACT_MODERATE)
        BASE_MULTIPLIER_MODERATE
        (if (is-eq impact-level IMPACT_HIGH)
          BASE_MULTIPLIER_HIGH
          BASE_MULTIPLIER_SEVERE
        )
      )
    )
  )
)

;; read only functions
(define-read-only (get-event-prediction (event-id (string-ascii 50)))
  (map-get? event-predictions { event-id: event-id })
)

(define-read-only (get-event-outcome (event-id (string-ascii 50)))
  (map-get? event-outcomes { event-id: event-id })
)

(define-read-only (get-impact-calculation (event-id (string-ascii 50)))
  (map-get? impact-calculations { event-id: event-id })
)

(define-read-only (get-total-calculations)
  (var-get total-calculations)
)

(define-read-only (estimate-payout-multiplier (impact-score uint))
  (let
    (
      (impact-level (determine-impact-level impact-score))
    )
    (get-base-multiplier impact-level)
  )
)
