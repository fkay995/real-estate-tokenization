;; Property Token Contract
;; ERC-721 NFT representing fractional real estate ownership

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-token-owner (err u101))
(define-constant err-token-not-found (err u102))
(define-constant err-property-not-found (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-invalid-amount (err u105))
(define-constant err-insufficient-shares (err u106))
(define-constant err-property-not-active (err u107))
(define-constant err-invalid-price (err u108))

;; Data variables
(define-data-var contract-admin principal tx-sender)
(define-data-var next-token-id uint u1)
(define-data-var next-property-id uint u1)
(define-data-var platform-fee uint u250) ;; 2.5% in basis points

;; NFT definition
(define-non-fungible-token property-nft uint)

;; Property data structures
(define-map properties uint {
  property-address: (string-ascii 256),
  property-type: (string-ascii 32),
  total-value: uint,
  total-shares: uint,
  available-shares: uint,
  price-per-share: uint,
  property-manager: principal,
  created-timestamp: uint,
  is-active: bool,
  annual-rent: uint,
  property-details: (string-ascii 512)
})

;; Token ownership data
(define-map token-data uint {
  property-id: uint,
  owner: principal,
  shares-owned: uint,
  purchase-price: uint,
  purchase-timestamp: uint,
  last-rent-claim: uint
})

;; Property managers registry
(define-map property-managers principal {
  is-verified: bool,
  properties-managed: uint,
  reputation-score: uint,
  joined-timestamp: uint
})

;; Property ownership tracking
(define-map property-ownership { property-id: uint, owner: principal } {
  shares-owned: uint,
  total-invested: uint,
  ownership-percentage: uint,
  first-purchase: uint
})

;; Market orders for secondary trading
(define-map market-orders uint {
  token-id: uint,
  seller: principal,
  asking-price: uint,
  shares-for-sale: uint,
  order-timestamp: uint,
  is-active: bool
})

(define-data-var next-order-id uint u1)

;; Property valuation history
(define-map property-valuations { property-id: uint, timestamp: uint } {
  appraised-value: uint,
  appraiser: principal,
  valuation-method: (string-ascii 64),
  market-conditions: (string-ascii 128)
})

;; Investment portfolio tracking
(define-map investor-portfolios principal {
  total-properties: uint,
  total-invested: uint,
  total-shares: uint,
  portfolio-value: uint,
  last-updated: uint
})

;; Administrative functions
(define-public (set-contract-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set contract-admin new-admin))
  )
)

(define-public (set-platform-fee (new-fee uint))
  (begin
    (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender (var-get contract-admin))) err-unauthorized)
    (asserts! (<= new-fee u1000) err-invalid-amount) ;; Max 10%
    (ok (var-set platform-fee new-fee))
  )
)

(define-public (register-property-manager (manager principal))
  (begin
    (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender (var-get contract-admin))) err-unauthorized)
    (ok (map-set property-managers manager {
      is-verified: true,
      properties-managed: u0,
      reputation-score: u100,
      joined-timestamp: block-height
    }))
  )
)

;; Property registration
(define-public (register-property 
    (property-address (string-ascii 256))
    (property-type (string-ascii 32))
    (total-value uint)
    (total-shares uint)
    (price-per-share uint)
    (annual-rent uint)
    (property-details (string-ascii 512))
  )
  (let
    (
      (property-id (var-get next-property-id))
      (manager-data (map-get? property-managers tx-sender))
    )
    (asserts! (is-some manager-data) err-unauthorized)
    (asserts! (get is-verified (unwrap! manager-data err-unauthorized)) err-unauthorized)
    (asserts! (> total-value u0) err-invalid-amount)
    (asserts! (> total-shares u0) err-invalid-amount)
    (asserts! (> price-per-share u0) err-invalid-price)
    (asserts! (is-eq (* total-shares price-per-share) total-value) err-invalid-amount)
    
    ;; Register property
    (map-set properties property-id {
      property-address: property-address,
      property-type: property-type,
      total-value: total-value,
      total-shares: total-shares,
      available-shares: total-shares,
      price-per-share: price-per-share,
      property-manager: tx-sender,
      created-timestamp: block-height,
      is-active: true,
      annual-rent: annual-rent,
      property-details: property-details
    })
    
    ;; Update manager statistics
    (map-set property-managers tx-sender 
      (merge (unwrap! manager-data err-unauthorized) {
        properties-managed: (+ (get properties-managed (unwrap! manager-data err-unauthorized)) u1)
      })
    )
    
    (var-set next-property-id (+ property-id u1))
    (ok property-id)
  )
)

