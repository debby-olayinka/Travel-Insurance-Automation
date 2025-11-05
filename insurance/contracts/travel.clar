;; Travel Insurance Automation Smart Contract
;; Comprehensive travel insurance with automated claims processing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-policy-expired (err u104))
(define-constant err-policy-active (err u105))
(define-constant err-already-claimed (err u106))
(define-constant err-insufficient-balance (err u107))
(define-constant err-invalid-dates (err u108))
(define-constant err-claim-denied (err u109))

;; Data Variables
(define-data-var policy-counter uint u0)
(define-data-var claim-counter uint u0)
(define-data-var total-premium-pool uint u0)
(define-data-var oracle-address principal contract-owner)

;; Policy Status
(define-constant status-active u1)
(define-constant status-expired u2)
(define-constant status-claimed u3)
(define-constant status-cancelled u4)

;; Claim Types
(define-constant claim-flight-delay u1)
(define-constant claim-cancellation u2)
(define-constant claim-baggage-loss u3)
(define-constant claim-medical u4)

;; Data Maps
(define-map policies 
  uint 
  {
    holder: principal,
    premium: uint,
    coverage: uint,
    start-date: uint,
    end-date: uint,
    destination: (string-ascii 50),
    status: uint,
    flight-number: (string-ascii 20)
  }
)

(define-map claims
  uint
  {
    policy-id: uint,
    claimer: principal,
    claim-type: uint,
    amount: uint,
    timestamp: uint,
    status: uint,
    evidence-hash: (string-ascii 64)
  }
)

(define-map user-policies principal (list 50 uint))
(define-map policy-claims uint (list 10 uint))

;; Read-only functions
(define-read-only (get-policy (policy-id uint))
  (map-get? policies policy-id)
)

(define-read-only (get-claim (claim-id uint))
  (map-get? claims claim-id)
)

(define-read-only (get-user-policies (user principal))
  (default-to (list) (map-get? user-policies user))
)

(define-read-only (get-policy-claims (policy-id uint))
  (default-to (list) (map-get? policy-claims policy-id))
)

(define-read-only (get-premium-pool)
  (ok (var-get total-premium-pool))
)

(define-read-only (is-policy-valid (policy-id uint) (current-time uint))
  (match (map-get? policies policy-id)
    policy (and 
      (is-eq (get status policy) status-active)
      (>= current-time (get start-date policy))
      (<= current-time (get end-date policy))
    )
    false
  )
)

;; Private functions
(define-private (add-policy-to-user (user principal) (policy-id uint))
  (let ((existing-policies (default-to (list) (map-get? user-policies user))))
    (map-set user-policies user (unwrap-panic (as-max-len? (append existing-policies policy-id) u50)))
  )
)

(define-private (add-claim-to-policy (policy-id uint) (claim-id uint))
  (let ((existing-claims (default-to (list) (map-get? policy-claims policy-id))))
    (map-set policy-claims policy-id (unwrap-panic (as-max-len? (append existing-claims claim-id) u10)))
  )
)

;; Public functions
(define-public (purchase-policy 
  (coverage uint) 
  (start-date uint) 
  (end-date uint) 
  (destination (string-ascii 50))
  (flight-number (string-ascii 20))
)
  (let
    (
      (policy-id (+ (var-get policy-counter) u1))
      (premium (/ (* coverage u5) u100))
    )
    (asserts! (> coverage u0) err-invalid-amount)
    (asserts! (< start-date end-date) err-invalid-dates)
    (asserts! (>= premium u1000000) err-invalid-amount)
    
    (try! (stx-transfer? premium tx-sender (as-contract tx-sender)))
    
    (map-set policies policy-id {
      holder: tx-sender,
      premium: premium,
      coverage: coverage,
      start-date: start-date,
      end-date: end-date,
      destination: destination,
      status: status-active,
      flight-number: flight-number
    })
    
    (add-policy-to-user tx-sender policy-id)
    (var-set policy-counter policy-id)
    (var-set total-premium-pool (+ (var-get total-premium-pool) premium))
    
    (ok policy-id)
  )
)

(define-public (file-claim 
  (policy-id uint)
  (claim-type uint)
  (amount uint)
  (evidence-hash (string-ascii 64))
)
  (let
    (
      (policy (unwrap! (map-get? policies policy-id) err-not-found))
      (claim-id (+ (var-get claim-counter) u1))
      (current-time block-height)
    )
    (asserts! (is-eq (get holder policy) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status policy) status-active) err-policy-expired)
    (asserts! (and (>= current-time (get start-date policy)) (<= current-time (get end-date policy))) err-policy-expired)
    (asserts! (and (>= claim-type u1) (<= claim-type u4)) err-invalid-amount)
    (asserts! (<= amount (get coverage policy)) err-invalid-amount)
    (asserts! (> amount u0) err-invalid-amount)
    
    (map-set claims claim-id {
      policy-id: policy-id,
      claimer: tx-sender,
      claim-type: claim-type,
      amount: amount,
      timestamp: current-time,
      status: u0,
      evidence-hash: evidence-hash
    })
    
    (add-claim-to-policy policy-id claim-id)
    (var-set claim-counter claim-id)
    
    (ok claim-id)
  )
)

(define-public (approve-claim (claim-id uint))
  (let
    (
      (claim (unwrap! (map-get? claims claim-id) err-not-found))
      (policy (unwrap! (map-get? policies (get policy-id claim)) err-not-found))
    )
    (asserts! (is-eq tx-sender (var-get oracle-address)) err-owner-only)
    (asserts! (is-eq (get status claim) u0) err-already-claimed)
    (asserts! (>= (var-get total-premium-pool) (get amount claim)) err-insufficient-balance)
    
    (try! (as-contract (stx-transfer? (get amount claim) tx-sender (get claimer claim))))
    
    (map-set claims claim-id (merge claim {status: u1}))
    (map-set policies (get policy-id claim) (merge policy {status: status-claimed}))
    (var-set total-premium-pool (- (var-get total-premium-pool) (get amount claim)))
    
    (ok true)
  )
)

(define-public (deny-claim (claim-id uint))
  (let
    (
      (claim (unwrap! (map-get? claims claim-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (var-get oracle-address)) err-owner-only)
    (asserts! (is-eq (get status claim) u0) err-already-claimed)
    
    (map-set claims claim-id (merge claim {status: u2}))
    
    (ok true)
  )
)

(define-public (cancel-policy (policy-id uint))
  (let
    (
      (policy (unwrap! (map-get? policies policy-id) err-not-found))
      (current-time block-height)
    )
    (asserts! (is-eq (get holder policy) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status policy) status-active) err-policy-expired)
    (asserts! (< current-time (get start-date policy)) err-policy-active)
    
    (let ((refund (/ (* (get premium policy) u80) u100)))
      (try! (as-contract (stx-transfer? refund tx-sender (get holder policy))))
      (map-set policies policy-id (merge policy {status: status-cancelled}))
      (var-set total-premium-pool (- (var-get total-premium-pool) refund))
      (ok refund)
    )
  )
)

(define-public (set-oracle (new-oracle principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set oracle-address new-oracle)
    (ok true)
  )
)

(define-public (emergency-withdraw (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= amount (var-get total-premium-pool)) err-insufficient-balance)
    (try! (as-contract (stx-transfer? amount tx-sender contract-owner)))
    (var-set total-premium-pool (- (var-get total-premium-pool) amount))
    (ok true)
  )
)