;; PropBid Property Registry Contract
;; Tracks property ownership and basic information
;; Self-contained with no cross-contract calls
;; Note: This is independent of the auction contract

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-PROPERTY-NOT-FOUND (err u201))
(define-constant ERR-PROPERTY-EXISTS (err u202))
(define-constant ERR-INVALID-ADDRESS (err u203))
(define-constant ERR-SAME-OWNER (err u204))

;; Contract admin
(define-data-var registry-admin principal tx-sender)

;; Property registration counter
(define-data-var property-counter uint u0)

;; Property information
(define-map properties
  { property-id: (string-ascii 50) }
  {
    owner: principal,
    address: (string-ascii 200),
    registered-height: uint,
    last-transfer-height: uint,
    property-type: (string-ascii 20),
    verified: bool
  }
)

;; Property ID to numeric index mapping (for enumeration)
(define-map property-indices
  { property-id: (string-ascii 50) }
  { index: uint }
)

;; Reverse mapping from index to property ID
(define-map index-to-property
  { index: uint }
  { property-id: (string-ascii 50) }
)

;; Transfer history tracking
(define-map transfer-history
  { property-id: (string-ascii 50), transfer-index: uint }
  {
    from-owner: principal,
    to-owner: principal,
    transfer-height: uint,
    transfer-type: (string-ascii 20)
  }
)

;; Track number of transfers per property
(define-map transfer-counts
  { property-id: (string-ascii 50) }
  { count: uint }
)

;; Admin functions
(define-public (set-registry-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender (var-get registry-admin)) ERR-NOT-AUTHORIZED)
    (var-set registry-admin new-admin)
    (ok true)
  )
)

;; Register a new property
(define-public (register-property
    (property-id (string-ascii 50))
    (owner principal)
    (address (string-ascii 200))
    (property-type (string-ascii 20))
  )
  (let
    (
      (property-index (+ (var-get property-counter) u1))
    )
    (begin
      ;; Only admin can register properties
      (asserts! (is-eq tx-sender (var-get registry-admin)) ERR-NOT-AUTHORIZED)
      
      ;; Check property doesn't already exist
      (asserts! (is-none (map-get? properties { property-id: property-id })) ERR-PROPERTY-EXISTS)
      
      ;; Register the property
      (map-set properties
        { property-id: property-id }
        {
          owner: owner,
          address: address,
          registered-height: stacks-block-height,
          last-transfer-height: stacks-block-height,
          property-type: property-type,
          verified: false
        }
      )
      
      ;; Set up indexing
      (map-set property-indices
        { property-id: property-id }
        { index: property-index }
      )
      
      (map-set index-to-property
        { index: property-index }
        { property-id: property-id }
      )
      
      ;; Initialize transfer count
      (map-set transfer-counts
        { property-id: property-id }
        { count: u0 }
      )
      
      ;; Update counter
      (var-set property-counter property-index)
      
      (ok property-index)
    )
  )
)