;; Purchase property shares
(define-public (purchase-shares (property-id uint) (shares-to-buy uint))
  (let
    (
      (property-data (unwrap! (map-get? properties property-id) err-property-not-found))
      (total-cost (* shares-to-buy (get price-per-share property-data)))
      (platform-fee-amount (/ (* total-cost (var-get platform-fee)) u10000))
      (token-id (var-get next-token-id))
      (ownership-key { property-id: property-id, owner: tx-sender })
      (current-ownership (default-to {
        shares-owned: u0,
        total-invested: u0,
        ownership-percentage: u0,
        first-purchase: u0
      } (map-get? property-ownership ownership-key)))
      (investor-portfolio (default-to {
        total-properties: u0,
        total-invested: u0,
        total-shares: u0,
        portfolio-value: u0,
        last-updated: u0
      } (map-get? investor-portfolios tx-sender)))
    )
    (asserts! (get is-active property-data) err-property-not-active)
    (asserts! (>= (get available-shares property-data) shares-to-buy) err-insufficient-shares)
    (asserts! (> shares-to-buy u0) err-invalid-amount)
    
    ;; Mint NFT token
    (try! (nft-mint? property-nft token-id tx-sender))
    
    ;; Store token data
    (map-set token-data token-id {
      property-id: property-id,
      owner: tx-sender,
      shares-owned: shares-to-buy,
      purchase-price: total-cost,
      purchase-timestamp: block-height,
      last-rent-claim: block-height
    })
    
    ;; Update property availability
    (map-set properties property-id 
      (merge property-data { available-shares: (- (get available-shares property-data) shares-to-buy) })
    )
    
    ;; Update ownership tracking
    (let
      (
        (new-total-shares (+ (get shares-owned current-ownership) shares-to-buy))
        (new-total-invested (+ (get total-invested current-ownership) total-cost))
        (new-ownership-percentage (/ (* new-total-shares u10000) (get total-shares property-data)))
      )
      (map-set property-ownership ownership-key {
        shares-owned: new-total-shares,
        total-invested: new-total-invested,
        ownership-percentage: new-ownership-percentage,
        first-purchase: (if (is-eq (get first-purchase current-ownership) u0) block-height (get first-purchase current-ownership))
      })
    )
    
    ;; Update investor portfolio
    (map-set investor-portfolios tx-sender {
      total-properties: (if (is-eq (get shares-owned current-ownership) u0) 
        (+ (get total-properties investor-portfolio) u1)
        (get total-properties investor-portfolio)
      ),
      total-invested: (+ (get total-invested investor-portfolio) total-cost),
      total-shares: (+ (get total-shares investor-portfolio) shares-to-buy),
      portfolio-value: (+ (get portfolio-value investor-portfolio) total-cost),
      last-updated: block-height
    })
    
    (var-set next-token-id (+ token-id u1))
    (ok token-id)
  )
)

;; Transfer token (NFT transfer)
(define-public (transfer (token-id uint) (sender principal) (recipient principal))
  (let
    (
      (token-info (unwrap! (map-get? token-data token-id) err-token-not-found))
    )
    (asserts! (or (is-eq tx-sender sender) (is-eq contract-caller sender)) err-not-token-owner)
    (asserts! (is-eq sender (get owner token-info)) err-not-token-owner)
    
    ;; Transfer NFT
    (try! (nft-transfer? property-nft token-id sender recipient))
    
    ;; Update token owner
    (map-set token-data token-id (merge token-info { owner: recipient }))
    
    (ok true)
  )
)

;; Create market order for secondary trading
(define-public (create-market-order (token-id uint) (asking-price uint) (shares-for-sale uint))
  (let
    (
      (order-id (var-get next-order-id))
      (token-info (unwrap! (map-get? token-data token-id) err-token-not-found))
    )
    (asserts! (is-eq tx-sender (get owner token-info)) err-not-token-owner)
    (asserts! (<= shares-for-sale (get shares-owned token-info)) err-insufficient-shares)
    (asserts! (> asking-price u0) err-invalid-price)
    
    ;; Create market order
    (map-set market-orders order-id {
      token-id: token-id,
      seller: tx-sender,
      asking-price: asking-price,
      shares-for-sale: shares-for-sale,
      order-timestamp: block-height,
      is-active: true
    })
    
    (var-set next-order-id (+ order-id u1))
    (ok order-id)
  )
)

