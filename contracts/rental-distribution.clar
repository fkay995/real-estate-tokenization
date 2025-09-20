;; Rental Distribution Contract
;; Automated rental income distribution to token holders

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-unauthorized (err u201))
(define-constant err-property-not-found (err u202))
(define-constant err-insufficient-funds (err u203))
(define-constant err-invalid-amount (err u204))
(define-constant err-no-distributions (err u205))
(define-constant err-already-claimed (err u206))
(define-constant err-distribution-not-found (err u207))
(define-constant err-invalid-expense (err u208))

;; Data variables
(define-data-var distribution-admin principal tx-sender)
(define-data-var next-distribution-id uint u1)
(define-data-var next-expense-id uint u1)
(define-data-var management-fee-rate uint u500) ;; 5% in basis points

;; Property rental data
(define-map property-rentals uint {
  monthly-rent: uint,
  occupancy-rate: uint,
  last-collection: uint,
  total-collected: uint,
  total-expenses: uint,
  net-income: uint,
  property-manager: principal
})

;; Distribution records
(define-map distributions uint {
  property-id: uint,
  distribution-amount: uint,
  distribution-date: uint,
  total-shares: uint,
  amount-per-share: uint,
  distributed-amount: uint,
  remaining-amount: uint,
  is-active: bool
})

;; Individual distribution claims
(define-map distribution-claims { distribution-id: uint, recipient: principal } {
  shares-owned: uint,
  claim-amount: uint,
  claim-timestamp: uint,
  is-claimed: bool
})

;; Property expenses
(define-map property-expenses uint {
  property-id: uint,
  expense-type: (string-ascii 32),
  expense-amount: uint,
  expense-date: uint,
  expense-description: (string-ascii 128),
  approved-by: principal,
  is-recurring: bool
})

;; Tenant data
(define-map property-tenants uint {
  tenant-name: (string-ascii 64),
  lease-start: uint,
  lease-end: uint,
  monthly-rent: uint,
  security-deposit: uint,
  is-active: bool
})

;; Rental performance metrics
(define-map rental-performance uint {
  total-rental-income: uint,
  total-expenses: uint,
  net-operating-income: uint,
  occupancy-rate: uint,
  average-monthly-income: uint,
  yield-percentage: uint,
  last-updated: uint
})

;; Tax and compliance tracking
(define-map tax-records { property-id: uint, year: uint } {
  gross-rental-income: uint,
  deductible-expenses: uint,
  depreciation: uint,
  net-rental-income: uint,
  tax-documents-hash: (optional (buff 32))
})

;; Distribution history for investors
(define-map investor-distributions principal {
  total-distributions-received: uint,
  total-amount-received: uint,
  number-of-claims: uint,
  average-monthly-income: uint,
  last-claim-date: uint
})

;; Administrative functions
(define-public (set-distribution-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set distribution-admin new-admin))
  )
)

(define-public (set-management-fee-rate (new-rate uint))
  (begin
    (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender (var-get distribution-admin))) err-unauthorized)
    (asserts! (<= new-rate u2000) err-invalid-amount) ;; Max 20%
    (ok (var-set management-fee-rate new-rate))
  )
)

;; Property rental setup
(define-public (setup-property-rental (property-id uint) (monthly-rent uint) (property-manager principal))
  (begin
    (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender (var-get distribution-admin))) err-unauthorized)
    (asserts! (> monthly-rent u0) err-invalid-amount)
    
    (ok (map-set property-rentals property-id {
      monthly-rent: monthly-rent,
      occupancy-rate: u10000, ;; 100% in basis points
      last-collection: block-height,
      total-collected: u0,
      total-expenses: u0,
      net-income: u0,
      property-manager: property-manager
    }))
  )
)

;; Add property expense
(define-public (add-property-expense 
    (property-id uint)
    (expense-type (string-ascii 32))
    (expense-amount uint)
    (expense-description (string-ascii 128))
    (is-recurring bool)
  )
  (let
    (
      (expense-id (var-get next-expense-id))
      (rental-data (unwrap! (map-get? property-rentals property-id) err-property-not-found))
    )
    (asserts! (or 
      (is-eq tx-sender (get property-manager rental-data))
      (is-eq tx-sender (var-get distribution-admin))
    ) err-unauthorized)
    (asserts! (> expense-amount u0) err-invalid-amount)
    
    ;; Record expense
    (map-set property-expenses expense-id {
      property-id: property-id,
      expense-type: expense-type,
      expense-amount: expense-amount,
      expense-date: block-height,
      expense-description: expense-description,
      approved-by: tx-sender,
      is-recurring: is-recurring
    })
    
    ;; Update rental totals
    (map-set property-rentals property-id 
      (merge rental-data {
        total-expenses: (+ (get total-expenses rental-data) expense-amount),
        net-income: (- (get total-collected rental-data) (+ (get total-expenses rental-data) expense-amount))
      })
    )
    
    (var-set next-expense-id (+ expense-id u1))
    (ok expense-id)
  )
)