;; Transfer property ownership
(define-public (transfer-property
    (property-id (string-ascii 50))
    (new-owner principal)
    (transfer-type (string-ascii 20))
  )
  (let
    (
      (property (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
      (current-owner (get owner property))
      (transfer-count-data (unwrap! (map-get? transfer-counts { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
      (new-transfer-index (+ (get count transfer-count-data) u1))
    )
    (begin
      ;; Only current owner or admin can transfer
      (asserts!
        (or
          (is-eq tx-sender current-owner)
          (is-eq tx-sender (var-get registry-admin))
        )
        ERR-NOT-AUTHORIZED
      )
      
      ;; Can't transfer to same owner
      (asserts! (not (is-eq current-owner new-owner)) ERR-SAME-OWNER)
      
      ;; Record transfer history
      (map-set transfer-history
        { property-id: property-id, transfer-index: new-transfer-index }
        {
          from-owner: current-owner,
          to-owner: new-owner,
          transfer-height: stacks-block-height,
          transfer-type: transfer-type
        }
      )
      
      ;; Update property owner and transfer height
      (map-set properties
        { property-id: property-id }
        (merge property {
          owner: new-owner,
          last-transfer-height: stacks-block-height
        })
      )
      
      ;; Update transfer count
      (map-set transfer-counts
        { property-id: property-id }
        { count: new-transfer-index }
      )
      
      (ok true)
    )
  )
)

;; Verify a property (admin only)
(define-public (verify-property (property-id (string-ascii 50)))
  (let
    (
      (property (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
    )
    (begin
      (asserts! (is-eq tx-sender (var-get registry-admin)) ERR-NOT-AUTHORIZED)
      
      (map-set properties
        { property-id: property-id }
        (merge property { verified: true })
      )
      
      (ok true)
    )
  )
)

;; Update property address (admin only)
(define-public (update-property-address
    (property-id (string-ascii 50))
    (new-address (string-ascii 200))
  )
  (let
    (
      (property (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
    )
    (begin
      (asserts! (is-eq tx-sender (var-get registry-admin)) ERR-NOT-AUTHORIZED)
      
      (map-set properties
        { property-id: property-id }
        (merge property { address: new-address })
      )
      
      (ok true)
    )
  )
)

;; Read-only functions

;; Get property details
(define-read-only (get-property (property-id (string-ascii 50)))
  (map-get? properties { property-id: property-id })
)

;; Get property by index
(define-read-only (get-property-by-index (index uint))
  (match (map-get? index-to-property { index: index })
    property-data
    (map-get? properties { property-id: (get property-id property-data) })
    none
  )
)

;; Get property index
(define-read-only (get-property-index (property-id (string-ascii 50)))
  (map-get? property-indices { property-id: property-id })
)

;; Get total number of properties
(define-read-only (get-property-count)
  (var-get property-counter)
)

;; Get registry admin
(define-read-only (get-registry-admin)
  (var-get registry-admin)
)

;; Get transfer history for a property
(define-read-only (get-transfer-history (property-id (string-ascii 50)) (transfer-index uint))
  (map-get? transfer-history { property-id: property-id, transfer-index: transfer-index })
)

;; Get transfer count for a property
(define-read-only (get-transfer-count (property-id (string-ascii 50)))
  (map-get? transfer-counts { property-id: property-id })
)

;; Check if property is verified
(define-read-only (is-property-verified (property-id (string-ascii 50)))
  (match (map-get? properties { property-id: property-id })
    property (get verified property)
    false
  )
)

;; Get properties owned by a principal (limited scan)
(define-read-only (get-properties-owned-by (owner principal) (start-index uint) (limit uint))
  (let
    (
      (total-properties (var-get property-counter))
      (end-index (if (<= (+ start-index limit) total-properties)
                     (+ start-index limit)
                     total-properties))
    )
    (fold check-owner-at-index
      (list start-index (+ start-index u1) (+ start-index u2) (+ start-index u3) (+ start-index u4)
            (+ start-index u5) (+ start-index u6) (+ start-index u7) (+ start-index u8) (+ start-index u9))
      { target-owner: owner, results: (list) }
    )
  )
)

;; Private function to check property ownership at index
(define-private (check-owner-at-index (index uint) (context { target-owner: principal, results: (list 10 (string-ascii 50)) }))
  (let
    (
      (target-owner (get target-owner context))
      (current-results (get results context))
    )
    (match (get-property-by-index index)
      property
      (if (is-eq (get owner property) target-owner)
          (match (map-get? index-to-property { index: index })
            property-id-data
            { target-owner: target-owner, results: (unwrap-panic (as-max-len? (append current-results (get property-id property-id-data)) u10)) }
            { target-owner: target-owner, results: current-results }
          )
          { target-owner: target-owner, results: current-results }
      )
      { target-owner: target-owner, results: current-results }
    )
  )
)
