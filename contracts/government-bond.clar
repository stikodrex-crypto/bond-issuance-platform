;; Decentralized Government Bond Issuance System
;; Enables micro-investors to purchase tokenized government bonds

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-insufficient-funds (err u104))
(define-constant err-bond-closed (err u105))
(define-constant err-bond-active (err u106))
(define-constant err-not-matured (err u107))
(define-constant err-no-bonds (err u108))
(define-constant err-below-minimum (err u109))
(define-constant err-exceeds-supply (err u110))
(define-constant err-unauthorized (err u111))
(define-constant err-calculation-error (err u112))

;; Data Variables
(define-data-var bond-nonce uint u0)
(define-data-var total-bonds-issued uint u0)
(define-data-var total-value-locked uint u0)

;; Data Maps
(define-map bonds
  { bond-id: uint }
  {
    issuer: principal,
    name: (string-ascii 50),
    symbol: (string-ascii 10),
    face-value: uint,
    annual-rate: uint,
    maturity-date: uint,
    issue-date: uint,
    total-supply: uint,
    available-supply: uint,
    minimum-purchase: uint,
    interest-pool: uint,
    total-issued: uint,
    is-active: bool,
    is-matured: bool
  }
)

(define-map investor-positions
  { bond-id: uint, investor: principal }
  {
    bond-amount: uint,
    purchase-date: uint,
    total-invested: uint,
    interest-claimed: uint,
    last-claim-date: uint
  }
)

(define-map issuer-registry
  { issuer: principal }
  { authorized: bool, total-offerings: uint }
)

(define-map bond-statistics
  { bond-id: uint }
  {
    total-investors: uint,
    total-interest-paid: uint,
    total-redeemed: uint,
    average-holding-period: uint
  }
)

;; Private Functions
(define-private (calculate-interest (principal-amount uint) (annual-rate uint) (days-held uint))
  (let
    (
      (rate-decimal (/ (* principal-amount annual-rate) u10000))
      (daily-interest (/ rate-decimal u365))
      (total-interest (* daily-interest days-held))
    )
    (ok total-interest)
  )
)

(define-private (get-days-elapsed (start-date uint) (end-date uint))
  (if (>= end-date start-date)
    (/ (- end-date start-date) u144)
    u0
  )
)

(define-private (update-bond-statistics (bond-id uint) (interest-paid uint))
  (let
    (
      (current-stats (default-to
        { total-investors: u0, total-interest-paid: u0, total-redeemed: u0, average-holding-period: u0 }
        (map-get? bond-statistics { bond-id: bond-id })
      ))
    )
    (map-set bond-statistics
      { bond-id: bond-id }
      (merge current-stats { total-interest-paid: (+ (get total-interest-paid current-stats) interest-paid) })
    )
    true
  )
)

;; Public Functions - Issuer Operations

(define-public (register-issuer)
  (let
    (
      (existing (map-get? issuer-registry { issuer: tx-sender }))
    )
    (if (is-some existing)
      err-already-exists
      (begin
        (map-set issuer-registry
          { issuer: tx-sender }
          { authorized: true, total-offerings: u0 }
        )
        (ok true)
      )
    )
  )
)

(define-public (create-bond-offering
  (name (string-ascii 50))
  (symbol (string-ascii 10))
  (face-value uint)
  (annual-rate uint)
  (maturity-blocks uint)
  (total-supply uint)
  (minimum-purchase uint)
)
  (let
    (
      (bond-id (+ (var-get bond-nonce) u1))
      (issuer-info (map-get? issuer-registry { issuer: tx-sender }))
      (maturity-date (+ stacks-block-height maturity-blocks))
    )
    (asserts! (is-some issuer-info) err-unauthorized)
    (asserts! (> face-value u0) err-invalid-amount)
    (asserts! (> annual-rate u0) err-invalid-amount)
    (asserts! (> total-supply u0) err-invalid-amount)
    (asserts! (> maturity-blocks u0) err-invalid-amount)
    (asserts! (<= minimum-purchase face-value) err-invalid-amount)
    
    (map-set bonds
      { bond-id: bond-id }
      {
        issuer: tx-sender,
        name: name,
        symbol: symbol,
        face-value: face-value,
        annual-rate: annual-rate,
        maturity-date: maturity-date,
        issue-date: stacks-block-height,
        total-supply: total-supply,
        available-supply: total-supply,
        minimum-purchase: minimum-purchase,
        interest-pool: u0,
        total-issued: u0,
        is-active: true,
        is-matured: false
      }
    )
    
    (map-set bond-statistics
      { bond-id: bond-id }
      { total-investors: u0, total-interest-paid: u0, total-redeemed: u0, average-holding-period: u0 }
    )
    
    (map-set issuer-registry
      { issuer: tx-sender }
      (merge (unwrap-panic issuer-info) { total-offerings: (+ (get total-offerings (unwrap-panic issuer-info)) u1) })
    )
    
    (var-set bond-nonce bond-id)
    (var-set total-bonds-issued (+ (var-get total-bonds-issued) u1))
    (ok bond-id)
  )
)