;; Collect rental income
(define-public (collect-rental-income (property-id uint) (amount uint))
  (let
    (
      (rental-data (unwrap! (map-get? property-rentals property-id) err-property-not-found))
      (management-fee (/ (* amount (var-get management-fee-rate)) u10000))
      (net-amount (- amount management-fee))
    )
    (asserts! (or 
      (is-eq tx-sender (get property-manager rental-data))
      (is-eq tx-sender (var-get distribution-admin))
    ) err-unauthorized)
    (asserts! (> amount u0) err-invalid-amount)
    
    ;; Update rental data
    (map-set property-rentals property-id 
      (merge rental-data {
        total-collected: (+ (get total-collected rental-data) net-amount),
        net-income: (+ (get net-income rental-data) net-amount),
        last-collection: block-height
      })
    )
    
    (ok net-amount)
  )
)

;; Create rental distribution
(define-public (create-rental-distribution (property-id uint) (distribution-amount uint) (total-shares uint))
  (let
    (
      (distribution-id (var-get next-distribution-id))
      (rental-data (unwrap! (map-get? property-rentals property-id) err-property-not-found))
      (amount-per-share (/ distribution-amount total-shares))
    )
    (asserts! (or 
      (is-eq tx-sender (get property-manager rental-data))
      (is-eq tx-sender (var-get distribution-admin))
    ) err-unauthorized)
    (asserts! (> distribution-amount u0) err-invalid-amount)
    (asserts! (> total-shares u0) err-invalid-amount)
    (asserts! (>= (get net-income rental-data) distribution-amount) err-insufficient-funds)
    
    ;; Create distribution record
    (map-set distributions distribution-id {
      property-id: property-id,
      distribution-amount: distribution-amount,
      distribution-date: block-height,
      total-shares: total-shares,
      amount-per-share: amount-per-share,
      distributed-amount: u0,
      remaining-amount: distribution-amount,
      is-active: true
    })
    
    ;; Update rental net income
    (map-set property-rentals property-id 
      (merge rental-data { net-income: (- (get net-income rental-data) distribution-amount) })
    )
    
    (var-set next-distribution-id (+ distribution-id u1))
    (ok distribution-id)
  )
)

;; Claim rental distribution
(define-public (claim-rental-distribution (distribution-id uint) (shares-owned uint))
  (let
    (
      (distribution-data (unwrap! (map-get? distributions distribution-id) err-distribution-not-found))
      (claim-key { distribution-id: distribution-id, recipient: tx-sender })
      (existing-claim (map-get? distribution-claims claim-key))
      (claim-amount (* shares-owned (get amount-per-share distribution-data)))
      (investor-history (default-to {
        total-distributions-received: u0,
        total-amount-received: u0,
        number-of-claims: u0,
        average-monthly-income: u0,
        last-claim-date: u0
      } (map-get? investor-distributions tx-sender)))
    )
    (asserts! (get is-active distribution-data) err-no-distributions)
    (asserts! (is-none existing-claim) err-already-claimed)
    (asserts! (> shares-owned u0) err-invalid-amount)
    (asserts! (>= (get remaining-amount distribution-data) claim-amount) err-insufficient-funds)
    
    ;; Record claim
    (map-set distribution-claims claim-key {
      shares-owned: shares-owned,
      claim-amount: claim-amount,
      claim-timestamp: block-height,
      is-claimed: true
    })
    
    ;; Update distribution status
    (map-set distributions distribution-id 
      (merge distribution-data {
        distributed-amount: (+ (get distributed-amount distribution-data) claim-amount),
        remaining-amount: (- (get remaining-amount distribution-data) claim-amount)
      })
    )
    
    ;; Update investor history
    (let
      (
        (new-total-received (+ (get total-amount-received investor-history) claim-amount))
        (new-claim-count (+ (get number-of-claims investor-history) u1))
      )
      (map-set investor-distributions tx-sender {
        total-distributions-received: (+ (get total-distributions-received investor-history) u1),
        total-amount-received: new-total-received,
        number-of-claims: new-claim-count,
        average-monthly-income: (/ new-total-received new-claim-count),
        last-claim-date: block-height
      })
    )
    
    (ok claim-amount)
  )
)

;; Update occupancy rate
(define-public (update-occupancy-rate (property-id uint) (new-rate uint))
  (let
    (
      (rental-data (unwrap! (map-get? property-rentals property-id) err-property-not-found))
    )
    (asserts! (or 
      (is-eq tx-sender (get property-manager rental-data))
      (is-eq tx-sender (var-get distribution-admin))
    ) err-unauthorized)
    (asserts! (<= new-rate u10000) err-invalid-amount) ;; Max 100%
    
    (map-set property-rentals property-id 
      (merge rental-data { occupancy-rate: new-rate })
    )
    
    (ok true)
  )
)