;; Execute market order purchase
(define-public (execute-market-order (order-id uint))
  (let
    (
      (order-data (unwrap! (map-get? market-orders order-id) err-token-not-found))
      (token-info (unwrap! (map-get? token-data (get token-id order-data)) err-token-not-found))
    )
    (asserts! (get is-active order-data) err-unauthorized)
    (asserts! (not (is-eq tx-sender (get seller order-data))) err-unauthorized)
    
    ;; Mark order as inactive
    (map-set market-orders order-id (merge order-data { is-active: false }))
    
    ;; If buying full token, transfer NFT
    (if (is-eq (get shares-for-sale order-data) (get shares-owned token-info))
      ;; Full token transfer
      (begin
        (try! (nft-transfer? property-nft (get token-id order-data) (get seller order-data) tx-sender))
        (map-set token-data (get token-id order-data) 
          (merge token-info { owner: tx-sender, purchase-timestamp: block-height })
        )
      )
      ;; Partial share transfer - create new token for buyer
      (let
        (
          (new-token-id (var-get next-token-id))
        )
        (try! (nft-mint? property-nft new-token-id tx-sender))
        (map-set token-data new-token-id {
          property-id: (get property-id token-info),
          owner: tx-sender,
          shares-owned: (get shares-for-sale order-data),
          purchase-price: (get asking-price order-data),
          purchase-timestamp: block-height,
          last-rent-claim: block-height
        })
        
        ;; Update original token
        (map-set token-data (get token-id order-data)
          (merge token-info { shares-owned: (- (get shares-owned token-info) (get shares-for-sale order-data)) })
        )
        
        (var-set next-token-id (+ new-token-id u1))
      )
    )
    
    (ok true)
  )
)

;; Update property valuation
(define-public (update-property-valuation (property-id uint) (new-value uint) (valuation-method (string-ascii 64)) (market-conditions (string-ascii 128)))
  (let
    (
      (property-data (unwrap! (map-get? properties property-id) err-property-not-found))
    )
    (asserts! (or 
      (is-eq tx-sender (get property-manager property-data))
      (is-eq tx-sender (var-get contract-admin))
    ) err-unauthorized)
    (asserts! (> new-value u0) err-invalid-amount)
    
    ;; Record valuation
    (map-set property-valuations { property-id: property-id, timestamp: block-height } {
      appraised-value: new-value,
      appraiser: tx-sender,
      valuation-method: valuation-method,
      market-conditions: market-conditions
    })
    
    ;; Update property total value
    (map-set properties property-id (merge property-data { total-value: new-value }))
    
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-property (property-id uint))
  (map-get? properties property-id)
)

(define-read-only (get-token-info (token-id uint))
  (map-get? token-data token-id)
)

(define-read-only (get-property-ownership (property-id uint) (owner principal))
  (map-get? property-ownership { property-id: property-id, owner: owner })
)

(define-read-only (get-market-order (order-id uint))
  (map-get? market-orders order-id)
)

(define-read-only (get-investor-portfolio (investor principal))
  (map-get? investor-portfolios investor)
)

(define-read-only (get-property-manager (manager principal))
  (map-get? property-managers manager)
)

(define-read-only (get-last-token-id)
  (ok (- (var-get next-token-id) u1))
)

(define-read-only (get-last-property-id)
  (ok (- (var-get next-property-id) u1))
)

(define-read-only (get-token-owner (token-id uint))
  (ok (nft-get-owner? property-nft token-id))
)

(define-read-only (get-property-valuation (property-id uint) (timestamp uint))
  (map-get? property-valuations { property-id: property-id, timestamp: timestamp })
)

;; Initialize contract
(begin
  (map-set property-managers contract-owner {
    is-verified: true,
    properties-managed: u0,
    reputation-score: u100,
    joined-timestamp: block-height
  })
)


;; title: property-token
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