(define-public (fund-interest-pool (bond-id uint) (amount uint))
  (let
    (
      (bond (unwrap! (map-get? bonds { bond-id: bond-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get issuer bond)) err-unauthorized)
    (asserts! (> amount u0) err-invalid-amount)
    
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    (map-set bonds
      { bond-id: bond-id }
      (merge bond { interest-pool: (+ (get interest-pool bond) amount) })
    )
    (ok true)
  )
)

(define-public (close-bond (bond-id uint))
  (let
    (
      (bond (unwrap! (map-get? bonds { bond-id: bond-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get issuer bond)) err-unauthorized)
    (asserts! (get is-active bond) err-bond-closed)
    
    (map-set bonds
      { bond-id: bond-id }
      (merge bond { is-active: false })
    )
    (ok true)
  )
)

;; Public Functions - Investor Operations

(define-public (purchase-bonds (bond-id uint) (amount uint))
  (let
    (
      (bond (unwrap! (map-get? bonds { bond-id: bond-id }) err-not-found))
      (purchase-cost (* amount (get face-value bond)))
      (current-position (map-get? investor-positions { bond-id: bond-id, investor: tx-sender }))
      (stats (unwrap-panic (map-get? bond-statistics { bond-id: bond-id })))
    )
    (asserts! (get is-active bond) err-bond-closed)
    (asserts! (>= stacks-block-height (get issue-date bond)) err-invalid-amount)
    (asserts! (< stacks-block-height (get maturity-date bond)) err-not-matured)
    (asserts! (>= amount (get minimum-purchase bond)) err-below-minimum)
    (asserts! (<= amount (get available-supply bond)) err-exceeds-supply)
    (asserts! (> amount u0) err-invalid-amount)
    
    (try! (stx-transfer? purchase-cost tx-sender (as-contract tx-sender)))
    
    (match current-position
      existing-position
      (map-set investor-positions
        { bond-id: bond-id, investor: tx-sender }
        {
          bond-amount: (+ (get bond-amount existing-position) amount),
          purchase-date: (get purchase-date existing-position),
          total-invested: (+ (get total-invested existing-position) purchase-cost),
          interest-claimed: (get interest-claimed existing-position),
          last-claim-date: (get last-claim-date existing-position)
        }
      )
      (begin
        (map-set investor-positions
          { bond-id: bond-id, investor: tx-sender }
          {
            bond-amount: amount,
            purchase-date: stacks-block-height,
            total-invested: purchase-cost,
            interest-claimed: u0,
            last-claim-date: stacks-block-height
          }
        )
        (map-set bond-statistics
          { bond-id: bond-id }
          (merge stats { total-investors: (+ (get total-investors stats) u1) })
        )
      )
    )
    
    (map-set bonds
      { bond-id: bond-id }
      (merge bond {
        available-supply: (- (get available-supply bond) amount),
        total-issued: (+ (get total-issued bond) amount)
      })
    )
    
    (var-set total-value-locked (+ (var-get total-value-locked) purchase-cost))
    (ok true)
  )
)

(define-public (claim-interest (bond-id uint))
  (let
    (
      (bond (unwrap! (map-get? bonds { bond-id: bond-id }) err-not-found))
      (position (unwrap! (map-get? investor-positions { bond-id: bond-id, investor: tx-sender }) err-no-bonds))
      (days-since-last-claim (get-days-elapsed (get last-claim-date position) stacks-block-height))
      (principal-amount (* (get bond-amount position) (get face-value bond)))
      (interest-amount (unwrap! (calculate-interest principal-amount (get annual-rate bond) days-since-last-claim) err-calculation-error))
    )
    (asserts! (> (get bond-amount position) u0) err-no-bonds)
    (asserts! (> interest-amount u0) err-invalid-amount)
    (asserts! (<= interest-amount (get interest-pool bond)) err-insufficient-funds)
    
    (try! (as-contract (stx-transfer? interest-amount tx-sender tx-sender)))
    
    (map-set investor-positions
      { bond-id: bond-id, investor: tx-sender }
      (merge position {
        interest-claimed: (+ (get interest-claimed position) interest-amount),
        last-claim-date: stacks-block-height
      })
    )
    
    (map-set bonds
      { bond-id: bond-id }
      (merge bond { interest-pool: (- (get interest-pool bond) interest-amount) })
    )
    
    (update-bond-statistics bond-id interest-amount)
    (ok interest-amount)
  )
)

(define-public (redeem-bonds (bond-id uint) (amount uint))
  (let
    (
      (bond (unwrap! (map-get? bonds { bond-id: bond-id }) err-not-found))
      (position (unwrap! (map-get? investor-positions { bond-id: bond-id, investor: tx-sender }) err-no-bonds))
      (redemption-value (* amount (get face-value bond)))
      (stats (unwrap-panic (map-get? bond-statistics { bond-id: bond-id })))
    )
    (asserts! (>= stacks-block-height (get maturity-date bond)) err-not-matured)
    (asserts! (>= (get bond-amount position) amount) err-invalid-amount)
    (asserts! (> amount u0) err-invalid-amount)
    
    (try! (as-contract (stx-transfer? redemption-value tx-sender tx-sender)))
    
    (map-set investor-positions
      { bond-id: bond-id, investor: tx-sender }
      (merge position { bond-amount: (- (get bond-amount position) amount) })
    )
    
    (map-set bond-statistics
      { bond-id: bond-id }
      (merge stats { total-redeemed: (+ (get total-redeemed stats) amount) })
    )
    
    (if (not (get is-matured bond))
      (map-set bonds
        { bond-id: bond-id }
        (merge bond { is-matured: true })
      )
      true
    )
    
    (var-set total-value-locked (- (var-get total-value-locked) redemption-value))
    (ok redemption-value)
  )
)

;; Read-Only Functions

(define-read-only (get-bond-details (bond-id uint))
  (ok (unwrap! (map-get? bonds { bond-id: bond-id }) err-not-found))
)

(define-read-only (get-investor-position (bond-id uint) (investor principal))
  (ok (unwrap! (map-get? investor-positions { bond-id: bond-id, investor: investor }) err-not-found))
)

(define-read-only (get-bond-statistics (bond-id uint))
  (ok (unwrap! (map-get? bond-statistics { bond-id: bond-id }) err-not-found))
)

(define-read-only (get-issuer-info (issuer principal))
  (ok (unwrap! (map-get? issuer-registry { issuer: issuer }) err-not-found))
)

(define-read-only (calculate-current-interest (bond-id uint) (investor principal))
  (let
    (
      (bond (unwrap! (map-get? bonds { bond-id: bond-id }) err-not-found))
      (position (unwrap! (map-get? investor-positions { bond-id: bond-id, investor: investor }) err-no-bonds))
      (days-since-last-claim (get-days-elapsed (get last-claim-date position) stacks-block-height))
      (principal-amount (* (get bond-amount position) (get face-value bond)))
    )
    (calculate-interest principal-amount (get annual-rate bond) days-since-last-claim)
  )
)

(define-read-only (get-total-interest-earned (bond-id uint) (investor principal))
  (let
    (
      (position (unwrap! (map-get? investor-positions { bond-id: bond-id, investor: investor }) err-no-bonds))
      (current-interest (unwrap! (calculate-current-interest bond-id investor) err-calculation-error))
    )
    (ok (+ (get interest-claimed position) current-interest))
  )
)

(define-read-only (get-total-bonds-issued)
  (ok (var-get total-bonds-issued))
)

(define-read-only (get-total-value-locked)
  (ok (var-get total-value-locked))
)

(define-read-only (is-bond-matured (bond-id uint))
  (let
    (
      (bond (unwrap! (map-get? bonds { bond-id: bond-id }) err-not-found))
    )
    (ok (>= stacks-block-height (get maturity-date bond)))
  )
)

(define-read-only (get-available-supply (bond-id uint))
  (let
    (
      (bond (unwrap! (map-get? bonds { bond-id: bond-id }) err-not-found))
    )
    (ok (get available-supply bond))
  )
)

(define-read-only (get-bond-yield (bond-id uint) (investor principal))
  (let
    (
      (position (unwrap! (map-get? investor-positions { bond-id: bond-id, investor: investor }) err-no-bonds))
      (total-interest (unwrap! (get-total-interest-earned bond-id investor) err-calculation-error))
      (yield-percentage (if (> (get total-invested position) u0)
        (/ (* total-interest u10000) (get total-invested position))
        u0
      ))
    )
    (ok yield-percentage)
  )
)

;; title: government-bond
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