;; Add tenant information
(define-public (add-tenant 
    (property-id uint)
    (tenant-name (string-ascii 64))
    (lease-start uint)
    (lease-end uint)
    (monthly-rent uint)
    (security-deposit uint)
  )
  (let
    (
      (rental-data (unwrap! (map-get? property-rentals property-id) err-property-not-found))
    )
    (asserts! (or 
      (is-eq tx-sender (get property-manager rental-data))
      (is-eq tx-sender (var-get distribution-admin))
    ) err-unauthorized)
    (asserts! (> lease-end lease-start) err-invalid-amount)
    (asserts! (> monthly-rent u0) err-invalid-amount)
    
    (map-set property-tenants property-id {
      tenant-name: tenant-name,
      lease-start: lease-start,
      lease-end: lease-end,
      monthly-rent: monthly-rent,
      security-deposit: security-deposit,
      is-active: true
    })
    
    (ok true)
  )
)

;; Calculate and update rental performance metrics
(define-public (update-rental-performance (property-id uint))
  (let
    (
      (rental-data (unwrap! (map-get? property-rentals property-id) err-property-not-found))
      (months-active (max u1 (/ (- block-height (get last-collection rental-data)) u144))) ;; Approximate months
      (average-monthly (/ (get total-collected rental-data) months-active))
      (noi (- (get total-collected rental-data) (get total-expenses rental-data)))
      (yield-calc (if (> (get total-collected rental-data) u0)
        (/ (* noi u10000) (get total-collected rental-data))
        u0
      ))
    )
    (asserts! (or 
      (is-eq tx-sender (get property-manager rental-data))
      (is-eq tx-sender (var-get distribution-admin))
    ) err-unauthorized)
    
    (map-set rental-performance property-id {
      total-rental-income: (get total-collected rental-data),
      total-expenses: (get total-expenses rental-data),
      net-operating-income: noi,
      occupancy-rate: (get occupancy-rate rental-data),
      average-monthly-income: average-monthly,
      yield-percentage: yield-calc,
      last-updated: block-height
    })
    
    (ok true)
  )
)

;; Record tax information
(define-public (record-tax-info 
    (property-id uint)
    (year uint)
    (gross-income uint)
    (deductible-expenses uint)
    (depreciation uint)
    (tax-docs-hash (optional (buff 32)))
  )
  (let
    (
      (rental-data (unwrap! (map-get? property-rentals property-id) err-property-not-found))
      (net-income (- gross-income (+ deductible-expenses depreciation)))
    )
    (asserts! (or 
      (is-eq tx-sender (get property-manager rental-data))
      (is-eq tx-sender (var-get distribution-admin))
    ) err-unauthorized)
    
    (map-set tax-records { property-id: property-id, year: year } {
      gross-rental-income: gross-income,
      deductible-expenses: deductible-expenses,
      depreciation: depreciation,
      net-rental-income: net-income,
      tax-documents-hash: tax-docs-hash
    })
    
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-property-rental (property-id uint))
  (map-get? property-rentals property-id)
)

(define-read-only (get-distribution (distribution-id uint))
  (map-get? distributions distribution-id)
)

(define-read-only (get-distribution-claim (distribution-id uint) (recipient principal))
  (map-get? distribution-claims { distribution-id: distribution-id, recipient: recipient })
)

(define-read-only (get-property-expense (expense-id uint))
  (map-get? property-expenses expense-id)
)

(define-read-only (get-property-tenant (property-id uint))
  (map-get? property-tenants property-id)
)

(define-read-only (get-rental-performance (property-id uint))
  (map-get? rental-performance property-id)
)

(define-read-only (get-tax-record (property-id uint) (year uint))
  (map-get? tax-records { property-id: property-id, year: year })
)

(define-read-only (get-investor-distributions (investor principal))
  (map-get? investor-distributions investor)
)

(define-read-only (get-management-fee-rate)
  (ok (var-get management-fee-rate))
)

(define-read-only (calculate-distribution-amount (property-id uint) (shares-owned uint))
  (let
    (
      (rental-data (map-get? property-rentals property-id))
    )
    (match rental-data
      data (ok (/ (* (get net-income data) shares-owned) u100)) ;; Simplified calculation
      (err err-property-not-found)
    )
  )
)

;; Helper function to get max value
(define-private (max (a uint) (b uint))
  (if (> a b) a b)
)

;; Initialize contract
(begin
  (var-set distribution-admin contract-owner)
)


;; title: rental-distribution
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

